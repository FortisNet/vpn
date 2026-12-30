import CryptoKit
import NetworkExtension
import Foundation
import Testing
@testable import Runner

struct RunnerTests {
  @Test func localFreeTimersUseSeparateServerDeadlines() {
    #expect(SessionAlert.warning.delay(active: true, left: 900, next: 10800) == 780)
    #expect(SessionAlert.expiry.delay(active: true, left: 900, next: 10800) == 900)
    #expect(SessionAlert.ready.delay(active: true, left: 900, next: 10800) == 10800)
    #expect(Set(SessionAlert.allCases.map { $0.id }).count == 3)
  }

  @Test func manualStopOnlyKeepsAvailability() {
    #expect(SessionAlert.warning.delay(active: false, left: 900, next: 10800) == nil)
    #expect(SessionAlert.expiry.delay(active: false, left: 900, next: 10800) == nil)
    #expect(SessionAlert.ready.delay(active: false, left: 900, next: 10800) == 10800)
  }

  @Test func lateReconnectSkipsPastAlerts() {
    #expect(SessionAlert.warning.delay(active: true, left: 120, next: 600) == nil)
    #expect(SessionAlert.warning.delay(active: true, left: 121, next: 600) == 1)
    #expect(SessionAlert.expiry.delay(active: true, left: 0, next: 60) == nil)
    #expect(SessionAlert.ready.delay(active: false, left: 0, next: -1) == nil)
    for kind in SessionAlert.allCases {
      #expect(kind.message(polish: false) != kind.message(polish: true))
    }
  }

