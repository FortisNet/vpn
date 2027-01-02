#if os(macOS)
import FlutterMacOS
import CryptoKit
#else
import Flutter
import UIKit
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
  // Set by Connect and cleared by Disconnect. On demand follows it.
  // A free session never stores a restart wish. This marker alone cannot
  // start a tunnel. It lets a live paid upgrade restore the user's choice.
  private static let temporaryKey = "temporaryConnection"
  private static let wantedKey = "protectionWanted"
  private static let reconnectKey = "automaticReconnect"
  private static let legacyKey = "reconnectAfterRestart"
  private static var wanted: Bool { UserDefaults.standard.bool(forKey: wantedKey) }
  private static var reconnect: Bool { UserDefaults.standard.object(forKey: reconnectKey) as? Bool ?? true }
  private let work = DispatchQueue(label: "io.fortisnet.vpn.identity")
  private var busy = false
  private var checkedPool = false
  private var observer: NSObjectProtocol?
  private var exchangeObserver: NSObjectProtocol?
  // Failed starts seen in a row while this app was running.
  private var startFailures = 0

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
      if let session = notification.object as? NETunnelProviderSession, session.status == .reasserting,
         let owner = session.manager as? NETunnelProviderManager {
        manager.reconcile(owner)
      }
      if let session = notification.object as? NETunnelProviderSession, session.status == .connected {
        manager.startFailures = 0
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
            manager.startFailures += 1
            if let owner = connection.manager as? NETunnelProviderManager {
              manager.retire(owner, reason, stopped: true, repeats: manager.startFailures)
            }
          }
        }
      }
    }
    channel.setMethodCallHandler { call, result in manager.handle(call, result) }
  }

  static func rule(_ rule: NEOnDemandRule) -> ManagerIntent.Rule {
    guard rule.action == .connect, rule.interfaceTypeMatch == .any,
          (rule.ssidMatch ?? []).isEmpty, (rule.dnsSearchDomainMatch ?? []).isEmpty,
          (rule.dnsServerAddressMatch ?? []).isEmpty, rule.probeURL == nil else { return .other }
    return .connectAny
  }

  static func snapshot(_ manager: NETunnelProviderManager) -> ManagerIntent? {
    guard let saved = manager.protocolConfiguration as? NETunnelProviderProtocol,
          let provider = saved.providerBundleIdentifier, let gateway = saved.serverAddress,
          let profile = saved.providerConfiguration?["profile"] as? String else { return nil }
    var intent = ManagerIntent(provider: provider, gateway: gateway, profile: profile,
                               onDemand: manager.isOnDemandEnabled,
                               rules: (manager.onDemandRules ?? []).map(rule))
    intent.enabled = manager.isEnabled
    intent.includeAllNetworks = saved.includeAllNetworks
    intent.excludeLocalNetworks = saved.excludeLocalNetworks
    intent.enforceRoutes = saved.enforceRoutes
    if #available(iOS 16.4, macOS 13.3, *) {
      intent.excludeCellularServices = saved.excludeCellularServices
      intent.excludeAPNs = saved.excludeAPNs
    }
    if #available(iOS 17.4, macOS 14.4, *) {
      intent.excludeDeviceCommunication = saved.excludeDeviceCommunication
    }
    return intent
  }

  static func apply(_ intent: ManagerIntent, to manager: NETunnelProviderManager) {
    let config = NETunnelProviderProtocol()
    config.providerBundleIdentifier = intent.provider
    config.serverAddress = intent.gateway
    config.includeAllNetworks = intent.includeAllNetworks
    config.excludeLocalNetworks = intent.excludeLocalNetworks
    config.enforceRoutes = intent.enforceRoutes
    if #available(iOS 16.4, macOS 13.3, *) {
      config.excludeCellularServices = intent.excludeCellularServices
      config.excludeAPNs = intent.excludeAPNs
    }
    if #available(iOS 17.4, macOS 14.4, *) {
      config.excludeDeviceCommunication = intent.excludeDeviceCommunication
    }
    config.providerConfiguration = ["profile": intent.profile]
    manager.protocolConfiguration = config
    manager.localizedDescription = "FortisNet VPN"
    manager.isEnabled = intent.enabled
    setOnDemand(intent.onDemand, manager)
  }

  private static func setOnDemand(_ enabled: Bool, _ manager: NETunnelProviderManager) {
    let rule = NEOnDemandRuleConnect()
    rule.interfaceTypeMatch = .any
    manager.onDemandRules = enabled ? [rule] : nil
    manager.isOnDemandEnabled = enabled
  }

  // The provider cannot edit its own configuration. After a terminal failure
  // the system would restart it for as long as on demand stays enabled.
  private func retire(_ manager: NETunnelProviderManager, _ failure: TunnelStartFailure, stopped: Bool,
                      repeats: Int = 1) {
    guard manager.isOnDemandEnabled else { return }
    work.async {
      let valid = (try? Identity.hasCurrent()) == true
      guard StartThrottle.retire(failure, profileValid: valid, repeats: repeats) else { return }
      DispatchQueue.main.async {
        guard manager.isOnDemandEnabled else { return }
        Self.setOnDemand(false, manager)
        manager.saveToPreferences { error in
          if error == nil && stopped { UserDefaults.standard.set(false, forKey: Self.wantedKey) }
        }
      }
    }
  }

  // Ask a paused provider, or the last failed start, whether retrying can help.
  private func reconcile(_ manager: NETunnelProviderManager) {
    guard manager.isOnDemandEnabled else { return }
    let status = manager.connection.status
    if status == .reasserting, let session = manager.connection as? NETunnelProviderSession {
      try? session.sendProviderMessage(Data([4])) { data in
        guard let data, data.count <= 64, let text = String(data: data, encoding: .utf8) else { return }
        let fields = text.split(separator: " ")
        guard fields.count == 3, fields[0] == LinkPhase.blocked.rawValue, let code = Int(fields[1]),
              let failure = TunnelStartFailure(rawValue: code) else { return }
        DispatchQueue.main.async { self.retire(manager, failure, stopped: false) }
      }
    } else if status == .disconnected, #available(macOS 13, iOS 16, *) {
      manager.connection.fetchLastDisconnectError { error in
        guard let error = error as NSError?, error.domain == TunnelStartFailure.errorDomain,
              let failure = TunnelStartFailure(rawValue: error.code) else { return }
        DispatchQueue.main.async { self.retire(manager, failure, stopped: true) }
      }
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    #if os(macOS)
    if call.method == "bundledIssuer" {
      result(Self.bundledIssuer)
      return
    }
    #endif
    #if os(iOS)
    // This optional UI read must never claim the command lock or delay Disconnect.
    if call.method == "sessionOrigin" {
      let unavailable = FlutterError(code: "origin_unavailable", message: nil, details: nil)
      NETunnelProviderManager.loadAllFromPreferences { managers, error in
        let own = managers?.filter {
          ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == Self.providerID
        } ?? []
        guard error == nil, own.count == 1, let session = own.first?.connection as? NETunnelProviderSession,
              session.status == .connected,
              let args = call.arguments as? [String: Any], let id = args["id"] as? String,
              UUID(uuidString: id) != nil else { result(unavailable); return }
        let address = args["address"] as? String ?? ""
        var answered = false
        let complete: (Data?) -> Void = { data in
          DispatchQueue.main.async {
            guard !answered else { return }
            answered = true
            guard let data, let value = String(data: data, encoding: .utf8) else {
              result(unavailable)
              return
            }
            result(value)
          }
        }
        do { try session.sendProviderMessage(Data([6]) + Data((id + " " + address).utf8), responseHandler: complete) }
        catch { complete(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { complete(nil) }
      }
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
            let product = try JSONDecoder().decode(ProductProfile.self, from: Data(text.utf8))
            try Identity.installProduct(product)
            #if os(iOS)
            if product.freeUntil == nil { DispatchQueue.main.async { SessionAlerts.clear() } }
            #endif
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
    #if os(iOS)
    if call.method == "openAppSettings" {
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
      return
    }
    #endif
    if call.method == "reconnectPreference" {
      result(UserDefaults.standard.bool(forKey: "reconnectAfterRestart"))
      return
    }
    guard ["prepareVpn", "coverageExtended", "protection", "renewAccount", "setReconnect", "switch", "status", "enroll", "recoverAccount", "request", "install", "connect", "disconnect", "forget", "revocationID"].contains(call.method) else {
      result(FlutterMethodNotImplemented)
      return
    }
    if call.method == "switch" {
      guard let args = call.arguments as? [String: String], let target = args["gateway"], target.utf8.count <= 15 else {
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
        do {
          // The candidate is confidential IPC, never saved to VPN preferences.
          let request = args["product"] == nil ? Data([2]) + Data(target.utf8)
            : Data([7]) + (try JSONEncoder().encode(args))
          guard request.count <= 65536 else { complete(nil); return }
          try session.sendProviderMessage(request, responseHandler: complete)
        }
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
      #if os(iOS) && targetEnvironment(simulator)
      // A simulator without nehelper cannot report tunnel state. Keep it
      // unverified rather than treating the failed read as a disconnected VPN.
      // The outer NSError may wrap a different domain than the IPC
      // failure shown in the simulator log. Any failed read has the same
      // consequence here. Physical devices retain the normal error path.
      if call.method == "status", error != nil {
        finish("simulatorUnavailable")
        return
      }
      #endif
      guard error == nil, own.count <= 1 else { finish("unknown"); return }
      let existing = own.first
      let status = existing?.connection.status ?? .invalid
      if call.method == "prepareVpn" {
        // Saving the first disabled configuration asks for system consent.
        // It has no profile or on-demand rule and cannot start a tunnel.
        if existing != nil { finish("ok"); return }
        let manager = NETunnelProviderManager()
        let config = NETunnelProviderProtocol()
        config.providerBundleIdentifier = Self.providerID
        config.serverAddress = "FortisNet VPN"
        config.includeAllNetworks = true
        manager.protocolConfiguration = config
        manager.localizedDescription = "FortisNet VPN"
        manager.isEnabled = false
        manager.saveToPreferences { finish($0 == nil ? "ok" : "denied") }
        return
      }
      if call.method == "coverageExtended" {
        guard let session = existing?.connection as? NETunnelProviderSession,
              status == .connected || status == .reasserting else { finish("idle"); return }
        do { try session.sendProviderMessage(Data([5]), responseHandler: nil); finish("ok") }
        catch { finish("busy") }
        return
      }
      if call.method == "status", let existing {
        self.reconcile(existing)
        let defaults = UserDefaults.standard
        if status == .disconnected { defaults.removeObject(forKey: Self.temporaryKey) }
        // The extension cannot edit on-demand rules. Reconcile on the
        // existing status poll, only after payment installed a usable JWT.
        if status == .connected, defaults.bool(forKey: Self.temporaryKey),
           let saved = Self.snapshot(existing), saved.profile.hasPrefix("direct-"),
           let product = try? Identity.product(), product.freeUntil == nil,
           product.remaining > 0,
           let quiet = ManagerIntent.make(provider: Self.providerID, gateway: saved.gateway,
              profile: saved.profile, wanted: true, reconnect: false, state: .valid),
           quiet.matches(saved) {
          let restored = {
            defaults.removeObject(forKey: Self.temporaryKey)
            defaults.set(true, forKey: Self.wantedKey)
          }
          if Self.reconnect {
            Self.setOnDemand(true, existing)
            existing.saveToPreferences { error in
              if error == nil { restored() }
              finish("connected")
            }
            return
          }
          restored()
        }
      }
      if call.method == "protection" {
        // Configuration state first: removed, disabled and altered differ here.
        let saved = existing.flatMap(Self.snapshot)
        let intent = saved.flatMap {
          ManagerIntent.make(provider: Self.providerID, gateway: $0.gateway, profile: $0.profile,
                             wanted: true, reconnect: Self.reconnect && !Self.temporary($0.profile), state: .valid)
        }
        let state = ConfigurationState.of(wanted: Self.wanted, exists: existing != nil,
                                          enabled: existing?.isEnabled == true,
                                          matches: intent?.matches(saved) == true)
        finish("\(state.rawValue) wanted:\(Self.wanted ? 1 : 0) onDemand:\(existing?.isOnDemandEnabled == true ? 1 : 0)"
          + " reconnect:\(Self.reconnect ? 1 : 0)")
        return
      }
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
                let sessionTag = values.last?.hasPrefix("session:") == true ? " " + String(values.removeLast()) : ""
                let quality = values.last?.hasPrefix("q:") == true ? " " + String(values.removeLast()) : ""
                let base = values.joined(separator: " ")
                let since = session.connectedDate.map { " since:\(Int64($0.timeIntervalSince1970))" } ?? ""
                #if os(macOS)
                let metrics = (call.arguments as? [String: Any])?["traffic"] as? Bool == true
                let summary = base + (values.count == 6 ? ProcessReading.fields() : "") + since + quality
                finish("connected " + (metrics ? summary : String(ip.prefix { $0 != " " })))
                #else
                finish("connected " + base + (values.count == 7 ? ProcessReading.fields() : "") + since + quality + sessionTag)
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
        let defaults = UserDefaults.standard
        let change = ReconnectChange.of(requested: enabled, legacy: defaults.bool(forKey: Self.legacyKey),
                                        preference: Self.reconnect, wanted: Self.wanted)
        let record = {
          if let preference = change.preference { defaults.set(preference, forKey: Self.reconnectKey) }
          if change.clearLegacy { defaults.set(false, forKey: Self.legacyKey) }
          finish("ok")
        }
        let demand = change.onDemand && !(existing.flatMap(Self.snapshot).map { Self.temporary($0.profile) } ?? false)
        guard let manager = existing, manager.isOnDemandEnabled != demand else { record(); return }
        Self.setOnDemand(demand, manager)
        manager.saveToPreferences { error in
          guard error == nil else { finish("denied"); return }
          record()
        }
        return
      }
      if call.method == "disconnect" {
        #if os(iOS)
        SessionAlerts.disconnect()
        #endif
        UserDefaults.standard.removeObject(forKey: Self.temporaryKey)
        UserDefaults.standard.set(false, forKey: Self.wantedKey)
        // On demand goes first. Otherwise the system restarts the tunnel at once.
        if let manager = existing, manager.isOnDemandEnabled {
          Self.setOnDemand(false, manager)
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
        UserDefaults.standard.set(false, forKey: Self.wantedKey)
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
            // A peer can disappear while Connect is waiting for admission.
            // Only redirect inside the same device's pinned product group.
            var target = selected
            if id.hasPrefix("direct-"), let product = try Identity.product() {
              target = try product.route(for: selected)
            }
            guard Self.matchesGateway(call.arguments, selected), let peer = try? profile.forPeer(target) else {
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

  private static func temporary(_ id: String) -> Bool {
    id.hasPrefix("direct-") && (try? Identity.product()?.freeUntil) != nil
  }

  private func connect(_ manager: NETunnelProviderManager, _ profile: Profile, _ id: String,
                       _ finish: @escaping (String) -> Void) {
    // Do not arm a system restart after a temporary free grant expires.
    // Leave the user's persisted preference intact for the next paid start.
    let temporary = Self.temporary(id)
    guard let intent = ManagerIntent.make(provider: Self.providerID, gateway: profile.gateway, profile: id,
                                          wanted: true, reconnect: Self.reconnect && !temporary, state: .valid) else {
      finish("invalid"); return
    }
    Self.apply(intent, to: manager)
    manager.saveToPreferences { error in
      guard error == nil else { finish("denied"); return }
      manager.loadFromPreferences { error in
        guard error == nil, intent.matches(Self.snapshot(manager)) else { finish("unknown"); return }
        UserDefaults.standard.set(temporary, forKey: Self.temporaryKey)
        UserDefaults.standard.set(!temporary, forKey: Self.wantedKey)
        // With on demand saved the system may already have started the tunnel.
        if [.connecting, .connected, .reasserting].contains(manager.connection.status) {
          finish("connecting")
          return
        }
        Task { @MainActor in
          do {
            // Marks a start the user asked for. The provider answers its failure at once.
            var options: [String: NSObject] = ["origin": "app" as NSString]
            #if os(macOS)
            // Resolve the lease host before includeAllNetworks takes effect.
            // A pending renewal must obtain its ticket after replacing the pin.
            if !id.hasPrefix("direct-"), try Identity.renewal(id) == nil {
              let (current, key, currentID) = try Identity.current()
              guard currentID == id, current.client == profile.client else { throw WireError.profile }
              let token = try await Identity.lease(key, profile.gateway)
              options.merge(Identity.startOptions(token, id, profile.gateway) ?? [:]) { $1 }
            }
            #endif
            try manager.connection.startVPNTunnel(options: options)
            #if os(iOS)
            if let end = try? Identity.product()?.freeEnd { SessionAlerts.connected(end) }
            #endif
            finish("connecting")
          } catch {
            if [.connecting, .connected, .reasserting].contains(manager.connection.status) {
              finish("connecting")
              return
            }
            // Nothing started. Do not leave the system retrying a start the user saw fail.
            UserDefaults.standard.set(false, forKey: Self.wantedKey)
            Self.setOnDemand(false, manager)
            manager.saveToPreferences { _ in finish("failed") }
          }
        }
      }
    }
  }
}
