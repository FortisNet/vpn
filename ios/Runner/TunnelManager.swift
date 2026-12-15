import Flutter
import NetworkExtension

final class TunnelManager {
  static let providerID = "io.fortisnet.vpn.PacketTunnel"
  private let work = DispatchQueue(label: "io.fortisnet.vpn.identity")
  private var busy = false

  static func register(on messenger: FlutterBinaryMessenger) {
    let manager = TunnelManager()
    let channel = FlutterMethodChannel(name: "fortiswire/ios", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in manager.handle(call, result) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard ["status", "enroll", "request", "install", "connect", "disconnect", "forget", "revocationID"].contains(call.method) else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard !busy else { result("busy"); return }
    busy = true
    let finish: (String) -> Void = { value in
      DispatchQueue.main.async {
        self.busy = false
        result(value)
      }
    }
    NETunnelProviderManager.loadAllFromPreferences { managers, error in
      let own = managers?.filter {
        ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == Self.providerID
      } ?? []
      guard error == nil, own.count <= 1 else { finish("unknown"); return }
      let existing = own.first
      let status = existing?.connection.status ?? .invalid
      if call.method == "status" {
        switch status {
        case .invalid, .disconnected:
          self.work.async {
            do {
              guard try Identity.hasCurrent() else { finish("unconfigured"); return }
              finish(existing == nil ? "installed" : "disconnected")
            } catch { finish("invalid") }
          }
        case .connecting: finish("connecting")
        case .reasserting: finish("recovering")
        case .disconnecting: finish("disconnecting")
        case .connected: finish("connected")
        @unknown default: finish("unknown")
        }
        return
      }
      if call.method == "disconnect" {
        existing?.connection.stopVPNTunnel()
        finish("disconnecting")
        return
      }
      guard status == .invalid || status == .disconnected else { finish("busy"); return }
      if call.method == "enroll" {
        let pin = (call.arguments as? [String: String])?["issuer"]
        guard let text = call.arguments as? String ?? pin.map({ _ in "" }) else { finish("invalid"); return }
        Task {
          do { try await Identity.enroll(text, pin: pin); finish("installed") }
          catch { finish("enrollmentFailed") }
        }
        return
      }
      if call.method == "forget" {
        let clearIdentity = {
          self.work.async {
            do { try Identity.forget(); finish("forgotten") }
            catch { finish("cleanupFailed") }
          }
        }
        guard let existing else { clearIdentity(); return }
        existing.removeFromPreferences { error in
          guard error == nil else { finish("removalFailed"); return }
          clearIdentity()
        }
        return
      }
      self.work.async {
        do {
          if call.method == "revocationID" {
            finish(try Identity.current().0.revocationID)
          } else if call.method == "connect" {
            let (profile, _, id) = try Identity.current()
            DispatchQueue.main.async {
              self.connect(existing ?? NETunnelProviderManager(), profile, id, finish)
            }
          } else if let text = call.arguments as? String {
            if call.method == "request" { finish(try Identity.request(text)) }
            else { try Identity.install(text); finish("installed") }
          } else { finish("invalid") }
        } catch { finish("invalid") }
      }
    }
  }

  private func connect(_ manager: NETunnelProviderManager, _ profile: Profile, _ id: String,
                       _ finish: @escaping (String) -> Void) {
    let config = NETunnelProviderProtocol()
    config.providerBundleIdentifier = Self.providerID
    config.serverAddress = profile.gateway
    config.includeAllNetworks = true
    config.excludeLocalNetworks = false
    config.providerConfiguration = ["profile": id]
    manager.protocolConfiguration = config
    manager.localizedDescription = "FortisNet VPN"
    manager.isEnabled = true
    manager.saveToPreferences { error in
      guard error == nil else { finish("denied"); return }
      manager.loadFromPreferences { error in
        guard error == nil, manager.isEnabled,
              let saved = manager.protocolConfiguration as? NETunnelProviderProtocol,
              saved.providerBundleIdentifier == Self.providerID,
              saved.providerConfiguration?["profile"] as? String == id,
              saved.includeAllNetworks, !saved.excludeLocalNetworks else { finish("unknown"); return }
        do {
          try manager.connection.startVPNTunnel()
          finish("connecting")
        } catch { finish("failed") }
      }
    }
  }
}