  @Test func nativeLogOnlySendsFieldPresence() {
    let a = Data(#"{"device":"abc","proof":"def","private-key":"xyz"}"#.utf8)
    let b = Data(#"{"device":42,"proof":{},"other":"hidden"}"#.utf8)
    #expect(ExchangeLog.fieldMask(a) == 16387)
    #expect(ExchangeLog.fieldMask(a) == ExchangeLog.fieldMask(b))
    #expect(ExchangeLog.fieldMask(Data("secret".utf8)) == 0)
    #expect(ExchangeLog.fieldMask(nil) == 0)
  }

  @Test func appReleaseHeaders() throws {
    let bundle = Bundle.main
    let version = try #require(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    let build = try #require(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
    #expect(!version.isEmpty && !build.isEmpty)
    for path in ["api/enroll", "api/lease", "api/nodes/near/192.0.2.1", "v1/vpn/renew"] {
      let host = path.hasPrefix("v1/") ? "account.fortisnet.io" : "vpn.fortisnet.io"
      let request = DeviceExchange.apiRequest(try #require(URL(string: "https://\(host)/\(path)")))
      #expect(request.value(forHTTPHeaderField: "X-Fortis-App") == version + "+" + build)
      #expect(request.value(forHTTPHeaderField: "X-Fortis-Platform") == "ios")
    }
  }

  // Resolve by name just like Dart FFI. A direct call could force the linker
  // to keep a function which would otherwise be missing at runtime.
  @Test func deviceBindingIsCallable() throws {
    let handle = try #require(dlopen(nil, RTLD_NOW))
    defer { dlclose(handle) }
    let address = try #require(dlsym(handle, "fortis_device_bind_v1"))
    typealias Bind = @convention(c) (UnsafePointer<UInt8>, UnsafeMutablePointer<UInt8>,
                                    UnsafeMutablePointer<UInt8>, Int32) -> Int32
    let bind = unsafeBitCast(address, to: Bind.self)
    let der = Array(P256.Signing.PrivateKey().publicKey.derRepresentation)
    try #require(der.count == 91)
    var identity = [UInt8](repeating: 0, count: 718)
    var proof = [UInt8](repeating: 0, count: 576)
    let result = bind(der, &identity, &proof, 1)
    #expect(result == 1)
    #expect(proof.first == 1)
  }

  @Test func weightedFailover() throws {
    let raw = #"{"clientIp":"192.0.2.1","version":1,"serverTime":100,"nodes":[{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-2","ipv4":"192.0.2.2","cpuPercent":10,"gatewayCost":5300},{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-3","ipv4":"192.0.2.3","cpuPercent":45,"gatewayCost":2600},{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-4","ipv4":"192.0.2.4","cpuPercent":1,"gatewayCost":200}]}"#
    let directory = try JSONDecoder().decode(GatewayDirectory.self, from: Data(raw.utf8))
    let peers: Set<String> = ["192.0.2.2","192.0.2.3"]
    #expect(directory.recovery(location: "London, UK", allowed: peers, failed: [], now: 100) == "192.0.2.3")
    #expect(directory.recovery(location: "London, UK", allowed: peers, failed: ["192.0.2.3"], now: 100) == "192.0.2.2")
    #expect(directory.recovery(location: "London, UK", allowed: peers, failed: peers, now: 120) == nil)
  }

  @Test func exhaustedPoolStillRequiresFreshReadiness() {
    let d = GatewayDirectory(version: 1, serverTime: 100, nodes: [
      .init(ipv4: "a", location: "London", vpnReady: false, lastSeen: 100, cpuPercent: 1),
      .init(ipv4: "b", location: "London", vpnReady: true, lastSeen: 81, cpuPercent: nil, availableSlots: 0)])
    let pool: Set<String> = ["a", "b"]
    #expect(d.recovery(location: "London", allowed: pool, failed: pool, now: 100) == "b")
    #expect(d.recovery(location: "London", allowed: pool, failed: pool, now: 101) == nil)
  }

  @Test func boundedInterfaceHint() {
    #expect(TunnelPolicy.tunnelMTU(nil) == 1420)
    #expect(TunnelPolicy.tunnelMTU(1500) == 1420)
    #expect(TunnelPolicy.tunnelMTU(1492) == 1412)
    #expect(TunnelPolicy.tunnelMTU(1400) == 1320)
    #expect(TunnelPolicy.tunnelMTU(1280) == 1280)
    #expect(TunnelPolicy.interfaceMTU(nil) == nil)
  }

  @Test func candidateNeedsFreshExitProofBeforeAndAfterSwitch() throws {
    var step = ExitHandoff(target: "203.0.113.42", slot: 5)
    func reply(_ probe: ExitProbe, _ ip: String) -> Data {
      var p = probe.packet
      p.replaceSubrange(12..<20, with: probe.destination + probe.source)
      p.replaceSubrange(20..<24, with: [0, 53] + probe.port)
      p[30] = 129
      p[35] = 1
      p += [192, 12, 0, 16, 0, 3, 0, 0, 0, 0, 0, UInt8(ip.utf8.count + 1), UInt8(ip.utf8.count)]
      p += ip.utf8
      p[3] = UInt8(p.count)
      p[25] = UInt8(p.count - 20)
      return Data(p)
    }
    #expect(step.phase == .preparing)
    _ = try step.admitted()
    let first = try #require(step.probe)
    #expect(step.pending(first.packet, phase: .checking))
    #expect(!step.pending(first.packet, phase: .confirming))
    let wrong = step.accept(reply(first, "203.0.113.41"))
    #expect(!wrong && step.phase == .checking)
    let packet = reply(first, step.target)
    var reserve = step
    let parked = reserve.accept(packet, park: true)
    #expect(parked && reserve.phase == .parked)
    #expect(!reserve.pending(first.packet, phase: .checking))
    _ = try reserve.promote()
    let canceled = try #require(reserve.probe)
    reserve.withdrawPromotion()
    #expect(!reserve.pending(canceled.packet, phase: .confirming))
    #expect(reserve.phase == .parked && reserve.probe == nil)
    _ = try reserve.promote()
    let stale = reserve.accept(reply(canceled, reserve.target))
    #expect(!stale && reserve.phase == .confirming)

    let accepted = step.accept(packet)
    #expect(accepted && step.phase == .confirming)
    let replay = step.accept(packet)
    #expect(!replay && step.phase == .confirming)
    let last = try #require(step.probe)
    #expect(step.pending(last.packet, phase: .confirming))
    #expect(!step.pending(first.packet, phase: .checking))
    let done = step.accept(reply(last, step.target))
    #expect(done && step.phase == .complete)
    #expect(!step.pending(last.packet, phase: .confirming))
    #expect(throws: WireError.self) { _ = try step.admitted() }
  }

  @Test func failoverStaysWithinSignedLocation() {
    func node(_ ip: String, _ load: Int?, _ city: String = "London", _ time: Int64 = 100) -> GatewayDirectory.Entry {
      .init(ipv4: ip, location: city, vpnReady: true, lastSeen: time, cpuPercent: load)
    }
    let d = GatewayDirectory(version: 1, serverTime: 100, nodes: [
      node("lost", 1), node("unauthorized", 0), node("far", 2, "Paris"),
      node("stale", 1, "London", 70), node("unknown", nil), node("b", 15), node("a", 25)])
    let pool: Set<String> = ["lost", "far", "stale", "unknown", "a", "b"]
    #expect(d.best(location: "London", allowed: pool, failed: ["lost"], now: 100) == "b")
    #expect(d.best(location: "London", allowed: pool, failed: ["lost", "b"], now: 100) == "a")
    #expect(d.best(location: "London", allowed: pool, failed: ["lost", "a", "b"], now: 100) == "unknown")
    #expect(d.best(location: "London", allowed: pool, failed: [], now: 150) == nil)
  }

  @Test func avoidSustainedLoadDuringRecovery() throws {
    let directory = try JSONDecoder().decode(GatewayDirectory.self, from: Data("""
      {"version":1,"serverTime":100,"nodes":[
        {"ipv4":"a","location":"London","vpnReady":true,"lastSeen":100,"cpuPercent":35,"sustainedLoad":true},
        {"ipv4":"b","location":"London","vpnReady":true,"lastSeen":100,"cpuPercent":42}
      ]}
      """.utf8))
    #expect(directory.best(location: "London", allowed: ["a","b"], failed: [], now: 100) == "b")
    #expect(directory.best(location: "London", allowed: ["a","b"], failed: ["b"], now: 100) == "a")
  }

  @Test func selectedGatewayMustMatchProfile() {
    let ip = "138.68.172.190"
    #expect(TunnelManager.matchesGateway(nil, ip))
    #expect(TunnelManager.matchesGateway(["gateway": ip], ip))
    #expect(!TunnelManager.matchesGateway(["gateway": "192.0.2.1"], ip))
    #expect(!TunnelManager.matchesGateway(["gateway": 0], ip))
    #expect(!TunnelManager.matchesGateway([:], ip))
  }

  @Test func packagedTunnelMatchesManager() throws {
    let app = Bundle.main
    #expect(app.bundleIdentifier == "io.fortisnet.vpn")
    let plugins = try #require(app.builtInPlugInsURL)
    let provider = try #require(Bundle(url: plugins.appendingPathComponent("PacketTunnel.appex")))
    #expect(provider.bundleIdentifier == TunnelManager.providerID)
    let configuration = try #require(provider.infoDictionary?["NSExtension"] as? [String: String])
    #expect(configuration["NSExtensionPointIdentifier"] == "com.apple.networkextension.packet-tunnel")
    #expect(configuration["NSExtensionPrincipalClass"] == "PacketTunnel.PacketTunnelProvider")
    for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
      let appValue = try #require(app.infoDictionary?[key] as? String)
      #expect(provider.infoDictionary?[key] as? String == appValue)
    }
  }
}

extension RunnerTests {
  @Test func authenticationOrder() throws {
    for suite: UInt8 in [65, 67, 75] {
      var gate = TunnelPolicy(slot: 1)
      #expect(throws: WireError.self) { _ = try gate.receive(82) }
      let results = try [80, 1, 0, 82, 78].enumerated().map { index, value in
        try gate.receive(index == 2 ? suite : UInt8(value))
      }
      #expect(results == [.wait, .grant, .wait, .activate, .renew])
      #expect(throws: WireError.self) { _ = try gate.receive(82) }
    }
    var wrong = TunnelPolicy(slot: 1)
    _ = try wrong.receive(80)
    #expect(throws: WireError.self) { _ = try wrong.receive(2) }
  }

  @Test func boundedRetries() {
    var policy = RetryBudget()
    let initial = policy.next(renewing: false)
    #expect(initial == nil)
    policy.authenticated()
    let delays = (0...4).map { _ in policy.next(renewing: false) }
    #expect(delays == [1, 2, 4, 8, nil])
    policy.authenticated()
    let refresh = policy.next(renewing: true)
    #expect(refresh == 0.25)
  }

  @Test func transportResumesOnlyPendingRetry() {
    var gate = TransportGate()
    var decisions = [gate.update(available: false)]
    let initial = gate.schedule()
    decisions += [gate.due(initial), gate.update(available: true)]
    let first = gate.schedule()
    decisions += [gate.update(available: false), gate.update(available: true)]
    #expect(decisions == [false, true, false, false, true])

    let next = gate.schedule()
    let delayed = [gate.due(first), gate.update(available: true),
                   gate.update(available: false), gate.due(next),
                   gate.update(available: true), gate.due(next)]
    #expect(delayed == [false, false, false, false, true, false])
    let canceled = gate.schedule()
    gate.cancel()
    let fired = gate.due(canceled)
    #expect(!fired)
  }

  @Test func renewalWaitsForConnectivityAndHonorsCancellation() async {
    let network = RenewalConnectivity()
    let online = await network.pause(0, remaining: 5)
    #expect(!online)
    network.update(online: false)
    let pending = Task { await network.pause(1, remaining: 3) }
    try? await Task.sleep(nanoseconds: 50_000_000)
    network.update(online: true)
    let waited = await pending.value
    #expect(waited)
    let ready = await network.pause(0, remaining: 5)
    #expect(!ready)
    let cancelled = Task { await network.pause(5, remaining: 5) }
    cancelled.cancel()
    _ = await cancelled.value
  }

  @Test func standbyRebuildHasOnlyOneEarlyRetry() {
    var schedule = StandbySchedule()
    var delays = [schedule.retry()]
    schedule.promoted()
    delays += [schedule.retry(spread: 0), schedule.retry()]
    schedule.promoted()
    schedule.parked()
    delays.append(schedule.retry())
    #expect(delays == [15, 0.6, 15, 15])
  }

  @Test func lateOwnerReplyOrRadioLossWithdrawsAutomaticPromotion() {
    var policy = StandbyPolicy()
    #expect(policy.stillNeeded(now: 1800, active: 1800, online: true))
    #expect(!policy.stillNeeded(now: 1800, active: 100, online: true))
    #expect(!policy.stillNeeded(now: 1800, active: 1800, online: false))
    policy.proved(at: 1800)
    #expect(!policy.stillNeeded(now: 1810, active: 1810, online: true))
  }

  @Test func progressDuringConfirmationCancelsEvenWhenAckAgeGrows() {
    var policy = StandbyPolicy()
    let old = StandbyPolicy.Progress(control: 50, received: 500)
    for t: Int64 in stride(from: 1400, to: 1900, by: 100) {
      _ = policy.sample(now: t, active: t, spare: 50, online: true, progress: old)
    }
    let decision = policy.sample(now: 1900, active: 1900, spare: 50, online: true, progress: old)
    #expect(decision == .promote)
    let results = [
      policy.stillNeeded(now: 2000, active: 2000, online: true, progress: old),
      policy.stillNeeded(now: 2000, active: 1980, online: true,
                         progress: StandbyPolicy.Progress(control: 70, received: 500)),
      policy.stillNeeded(now: 2000, active: 2000, online: true,
                         progress: StandbyPolicy.Progress(control: 50, received: 501))
    ]
    #expect(results == [true, false, false])
  }

  @Test func fastRecoveryRequiresHealthyTelemetryAndFreshSpare() {
    func decision(_ loss: Int, _ jitter: Int, spare: Int64 = 100, online: Bool = true,
                  steady: Bool = true) -> StandbyPolicy.Action {
      var policy = StandbyPolicy()
      for t: Int64 in stride(from: 1400, to: 1700, by: 75) {
        _ = policy.sample(now: t, active: t, spare: spare, online: true, loss: loss, jitter: jitter, steady: steady)
      }
      return policy.sample(now: 1700, active: 1700, spare: spare, online: online, loss: loss, jitter: jitter, steady: steady)
    }
    #expect(decision(0, 10) == .promote)
    #expect(decision(0, 0, steady: false) != .promote)
    #expect(decision(0, 11) != .promote)
    #expect(decision(-1, -1) != .promote)
    #expect(decision(1, 0) != .promote)
    #expect(decision(0, 0, spare: 1201) == .wait)
    #expect(decision(0, 0, online: false) == .wait)
  }

  @Test func packetFamiliesAndRoutes() {
    let profile = Profile(challenge: Data(), gateway: "10.0.0.1", slot: 32, dual: false,
                          ca: Data(), client: Data(), server: Data())
    let settings = TunnelPolicy.settings(profile)
    #expect(profile.port == 41233)
    #expect(settings.ipv4Settings?.addresses == ["192.0.2.33"])
    #expect(settings.ipv6Settings?.addresses == ["fd46:5700:20::1"])
    #expect(settings.ipv4Settings?.includedRoutes?.first?.destinationSubnetMask == "0.0.0.0")
    #expect(settings.ipv6Settings?.includedRoutes?.first?.destinationNetworkPrefixLength == 0)
    #expect(settings.dnsSettings?.servers == ["1.1.1.1"])
    #expect(settings.dnsSettings?.matchDomains == [""])
    let v6 = Data(repeating: 0x60, count: 1420)
    #expect(TunnelPolicy.family(v6, dual: false) == nil)
    #expect(TunnelPolicy.family(v6, dual: true) == AF_INET6)
    #expect(TunnelPolicy.family(v6 + Data([0]), dual: true) == nil)
    #expect(TunnelPolicy.family(Data(repeating: 0x45, count: 20), dual: false) == AF_INET)
    #expect(TunnelPolicy.family(Data(), dual: false) == nil)
  }
}

extension RunnerTests {
  @Test func staleFlowCallbacksDoNotCrossSessions() throws {
    var gate = ReadGate()
    let inactive = gate.begin()
    #expect(inactive == nil)
    gate.activate(dual: true)
    let oldToken = gate.begin()
    let old = try #require(oldToken)
    gate.suspend()
    gate.activate(dual: false)
    let overlapping = gate.begin()
    #expect(overlapping == nil)
    let stale = gate.accept(old)
    #expect(stale == nil)
    let nextToken = gate.begin()
    let next = try #require(nextToken)
    let duplicate = gate.accept(old)
    #expect(duplicate == nil)
    let current = gate.accept(next)
    #expect(current == false)
    let pendingToken = gate.begin()
    let pending = try #require(pendingToken)
    gate.suspend()
    let stopped = gate.accept(pending)
    #expect(stopped == nil)
  }
}

extension RunnerTests {
  @Test func datagramsRetainBoundariesAndRejectMismatchedFamilies() throws {
    var pair = [Int32](repeating: -1, count: 2)
    guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &pair) == 0 else { throw WireError.transport }
    defer { pair.forEach { close($0) } }
    for fd in pair {
      guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw WireError.transport }
    }
    let v4 = Data(repeating: 0x45, count: 1420), v6 = Data(repeating: 0x60, count: 80)
    let ipv4 = NSNumber(value: AF_INET), ipv6 = NSNumber(value: AF_INET6)
    var uploaded: UInt64 = 0
    try PacketBridge.send([v4, v6, v4, v6], families: [ipv4, ipv4, ipv6, ipv6], dual: true, to: pair[0], uploaded: &uploaded)
    #expect(uploaded == UInt64(v4.count + v6.count))
    var deliveries = 0
    try PacketBridge.receive(from: pair[1], dual: true, ready: true) { packets, families in
      deliveries += 1
      #expect(packets == [v4, v6])
      #expect(families == [ipv4, ipv6])
      return true
    }
    #expect(deliveries == 1)
    let saturated = try PacketBridge.send(Array(repeating: v4, count: 1024),
      families: Array(repeating: ipv4, count: 1024), dual: false, to: pair[0])
    #expect(saturated > 0 && saturated < 1024)
    try PacketBridge.send([v4], families: [ipv4], dual: false, to: pair[1])
    try PacketBridge.receive(from: pair[0], dual: false, ready: false) { _, _ in
      Issue.record("Packet delivered before authenticated startup")
      return false
    }
    try PacketBridge.send([v6], families: [ipv6], dual: true, to: pair[1])
    try PacketBridge.receive(from: pair[0], dual: false, ready: true) { _, _ in
      Issue.record("IPv6 reached IPv4-only profile")
      return false
    }
    try PacketBridge.send([v4], families: [ipv4], dual: false, to: pair[1])
    #expect(throws: WireError.self) {
      try PacketBridge.receive(from: pair[0], dual: false, ready: true) { _, _ in false }
    }
  }
}

