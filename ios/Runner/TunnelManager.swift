#if os(macOS)
import FlutterMacOS
import CryptoKit
#else
import Flutter
#endif
import NetworkExtension

final class TunnelManager {
  #if os(macOS)
  // Activation and first-connect enrollment must trust the same signed resource.
  private static let bundledIssuer: String? = {
    guard let url = Bundle.main.url(forResource: "Issuer", withExtension: "spki"),
          let text = try? String(contentsOf: url, encoding: .utf8),
          let bytes = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          bytes.count == 91,
          let key = try? P256.Signing.PublicKey(derRepresentation: bytes),
          key.derRepresentation == bytes else { return nil }
    return bytes.base64EncodedString()
  }()
  #endif

  static let providerID = "io.fortisnet.vpn.PacketTunnel"
  private let work = DispatchQueue(label: "io.fortisnet.vpn.identity")
  private var busy = false
  private var checkedPool = false
  private var observer: NSObjectProtocol?
  private var exchangeObserver: NSObjectProtocol?

  deinit {
    if let exchangeObserver { NotificationCenter.default.removeObserver(exchangeObserver) }
    if let observer { NotificationCenter.default.removeObserver(observer) }
  }

  static func register(on messenger: FlutterBinaryMessenger) {
    let manager = TunnelManager()
    #if os(macOS)
    let name = "fortiswire/macos"
    #else
    let name = "fortiswire/ios"
    #endif
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    manager.exchangeObserver = NotificationCenter.default.addObserver(
      forName: ExchangeLog.updated, object: nil, queue: nil
    ) { _ in
      DispatchQueue.main.async {
        for event in ExchangeLog.shared.drain() {
          channel.invokeMethod("exchange", arguments: event)
        }
      }
    }
    manager.observer = NotificationCenter.default.addObserver(
      forName: .NEVPNStatusDidChange, object: nil, queue: .main
    ) { notification in
      channel.invokeMethod("statusChanged", arguments: nil)
      if let session = notification.object as? NETunnelProviderSession, session.status == .connected {
        try? session.sendProviderMessage(Data([3])) { data in
          guard let data, data.count <= 4096,
                let events = try? JSONDecoder().decode([[Int]].self, from: data) else { return }
          DispatchQueue.main.async {
            for event in events.prefix(32) { channel.invokeMethod("exchange", arguments: event) }
          }
        }
      }
      if #available(macOS 13, iOS 16, *),
         let connection = notification.object as? NETunnelProviderSession,
         connection.status == .disconnected {
        connection.fetchLastDisconnectError { error in
          guard let error = error as NSError?, error.domain == TunnelStartFailure.errorDomain,
                let reason = TunnelStartFailure(rawValue: error.code) else { return }
          DispatchQueue.main.async {
            channel.invokeMethod("startFailure", arguments: reason.rawValue)
          }
        }
      }
    }
    channel.setMethodCallHandler { call, result in manager.handle(call, result) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    #if os(macOS)
    if call.method == "bundledIssuer" {
      result(Self.bundledIssuer)
      return
    }
    #endif
    if call.method == "processMetrics" {
      let counters = ProcessReading.fields().split(separator: " ").compactMap { Int64($0) }
      guard counters.count == 2 else { result(nil); return }
      result([Int64(DispatchTime.now().uptimeNanoseconds)] + counters)
      return
    }
    if call.method == "devicePublicKey" {
      work.async {
        let publicKey = try? Identity.devicePublicKey()
        DispatchQueue.main.async { result(publicKey) }
      }
      return
    }
    if call.method == "productExpiry" || call.method == "installProduct" {
      work.async {
        do {
          if call.method == "productExpiry" {
            let expiry = try Identity.product()?.expires
            DispatchQueue.main.async { result(expiry) }
          } else {
            guard let text = call.arguments as? String, text.utf8.count <= 65536 else { throw WireError.profile }
            try Identity.installProduct(JSONDecoder().decode(ProductProfile.self,from:Data(text.utf8)))
            DispatchQueue.main.async { result("ok") }
          }
        } catch { DispatchQueue.main.async { result(FlutterError(code:"product",message:nil,details:nil)) } }
      }
      return
    }
    if call.method == "accountProof" || call.method == "activateAccount" {
      work.async {
        do {
          if call.method == "activateAccount" {
            try Identity.activateAccount()
            DispatchQueue.main.async { result("ok") }
          } else {
            let proof = try Identity.accountProof(call.arguments as? String ?? "")
            DispatchQueue.main.async { result(proof) }
          }
        } catch { DispatchQueue.main.async { result(FlutterError(code: "key", message: nil, details: nil)) } }
      }
      return
    }
    if call.method == "gateways" {
      work.async {
        do {
          guard try Identity.hasCurrent() else {
            DispatchQueue.main.async { result(nil) }
            return
          }
          let profile = try Identity.current().0
          let peers = [profile.gateway] + (profile.backups ?? [:]).keys.sorted()
          DispatchQueue.main.async { result(peers) }
        } catch { DispatchQueue.main.async { result([String]()) } }
      }
      return
    }
    if call.method == "reconnectPreference" {
      result(UserDefaults.standard.bool(forKey: "reconnectAfterRestart"))
      return
    }
    guard ["renewAccount", "setReconnect", "switch", "status", "enroll", "recoverAccount", "request", "install", "connect", "disconnect", "forget", "revocationID"].contains(call.method) else {
      result(FlutterMethodNotImplemented)
      return
    }
    if call.method == "switch" {
      guard let target = (call.arguments as? [String: String])?["gateway"], target.utf8.count <= 15 else {
        result("invalid"); return
      }
      NETunnelProviderManager.loadAllFromPreferences { managers, error in
        let own = managers?.filter {
          ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == Self.providerID
        } ?? []
        guard error == nil, own.count == 1, let session = own.first?.connection as? NETunnelProviderSession,
              session.status == .connected else { result("busy"); return }
        var answered = false
        let complete: (Data?) -> Void = { data in
          DispatchQueue.main.async {
            guard !answered else { return }
            answered = true
            result(data == Data(target.utf8) ? "switched" : "switchFailed")
          }
        }
        do { try session.sendProviderMessage(Data([2]) + Data(target.utf8), responseHandler: complete) }
        catch { complete(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 23) { complete(nil) }
      }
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
      if call.method == "status", let address = existing?.protocolConfiguration?.serverAddress,
         status != .invalid && status != .disconnected {
        let state: String
        switch status {
        case .connected: state = "connected"
        case .reasserting: state = "recovering"
        case .disconnecting: state = "disconnecting"
        default: state = "connecting"
        }
        if status == .connected, let session = existing?.connection as? NETunnelProviderSession {
          var answered = false
          let complete: (Data?) -> Void = { data in
            DispatchQueue.main.async {
              guard !answered else { return }
              answered = true
              if let data, let ip = String(data: data, encoding: .utf8), !ip.isEmpty {
                var values = ip.split(separator: " ")
                let quality = values.last?.hasPrefix("q:") == true ? " " + String(values.removeLast()) : ""
                let base = values.joined(separator: " ")
                let since = session.connectedDate.map { " since:\(Int64($0.timeIntervalSince1970))" } ?? ""
                #if os(macOS)
                let metrics = (call.arguments as? [String: Any])?["traffic"] as? Bool == true
                let summary = base + (values.count == 6 ? ProcessReading.fields() : "") + since + quality
                finish("connected " + (metrics ? summary : String(ip.prefix { $0 != " " })))
                #else
                finish("connected " + base + (values.count == 7 ? ProcessReading.fields() : "") + since + quality)
                #endif
              } else { finish("recovering " + address) }
            }
          }
          do { try session.sendProviderMessage(Data([1]), responseHandler: complete) }
          catch { complete(nil) }
          DispatchQueue.main.asyncAfter(deadline: .now() + 1) { complete(nil) }
          return
        }
        #if os(macOS)
        finish(state + " " + address)
        #else
        finish(state)
        #endif
        return
      }
      if call.method == "status" {
        switch status {
        case .invalid, .disconnected:
          #if os(macOS)
          finish("disconnected")
          #else
          self.work.async {
            do {
              guard try Identity.hasCurrent() else { finish("unconfigured"); return }
              finish(existing == nil ? "installed" : "disconnected")
            } catch { finish("invalid") }
          }
        #endif
        case .connecting: finish("connecting")
        case .reasserting: finish("recovering")
        case .disconnecting: finish("disconnecting")
        case .connected: finish("connected")
        @unknown default: finish("unknown")
        }
        return
      }
      if call.method == "setReconnect" {
        guard let enabled = call.arguments as? Bool else { finish("invalid"); return }
        // Retire legacy rules until expired-access recovery passes device tests.
        guard !enabled else { finish("denied"); return }
        if !enabled, let manager = existing, manager.isOnDemandEnabled {
          manager.isOnDemandEnabled = false
          manager.onDemandRules = nil
          manager.saveToPreferences { error in
            guard error == nil else { finish("denied"); return }
            UserDefaults.standard.set(false, forKey: "reconnectAfterRestart")
            finish("ok")
          }
        } else {
          UserDefaults.standard.set(enabled, forKey: "reconnectAfterRestart")
          finish("ok")
        }
        return
      }
      if call.method == "disconnect" {
        if let manager = existing, manager.isOnDemandEnabled {
          manager.isOnDemandEnabled = false
          manager.onDemandRules = nil
          manager.saveToPreferences { error in
            manager.connection.stopVPNTunnel()
            finish(error == nil ? "disconnecting" : "denied")
          }
        } else {
          existing?.connection.stopVPNTunnel()
          finish("disconnecting")
        }
        return
      }
      guard status == .invalid || status == .disconnected else { finish("busy"); return }
      if call.method == "recoverAccount" || call.method == "renewAccount" {
        #if os(macOS)
        guard let pin = Self.bundledIssuer else { finish("invalid"); return }
        #else
        guard let pin = call.arguments as? String, !pin.isEmpty else { finish("invalid"); return }
        #endif
        Task {
          do {
            var changed = try await Identity.recoverAccount(pin: pin)
            #if os(macOS)
            if !changed && !self.checkedPool && call.method == "renewAccount" {
              self.checkedPool = true
              changed = (try? await Identity.refreshPool(pin: pin)) == true
            }
            #endif
            finish(changed ? "installed" : "current")
          }
          catch { finish("recoveryFailed") }
        }
        return
      }
      #if os(macOS)
      if call.method == "connect" {
        guard let args = call.arguments as? [String: String],
              let selected = args["gateway"] else { finish("invalid"); return }
        Task {
          do {
            if try !Identity.hasCurrent() {
              guard let pin = Self.bundledIssuer else { throw WireError.profile }
              try await Identity.enroll("", pin: pin, expectedGateway: selected)
            }
            let (profile, _, id) = try Identity.current()
            guard let peer = try? profile.forPeer(selected),
                  try (id.hasPrefix("direct-") || Identity.matchesIssuer(Self.bundledIssuer ?? "")) else {
              finish("wrongGateway"); return
            }
            DispatchQueue.main.async {
              self.connect(existing ?? NETunnelProviderManager(), peer, id, finish)
            }
          } catch { finish("enrollmentFailed") }
        }
        return
      }
      #endif
      if call.method == "enroll" {
        let pin = (call.arguments as? [String: String])?["issuer"]
        #if os(macOS)
        guard let pin, pin == Self.bundledIssuer else { finish("invalid"); return }
        let text = ""
        #else
        guard let text = call.arguments as? String ?? pin.map({ _ in "" }) else { finish("invalid"); return }
        #endif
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
            guard try Identity.hasCurrent() else { finish("unconfigured"); return }
            let (profile, _, id) = try Identity.current()
            let selected = (call.arguments as? [String: String])?["gateway"] ?? profile.gateway
            guard Self.matchesGateway(call.arguments, selected), let peer = try? profile.forPeer(selected) else {
              finish("wrongGateway"); return
            }
            DispatchQueue.main.async {
              self.connect(existing ?? NETunnelProviderManager(), peer, id, finish)
            }
          } else if let text = call.arguments as? String {
            if call.method == "request" { finish(try Identity.request(text)) }
            else { try Identity.install(text); finish("installed") }
          } else { finish("invalid") }
        } catch { finish("invalid") }
      }
    }
  }