#if targetEnvironment(simulator)
import StoreKit
import StoreKitTest

private final class StoreFixture {}

extension RunnerTests {
  @MainActor @Test func storeSubscriptions() async throws {
    let file = try #require(Bundle(for: StoreFixture.self).url(forResource: "FortisVPN", withExtension: "storekit"))
    let session = try SKTestSession(contentsOf: file)
    session.disableDialogs = true
    session.clearTransactions()
    defer { session.clearTransactions() }
    let owner = UUID()
    for suffix in ["monthly", "yearly"] {
      let sku = "io.fortisnet.vpn." + suffix
      let initial = try await session.buyProduct(identifier: sku, options: [.appAccountToken(owner)])
      #expect(initial.productID == sku)
      #expect(initial.appAccountToken == owner)
      #expect(initial.productType == .autoRenewable)
      try session.forceRenewalOfSubscription(productIdentifier: sku)
      let transactions = session.allTransactions().filter { $0.productIdentifier == sku }
      #expect(transactions.count >= 2)
      #expect(Set(transactions.map(\.originalTransactionIdentifier)).count == 1)
      let renewal = try #require(transactions.max { $0.identifier < $1.identifier })
      #expect(renewal.identifier != initial.id)
      try session.expireSubscription(productIdentifier: sku)
      let expired = try #require(session.allTransactions().first { $0.identifier == renewal.identifier })
      let expiration = try #require(expired.expirationDate)
      #expect(expiration <= Date())
      session.clearTransactions()

      let purchase = try await session.buyProduct(identifier: sku, options: [.appAccountToken(owner)])
      try session.refundTransaction(identifier: UInt(purchase.id))
      let refunded = try #require(session.allTransactions().first { $0.identifier == purchase.id })
      #expect(refunded.cancelDate != nil)
      session.clearTransactions()
    }
  }
}
#endif