  // Phone controls use the enrolled profile. A tablet selection must match it exactly.
  static func matchesGateway(_ arguments: Any?, _ gateway: String) -> Bool {
    guard let arguments else { return true }
    return (arguments as? [String: String])?["gateway"] == gateway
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
    manager.onDemandRules = nil
    manager.isOnDemandEnabled = false
    manager.saveToPreferences { error in
      guard error == nil else { finish("denied"); return }
      manager.loadFromPreferences { error in
        guard error == nil, manager.isEnabled,
              let saved = manager.protocolConfiguration as? NETunnelProviderProtocol,
              saved.providerBundleIdentifier == Self.providerID,
              saved.serverAddress == profile.gateway,
              saved.providerConfiguration?["profile"] as? String == id,
              saved.includeAllNetworks, !saved.excludeLocalNetworks else { finish("unknown"); return }
        if [.connecting, .connected, .reasserting].contains(manager.connection.status) {
          finish("connecting")
          return
        }
        Task { @MainActor in
          do {
            var options: [String: NSObject]?
            #if os(macOS)
            // Resolve the lease host before includeAllNetworks takes effect.
            // A pending renewal must obtain its ticket after replacing the pin.
            if !id.hasPrefix("direct-"), try Identity.renewal(id) == nil {
              let (current, key, currentID) = try Identity.current()
              guard currentID == id, current.client == profile.client else { throw WireError.profile }
              let token = try await Identity.lease(key, profile.gateway)
              options = Identity.startOptions(token, id, profile.gateway)
            }
            #endif
            try manager.connection.startVPNTunnel(options: options)
            finish("connecting")
          } catch { finish("failed") }
        }
      }
    }
  }
}
