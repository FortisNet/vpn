import Foundation
import NetworkExtension
import Testing
@testable import Runner

// Leak and lifecycle decisions. The first half checks each pure decision.
// The second half replays scripted network events against a model of the
// provider that wires the same decisions together on a virtual clock.
// No routes, sockets, credentials or system configuration are touched.

struct LifecycleTests {
  @Test func regionalHandoverHonorsDeadlineAndCommittedPeers() throws {
    var next = ProductProfile(id: "fixture", expires: 90, jwt: "", slot: 29,
      client: Data(), ca: Data(), servers: ["new": Data(), "spare": Data()],
      freeUntil: 100, freeRemainingMs: 5000, gateways: ["new"])
    #expect(try next.resumeRoute("previous-region", recovering: false) == "new")
    #expect(try next.resumeRoute("spare", recovering: true) == "spare")
    #expect(throws: WireError.self) { try next.route(for: "previous-region") }
    try next.clampHandover(to: 100, now: 99)
    #expect(next.freeRemainingMs == 1000)
    try next.clampHandover(to: 100, now: 97)
    #expect(next.freeRemainingMs == 1000)
    #expect(throws: WireError.self) { try next.clampHandover(to: 100, now: 100) }
  }

  @Test func confirmedGatewaySubset() throws {
    var item = ProductProfile(id: "", expires: 0, jwt: "", slot: 29, client: Data(),
      ca: Data(), servers: ["a": Data(), "b": Data()])
    #expect(try item.confirmedPeers() == ["a", "b"])
    #expect(try item.route(for: "b") == "b")
    item.gateways = ["b"]
    #expect(try item.route(for: "a") == "b")
    #expect(throws: WireError.self) { try item.route(for: "c") }
    #expect(try item.confirmedPeers() == ["b"])
    let order = try item.orderedPeers()
    #expect(order == ["b","a"])
    #expect(try item.route(for: "a", recovering: true) == "a")
    #expect(throws: WireError.self) { try item.route(for: "c", recovering: true) }
    #expect(ProductRecovery.next(order, last: "b", failed: ["b"], installed: false) == "a")
    #expect(ProductRecovery.next(order, last: "a", failed: ["a","b"], installed: false) == nil)
    #expect(ProductRecovery.next(order, last: "a", failed: ["a","b"], installed: true) == "b")
    #expect(ProductRecovery.next(order, last: "b", failed: ["a","b"], installed: true) == "a")
    #expect(ProductRecovery.next(["b"], last: "b", failed: ["b"], installed: false) == nil)
    for bad in [[], ["a","a"], ["c"]] {
      item.gateways = bad
      #expect(throws: WireError.self) { try item.confirmedPeers() }
    }
  }

  @Test func secondOutageWhileRebuilding() throws {
    for order in [["a", "b"], ["b", "a"]] {
      var budget = RetryBudget()
      budget.authenticated()
      // B took over and A is still proving its path. Losing B must
      // never promote the unverified candidate, even after admission.
      var candidate = ExitHandoff(target: order[0], slot: 29)
      #expect(throws: WireError.self) { try candidate.promote() }
      _ = try candidate.admitted()
      #expect(throws: WireError.self) { try candidate.promote() }
      var last = order[1]
      var failed = Set<String>()
      for delay in [1.0, 2, 4, 8] {
        failed.insert(last)
        let wait = budget.next(renewing: false)
        #expect(wait == delay)
        let next = try #require(ProductRecovery.next(order, last: last, failed: failed, installed: true))
        #expect(next != last)
        last = next
      }
      let exhausted = budget.next(renewing: false)
      #expect(exhausted == nil)
    }
  }

  @Test func credentialTimeIncludesSleep() {
    let item = ProductProfile(id: "", expires: 13600, jwt: "", slot: 29, client: Data(),
      ca: Data(), servers: [:], installedAt: 9, serverEpoch: 10000)
    for skew: Int64 in [-300,-120,-30,-5,0,5,30,120,300] {
      for age: Int64 in [0,3599,3600,3700] {
        #expect(item.credentialTime(wall: 10000 + skew + age, elapsed: 9 + Double(age)) == 10000 + age)
      }
    }
    #expect(item.credentialTime(wall: 15000, elapsed: 1) == 15000)
  }

  @Test func wakeAndRenewalUseTheLatestReadableProfile() {
    let end = FreeEnd(window: 1000, due: 90)
    let later = FreeEnd(window: 5000, due: 200)
    let early = FreeEnd.decide(expected: end, at: 89) { fatalError("early read") }
    #expect(early == .wait(1))
    let failed = FreeEnd.decide(expected: end, at: 90) { throw CocoaError(.fileReadUnknown) }
    #expect(failed == .retry)
    let paid = FreeEnd.decide(expected: end, at: 95) { nil }
    #expect(paid == .paid)
    let replaced = FreeEnd.decide(expected: end, at: 95) { later }
    #expect(replaced == .replace(later))
    let stop = FreeEnd.decide(expected: end, at: 95) { end }
    #expect(stop == .disconnect)
    let duplicate = FreeEnd.decide(expected: nil, at: 95) { fatalError("consumed") }
    #expect(duplicate == .ignore)
  }

  @Test func delayedInstallAndRebootUseTheCorrectClock() {
    for delay in [0.0, 2.0, 10.0] {
      let product = ProductProfile(id: "fixture", expires: 1000, jwt: "", slot: 29,
        client: Data(), ca: Data(), servers: [:], freeUntil: 1000,
        freeRemainingMs: 900000, installedAt: 100 + delay)
      #expect(product.deadline(now: 200, wall: 200)?.due == 1000 + delay)
      #expect(product.deadline(now: 2, wall: 990)?.due == 12)
      #expect(product.deadline(now: 2, wall: 1100)?.due == 2)
    }
  }

  @Test func plannedStopRequiresTheOriginalWindowAndElapsedTime() {
    let end = FreeEnd(window: 1000, due: 90)
    #expect(!end.expired(at: 89.999, current: 1000))
    #expect(end.expired(at: 90, current: 1000))
    #expect(end.expired(at: 3600, current: 1000))
    #expect(!end.expired(at: 3600, current: nil))
    #expect(!end.expired(at: 3600, current: 5000))
  }

  @Test func cachedWindowUsesInstallationTimeAndPaidReplacementCancelsExpiry() async throws {
    // A quarter-second grant exercises the actual continuous clock. No
    // keychain, system VPN or network is needed for this scheduling test.
    var product = ProductProfile(id: "fixture", expires: 1, jwt: "", slot: 29,
                                 client: Data(), ca: Data(), servers: [:],
                                 freeUntil: 1000, freeRemainingMs: 250, installedAt: FreeEnd.now)
    let original = try #require(product.freeEnd)
    try await Task.sleep(nanoseconds: 300_000_000)
    let cached = try #require(product.freeEnd)
    #expect(cached.due == original.due)
    #expect(cached.expired(at: FreeEnd.now, current: product.freeUntil))
    product.freeUntil = nil
    #expect(product.freeEnd == nil)
    #expect(!cached.expired(at: FreeEnd.now, current: product.freeUntil))
  }

  static let intent = ManagerIntent.make(provider: TunnelManager.providerID, gateway: "192.0.2.7",
                                         profile: "profile-1", wanted: true, reconnect: true, state: .valid)!

  @Test func intentCapturesEverythingAndRestartsOnDemand() {
    let intent = Self.intent
    #expect(intent.enabled && intent.includeAllNetworks && !intent.excludeLocalNetworks)
    #expect(!intent.enforceRoutes)
    #expect(intent.onDemand && intent.rules == [.connectAny])
    let quiet = ManagerIntent.make(provider: "p", gateway: "192.0.2.7", profile: "id", wanted: true,
                                   reconnect: false, state: .valid)
    #expect(quiet?.onDemand == false && quiet?.rules == [])
    #expect(quiet?.includeAllNetworks == true)
    for state in [ManagerIntent.ProfileState.missing, .invalid] {
      #expect(ManagerIntent.make(provider: "p", gateway: "192.0.2.7", profile: "id", wanted: true,
                                 reconnect: true, state: state) == nil)
    }
    #expect(ManagerIntent.make(provider: "p", gateway: "192.0.2.7", profile: "id", wanted: false,
                               reconnect: true, state: .valid) == nil)
    #expect(ManagerIntent.make(provider: "p", gateway: "", profile: "id", wanted: true,
                               reconnect: true, state: .valid) == nil)
  }

  // Apple push, carrier services and device links stay outside on purpose.
  @Test func systemExceptionsAreSetDeliberately() {
    let intent = Self.intent
    #expect(intent.excludeAPNs && intent.excludeCellularServices && intent.excludeDeviceCommunication)
    let manager = NETunnelProviderManager()
    TunnelManager.apply(intent, to: manager)
    let saved = manager.protocolConfiguration as? NETunnelProviderProtocol
    #expect(saved?.excludeAPNs == true && saved?.excludeCellularServices == true)
    #expect(saved?.excludeLocalNetworks == false && saved?.enforceRoutes == false)
    if #available(iOS 17.4, macOS 14.4, *) {
      let device = saved?.excludeDeviceCommunication
      #expect(device == true)
      saved?.excludeDeviceCommunication = false
      #expect(!intent.matches(TunnelManager.snapshot(manager)))
      saved?.excludeDeviceCommunication = true
    }
    saved?.excludeAPNs = false
    #expect(!intent.matches(TunnelManager.snapshot(manager)))
  }

  @Test func onlyANetworkFailureResumesByItself() {
    func blockage(_ cause: DropCause, routes: Bool = true) -> Blockage {
      DropOutcome.decide(routesInstalled: routes, cause: cause).blockage
    }
    #expect(blockage(.retriesExhausted) == .waiting)
    #expect(blockage(.rejected) == .terminal && blockage(.credentialsInvalid) == .terminal)
    #expect(blockage(.transportLost) == .none && blockage(.stop(.userInitiated)) == .none)
    #expect(blockage(.retriesExhausted, routes: false) == .none)
    #expect(Blockage.waiting.resumes(pathUsable: true) && !Blockage.waiting.resumes(pathUsable: false))
    #expect(!Blockage.terminal.resumes(pathUsable: true) && !Blockage.none.resumes(pathUsable: true))

    var budget = RetryBudget()
    budget.authenticated()
    for _ in 0..<5 { _ = budget.next(renewing: false) }
    let waits = (0..<7).map { _ in budget.resume() }
    #expect(waits == [2, 4, 8, 16, 30, 30, 30])
    let round = (0..<4).map { _ in budget.next(renewing: false) }
    #expect(round == [2, 4, 8, nil])
    budget.authenticated()
    let fresh = budget.resume()
    #expect(fresh == 2)

    var paths = PathReducer()
    _ = paths.observe(Net.offline)
    #expect(!paths.arrived && !paths.online)
    _ = paths.observe(Net.home)
    #expect(paths.arrived && paths.online)
    _ = paths.observe(Net.home)
    #expect(!paths.arrived && paths.online)
    _ = paths.observe(Net.cafe)
    #expect(paths.arrived)
    _ = paths.observe(Net.offline)
    #expect(!paths.arrived && !paths.online)
  }

  @Test func savedConfigurationMustMatchEveryField() {
    let intent = Self.intent
    #expect(intent.matches(intent))
    #expect(!intent.matches(nil))
    let changes: [(inout ManagerIntent) -> Void] = [
      { $0.provider = "other" }, { $0.gateway = "192.0.2.8" }, { $0.profile = "profile-2" },
      { $0.enabled = false }, { $0.includeAllNetworks = false }, { $0.excludeLocalNetworks = true },
      { $0.enforceRoutes = true }, { $0.excludeCellularServices = false }, { $0.excludeAPNs = false },
      { $0.excludeDeviceCommunication = false },
      { $0.onDemand = false }, { $0.rules = [] }, { $0.rules = [.other] },
      { $0.rules = [.connectAny, .connectAny] }
    ]
    for change in changes {
      var saved = intent
      change(&saved)
      #expect(!intent.matches(saved))
    }
  }

  @Test func managerRoundTripAndForeignRules() {
    let manager = NETunnelProviderManager()
    #expect(TunnelManager.snapshot(manager) == nil)
    TunnelManager.apply(Self.intent, to: manager)
    #expect(Self.intent.matches(TunnelManager.snapshot(manager)))
    #expect(manager.isOnDemandEnabled && manager.onDemandRules?.count == 1)
    let saved = manager.protocolConfiguration as? NETunnelProviderProtocol
    #expect(saved?.includeAllNetworks == true && saved?.excludeLocalNetworks == false)

    saved?.includeAllNetworks = false
    #expect(!Self.intent.matches(TunnelManager.snapshot(manager)))
    saved?.includeAllNetworks = true
    manager.isOnDemandEnabled = false
    #expect(!Self.intent.matches(TunnelManager.snapshot(manager)))

    let home = NEOnDemandRuleConnect()
    home.ssidMatch = ["home"]
    let wifi = NEOnDemandRuleConnect()
    wifi.interfaceTypeMatch = .wiFi
    let probe = NEOnDemandRuleConnect()
    probe.probeURL = URL(string: "https://example.invalid/")
    #expect(TunnelManager.rule(NEOnDemandRuleConnect()) == .connectAny)
    for rule in [home, wifi, probe, NEOnDemandRuleDisconnect(), NEOnDemandRuleIgnore()] as [NEOnDemandRule] {
      #expect(TunnelManager.rule(rule) == .other)
    }

    var quiet = Self.intent
    quiet.onDemand = false
    quiet.rules = []
    TunnelManager.apply(quiet, to: manager)
    #expect(!manager.isOnDemandEnabled && manager.onDemandRules == nil)
    #expect(quiet.matches(TunnelManager.snapshot(manager)))
  }

  @Test func withdrawalAndRemovalReadDifferently() {
    #expect(ConfigurationState.of(wanted: false, exists: false, enabled: false, matches: false) == .absent)
    #expect(ConfigurationState.of(wanted: false, exists: true, enabled: false, matches: false) == .idle)
    #expect(ConfigurationState.of(wanted: true, exists: true, enabled: true, matches: true) == .ready)
    #expect(ConfigurationState.of(wanted: true, exists: false, enabled: false, matches: false) == .removed)
    #expect(ConfigurationState.of(wanted: true, exists: true, enabled: false, matches: true) == .disabled)
    #expect(ConfigurationState.of(wanted: true, exists: true, enabled: true, matches: false) == .altered)
  }

  @Test func stopReasonsFollowTheSystemValues() {
    let system: [(NEProviderStopReason, StopCause)] = [
      (.none, .none), (.userInitiated, .userInitiated), (.providerFailed, .providerFailed),
      (.noNetworkAvailable, .noNetwork), (.unrecoverableNetworkChange, .networkChanged),
      (.providerDisabled, .providerDisabled), (.authenticationCanceled, .authenticationCanceled),
      (.configurationFailed, .configurationFailed), (.idleTimeout, .idleTimeout),
      (.configurationDisabled, .configurationDisabled), (.configurationRemoved, .configurationRemoved),
      (.superceded, .superceded), (.userLogout, .userLogout), (.userSwitch, .userSwitch),
      (.connectionFailed, .connectionFailed), (.sleep, .sleep), (.appUpdate, .appUpdate)
    ]
    for (reason, cause) in system { #expect(StopCause(system: reason.rawValue) == cause) }
    #expect(StopCause(system: 17) == .internalError)
    #expect(StopCause(system: 99) == .unknown)
    let withdrawn = Set(StopCause.allCases.filter(\.withdrawn))
    #expect(withdrawn == [.userInitiated, .providerDisabled, .authenticationCanceled,
                          .configurationDisabled, .configurationRemoved, .superceded, .userLogout])
  }

  @Test func installedRoutesSurviveEveryFailure() {
    func decide(_ routes: Bool, _ cause: DropCause) -> DropOutcome {
      DropOutcome.decide(routesInstalled: routes, cause: cause)
    }
    #expect(decide(true, .transportLost) == DropOutcome(routes: .reassert, disableOnDemand: false))
    #expect(decide(true, .retriesExhausted) == DropOutcome(routes: .blocked, disableOnDemand: false))
    #expect(decide(true, .rejected) == DropOutcome(routes: .blocked, disableOnDemand: true))
    #expect(decide(true, .credentialsInvalid) == DropOutcome(routes: .blocked, disableOnDemand: true))
    #expect(decide(false, .transportLost) == DropOutcome(routes: .terminate, disableOnDemand: false))
    #expect(decide(false, .retriesExhausted) == DropOutcome(routes: .terminate, disableOnDemand: false))
    #expect(decide(false, .rejected) == DropOutcome(routes: .terminate, disableOnDemand: true))
    #expect(decide(false, .credentialsInvalid) == DropOutcome(routes: .terminate, disableOnDemand: true))
    for cause in StopCause.allCases {
      for routes in [true, false] {
        #expect(decide(routes, .stop(cause)) == DropOutcome(routes: .terminate, disableOnDemand: cause.withdrawn))
      }
    }
  }

  @Test func localFailuresAreClassified() {
    #expect(DropCause.of(WireError.profile) == .credentialsInvalid)
    #expect(DropCause.of(WireError.key) == .credentialsInvalid)
    #expect(DropCause.of(WireError.transport) == .transportLost)
    #expect(DropCause.of(WireError.busy) == .transportLost)
    #expect(DropCause.of(CocoaError(.coderInvalidValue)) == .credentialsInvalid)
    #expect(DropCause.rejected.failure(.handshakeFailed) == .accessRejected)
    #expect(DropCause.credentialsInvalid.failure(.handshakeFailed) == .credentialsInvalid)
    #expect(DropCause.transportLost.failure(.leaseFailed) == .leaseFailed)
    #expect(TunnelStartFailure.accessRejected.rawValue == 5 && TunnelStartFailure.credentialsInvalid.rawValue == 6)
  }

  @Test func protectionIsOnlyClaimedWithRoutesAndForwarding() {
    for starting in [true, false] {
      for routes in [true, false] {
        for forwarding in [true, false] {
          for retrying in [true, false] {
            let phase = LinkPhase.of(starting: starting, routes: routes, forwarding: forwarding, retrying: retrying)
            #expect((phase == .protected) == (routes && forwarding))
            #expect(phase.reasserting == (routes && !forwarding))
          }
        }
      }
    }
    #expect(LinkPhase.of(starting: true, routes: true, forwarding: false, retrying: true) == .recovering)
    #expect(LinkPhase.of(starting: true, routes: true, forwarding: false, retrying: false) == .blocked)
    #expect(LinkPhase.of(starting: true, routes: false, forwarding: false, retrying: true) == .starting)
    #expect(LinkPhase.of(starting: false, routes: false, forwarding: false, retrying: true) == .stopped)
  }

  @Test func repeatedSystemStartsAreHeld() {
    #expect((0...7).map { StartThrottle.hold(failures: $0, manual: false) } == [0, 1, 2, 5, 10, 30, 30, 30])
    #expect((0...7).allSatisfy { StartThrottle.hold(failures: $0, manual: true) == 0 })
    #expect(StartThrottle.hold(failures: -3, manual: false) == 0)
    #expect(StartThrottle.failures(4, last: 1000, now: 1599) == 4)
    #expect(StartThrottle.failures(4, last: 1000, now: 1600) == 0)
    #expect(StartThrottle.failures(4, last: 1000, now: 900) == 0)
    #expect(StartThrottle.retire(.accessRejected, profileValid: true))
    #expect(StartThrottle.retire(.credentialsInvalid, profileValid: false))
    // A locked keychain before first unlock reads as invalid inside the provider.
    #expect(!StartThrottle.retire(.credentialsInvalid, profileValid: true))
    for passing in [TunnelStartFailure.leaseFailed, .handshakeFailed, .setupTimeout, .networkSettingsFailed] {
      #expect(!StartThrottle.retire(passing, profileValid: false))
      #expect(!StartThrottle.retire(passing, profileValid: true, repeats: 2))
      // The app stops a loop it has watched fail three times.
      #expect(StartThrottle.retire(passing, profileValid: true, repeats: 3))
    }
  }

  @Test func reconnectPreferenceAndLegacyFlag() {
    func change(_ requested: Bool, legacy: Bool = false, preference: Bool = true, wanted: Bool = true) -> ReconnectChange {
      ReconnectChange.of(requested: requested, legacy: legacy, preference: preference, wanted: wanted)
    }
    #expect(change(true) == ReconnectChange(preference: true, clearLegacy: false, onDemand: true))
    #expect(change(true, wanted: false) == ReconnectChange(preference: true, clearLegacy: false, onDemand: false))
    #expect(change(false) == ReconnectChange(preference: false, clearLegacy: false, onDemand: false))
    // Retiring the old flag keeps the new default.
    #expect(change(false, legacy: true) == ReconnectChange(preference: nil, clearLegacy: true, onDemand: true))
    #expect(change(false, legacy: true, wanted: false) == ReconnectChange(preference: nil, clearLegacy: true, onDemand: false))
    #expect(change(false, legacy: true, preference: false) == ReconnectChange(preference: nil, clearLegacy: true, onDemand: false))
    #expect(change(true, legacy: true) == ReconnectChange(preference: true, clearLegacy: true, onDemand: true))
  }

  @Test func ipv6IsAlwaysCapturedAndDroppedWithoutDualExit() {
    for dual in [false, true] {
      let profile = Profile(challenge: Data(), gateway: "10.0.0.1", slot: 3, dual: dual,
                            ca: Data(), client: Data(), server: Data())
      let settings = TunnelPolicy.settings(profile)
      #expect(settings.ipv4Settings?.includedRoutes?.count == 1)
      #expect(settings.ipv4Settings?.includedRoutes?.first?.destinationAddress == "0.0.0.0")
      #expect(settings.ipv4Settings?.includedRoutes?.first?.destinationSubnetMask == "0.0.0.0")
      #expect((settings.ipv4Settings?.excludedRoutes ?? []).isEmpty)
      #expect(settings.ipv6Settings?.includedRoutes?.count == 1)
      #expect(settings.ipv6Settings?.includedRoutes?.first?.destinationAddress == "::")
      #expect(settings.ipv6Settings?.includedRoutes?.first?.destinationNetworkPrefixLength == 0)
      #expect((settings.ipv6Settings?.excludedRoutes ?? []).isEmpty)
      #expect(settings.dnsSettings?.servers == ["1.1.1.1"])
      #expect(settings.dnsSettings?.matchDomains == [""])
      let v6 = Data(repeating: 0x60, count: 40)
      #expect((TunnelPolicy.family(v6, dual: dual) == AF_INET6) == dual)
      #expect(TunnelPolicy.family(Data(repeating: 0x45, count: 20), dual: dual) == AF_INET)
    }
  }

  @Test func networkIdentitySeparatesTwoNetworksOfOneType() {
    let home = TunnelPolicy.identity(name: "en0", v4: ["192.168.1.20"], v6: ["fe80::1", "2001:db8::5"])
    #expect(home == "en0,192.168.1.20")
    #expect(TunnelPolicy.identity(name: "en0", v4: ["10.0.0.9"], v6: []) != home)
    #expect(TunnelPolicy.identity(name: "en0", v4: ["169.254.3.4"], v6: ["FE80::1"]) == "en0")
    #expect(TunnelPolicy.identity(name: "pdp_ip0", v4: [], v6: ["2001:db8::9", "2001:db8::1", "fe80::2"])
            == "pdp_ip0,2001:db8::1,2001:db8::9")
    #expect(TunnelPolicy.interfaceIdentity(nil) == "")
    #expect(TunnelPolicy.interfaceIdentity("lo0").hasPrefix("lo0,127.0.0.1"))
    #expect(PathSnapshot(status: .unsatisfied, link: .wifi, identity: home).key == nil)
    #expect(PathSnapshot(status: .satisfied, link: nil).key == nil)
    #expect(PathSnapshot(status: .satisfied, link: .wifi, identity: home).key == "wifi|" + home)
  }

  @Test func sameTypeNetworkChangeRenewsOnce() {
    var paths = PathReducer()
    let first = paths.observe(Net.home)
    #expect(first == nil)
    let opened = paths.establish(paths.usable)
    #expect(opened == nil)
    let duplicate = paths.observe(Net.home)
    #expect(duplicate == nil)
    let moved = paths.observe(Net.cafe)
    #expect(moved?.delay == PathReducer.debounce && moved?.abandonStandby == true)
    let again = paths.observe(Net.cafe)
    #expect(again == nil)
    let ticket = moved?.ticket ?? 0
    #expect(paths.current(ticket))
    let renew = paths.confirm(ticket, stale: false)
    let repeated = paths.confirm(ticket, stale: true)
    #expect(renew && !repeated)
  }

  @Test func newerEventReplacesAnOlderCheck() {
    var paths = PathReducer()
    _ = paths.observe(Net.home)
    _ = paths.establish(nil)
    let away = paths.observe(Net.cellular)
    let back = paths.observe(Net.home)
    #expect(back?.delay == PathReducer.settle && back?.abandonStandby == false)
    let old = paths.confirm(away?.ticket ?? 0, stale: true)
    let healthy = paths.confirm(back?.ticket ?? 0, stale: false)
    #expect(!old && !healthy)

    let offline = paths.observe(Net.offline)
    let revision = paths.revision
    let stillOffline = paths.observe(Net.offline)
    #expect(offline == nil && stillOffline == nil && paths.revision == revision && paths.offline)
    let restored = paths.observe(Net.home)
    #expect(restored?.delay == PathReducer.settle)
    let stale = paths.confirm(restored?.ticket ?? 0, stale: true)
    #expect(stale)

    let pending = paths.observe(Net.cafe)
    _ = paths.observe(Net.offline)
    let cancelled = paths.confirm(pending?.ticket ?? 0, stale: true)
    #expect(!cancelled)
  }

  @Test func wakeChecksOnlyAnOpenSession() {
    var paths = PathReducer()
    let early = paths.wake()
    #expect(early == nil)
    _ = paths.observe(Net.home)
    let idle = paths.wake()
    #expect(idle == nil)
    _ = paths.establish(nil)
    let check = paths.wake()
    #expect(check?.delay == PathReducer.settle && check?.abandonStandby == false)
    let live = paths.confirm(check?.ticket ?? 0, stale: false)
    #expect(!live)
    _ = paths.observe(Net.offline)
    let dark = paths.wake()
    #expect(dark == nil)
    paths.drop()
    _ = paths.observe(Net.home)
    let dropped = paths.wake()
    #expect(dropped == nil)

    // A session opened on a network that has already been replaced moves at once.
    var late = PathReducer()
    _ = late.observe(Net.home)
    let key = late.usable
    _ = late.observe(Net.cafe)
    let behind = late.establish(key)
    #expect(behind?.delay == PathReducer.debounce)
    let renew = late.confirm(behind?.ticket ?? 0, stale: false)
    #expect(renew)

    #expect(!PathReducer.stale(age: -1, fast: true) && !PathReducer.stale(age: 1399, fast: true))
    #expect(PathReducer.stale(age: 1400, fast: true) && !PathReducer.stale(age: 2799, fast: false))
    #expect(PathReducer.stale(age: 2800, fast: false))
  }
}

enum Net {
  static let offline = PathSnapshot(status: .unsatisfied, link: nil)
  static let home = wifi("192.168.1.20")
  static let cafe = wifi("10.44.0.31")
  static let cellular = PathSnapshot(status: .satisfied, link: .cellular,
                                     identity: TunnelPolicy.identity(name: "pdp_ip0", v4: ["10.20.0.2"], v6: []))
  static func wifi(_ address: String) -> PathSnapshot {
    PathSnapshot(status: .satisfied, link: .wifi, identity: TunnelPolicy.identity(name: "en0", v4: [address], v6: []))
  }
}

// A model of the system, the app and the provider on one virtual clock.
// The provider half follows PacketTunnelProvider step for step and calls the
// shared decisions. Sockets, the gateway and the system are scripted.
final class LifecycleModel {
  enum Dial { case ok, fail, leaseFail, rejected }
  enum Removal: Equatable { case stop(StopCause), killed, failure }
  final class Link {
    let key: String?
    var ready = false
    var expired = false
    init(key: String?) { self.key = key }
  }

  static let handshake = 0.2
  // The worker notices a dead association later than the wake check.
  static let detect = 5.0
  static let restart = 1.0

  // World
  private(set) var now = 0.0
  private var timers = [(at: Double, order: Int, run: () -> Void)]()
  private var order = 0
  private(set) var path = Net.home
  var dial = Dial.ok
  var credentialsValid = true
  var locked = false
  var appRunning = true
  var reconnect = true

  // Saved system configuration and the app's own record
  private(set) var saved: ManagerIntent?
  private(set) var wanted = false

  // Provider
  private(set) var running = false
  private(set) var started = false
  private(set) var reasserting = false
  private(set) var routes = false
  private(set) var session: Link?
  private(set) var candidate: Link?
  private(set) var blocked = false
  private(set) var terminal: TunnelStartFailure?
  private var manual = false
  private var retry = RetryBudget()
  private var gate = TransportGate()
  private var paths = PathReducer()
  private var generation = 0
  private var holdToken = 0
  private var heal = HealSchedule()
  // Where in the jitter window the slow timer lands, and when it is due.
  var spread = 0.5
  private(set) var healAt: Double?
  // Survive the provider process.
  private var failures = 0
  private var failureAt: Int64 = 0
  private(set) var lastStop = StopCause.none
  // Failed starts the running app has seen in a row.
  private var watched = 0

  // Record
  private(set) var removals = [Removal]()
  private(set) var starts = 0
  private(set) var renewals = 0
  private(set) var dials = 0
  private(set) var rounds = 0
  private(set) var reassertions = 0
  private(set) var violations = [String]()

  var phase: LinkPhase {
    LinkPhase.of(starting: running, routes: routes, forwarding: session?.ready == true, retrying: !blocked)
  }
  // What NEVPNStatus shows the app.
  var status: String {
    guard running else { return "disconnected" }
    guard started else { return "connecting" }
    return reasserting ? "reasserting" : "connected"
  }
  var configuration: ConfigurationState {
    let intent = saved.flatMap {
      ManagerIntent.make(provider: $0.provider, gateway: $0.gateway, profile: $0.profile, wanted: true,
                         reconnect: reconnect, state: .valid)
    }
    return ConfigurationState.of(wanted: wanted, exists: saved != nil, enabled: saved?.enabled == true,
                                 matches: intent?.matches(saved) == true)
  }

  // MARK: clock

  private func after(_ delay: Double, _ run: @escaping () -> Void) {
    order += 1
    timers.append((now + delay, order, run))
  }

  // Provider timers die with the process.
  private func later(_ delay: Double, _ run: @escaping () -> Void) {
    let epoch = generation
    after(delay) { if self.generation == epoch { run() } }
  }

  func advance(_ seconds: Double) {
    let end = now + seconds
    while let index = timers.indices.filter({ timers[$0].at <= end })
      .min(by: { (timers[$0].at, timers[$0].order) < (timers[$1].at, timers[$1].order) }) {
      let timer = timers.remove(at: index)
      now = max(now, timer.at)
      timer.run()
      audit()
    }
    now = end
  }

  private func audit() {
    if status == "connected" && !(routes && session?.ready == true) {
      violations.append("protection claimed without routes at \(now)")
    }
    if phase == .protected && !routes { violations.append("protected phase without routes at \(now)") }
    if reasserting && !routes { violations.append("recovering without routes at \(now)") }
    if blocked && !routes { violations.append("blocked without routes at \(now)") }
    if heal.armed && !(running && routes) { violations.append("heal pending without routes at \(now)") }
    if heal.armed && terminal != nil { violations.append("heal pending after a refusal at \(now)") }
    if healAt != nil && blockage != .waiting { violations.append("slow timer outside a network block at \(now)") }
    if !running && (routes || session != nil) { violations.append("state left after exit at \(now)") }
  }

  // MARK: user and system

  func connectTapped() {
    guard !running, let intent = ManagerIntent.make(
      provider: TunnelManager.providerID, gateway: "192.0.2.7", profile: "profile-1", wanted: true,
      reconnect: reconnect, state: credentialsValid && !locked ? .valid : .invalid) else { return }
    saved = intent
    wanted = true
    start(manual: true)
    audit()
  }

  func disconnectTapped() {
    wanted = false
    // On demand goes first, as in TunnelManager.
    saved?.onDemand = false
    saved?.rules = []
    stop(.userInitiated)
  }

  func setReconnect(_ enabled: Bool) {
    let change = ReconnectChange.of(requested: enabled, legacy: false, preference: reconnect, wanted: wanted)
    if let preference = change.preference { reconnect = preference }
    saved?.onDemand = change.onDemand
    saved?.rules = change.onDemand ? [.connectAny] : []
    restartOnDemand()
  }

  func stop(_ reason: StopCause) {
    guard running else { return }
    lastStop = reason
    let outcome = DropOutcome.decide(routesInstalled: routes, cause: .stop(reason))
    if outcome.routes != .terminate { violations.append("stop kept routes") }
    terminate(nil, .stop(reason), stopping: true)
    switch reason {
    case .configurationRemoved: saved = nil
    case .configurationDisabled, .providerDisabled, .superceded: saved?.enabled = false
    default: break
    }
    restartOnDemand()
    audit()
  }

  // The provider process dies. The system removes its routes.
  func kill() {
    guard running else { return }
    generation += 1
    holdToken += 1
    cancelHeal()
    session = nil
    candidate = nil
    blocked = false
    terminal = nil
    reasserting = false
    if routes {
      routes = false
      removals.append(.killed)
    }
    running = false
    restartOnDemand()
    audit()
  }

  func move(to next: PathSnapshot) {
    path = next
    observe()
    watch()
    audit()
  }

  // The gateway or a middlebox forgets the association.
  func expire() {
    session?.expired = true
    watch()
  }

  func sleep(_ seconds: Double, forgotten: Bool, wakeOn next: PathSnapshot? = nil) {
    // PacketTunnelProvider.sleep only answers the system. Nothing changes
    // until the wake, and the wake itself never removes routes.
    let before = routes
    defer { if before && !routes { violations.append("sleep or wake removed routes at \(now)") } }
    timers = timers.map { ($0.at + seconds, $0.order, $0.run) }
    now += seconds
    if forgotten {
      session?.expired = true
      candidate?.expired = true
    }
    if running, let check = paths.wake() { schedule(check) }
    if running { resume() }
    if let next { path = next; observe() }
    watch()
    audit()
  }

  // The app asks a paused provider why, as TunnelManager.reconcile does.
  func appPoll() {
    guard appRunning, running, phase == .blocked, let terminal, saved?.onDemand == true,
          StartThrottle.retire(terminal, profileValid: credentialsValid) else { return }
    saved?.onDemand = false
    saved?.rules = []
  }

  private func restartOnDemand() {
    after(Self.restart) {
      guard !self.running, let saved = self.saved, saved.enabled, saved.onDemand else { return }
      self.start(manual: false)
    }
  }

  private func ended(_ failure: TunnelStartFailure?) {
    if let failure, appRunning {
      watched += 1
      if saved?.onDemand == true,
         StartThrottle.retire(failure, profileValid: credentialsValid, repeats: watched) {
        saved?.onDemand = false
        saved?.rules = []
        wanted = false
      }
    }
    restartOnDemand()
  }

  // MARK: provider

  private func start(manual: Bool) {
    guard !running, saved?.enabled == true else { return }
    starts += 1
    running = true
    started = false
    reasserting = false
    self.manual = manual
    retry = RetryBudget()
    gate = TransportGate()
    paths = PathReducer()
    cancelHeal()
    blocked = false
    terminal = nil
    // The model reads the world directly. The provider learns the first
    // path just after it dials and records it when the session opens.
    observe()
    connect()
  }

  private func observe() {
    guard running else { return }
    if let check = paths.observe(path) { schedule(check) }
    if paths.arrived { resume() }
    if gate.update(available: path.status != .unsatisfied) { connect() }
  }

  private var blockage: Blockage { blocked ? (terminal == nil ? .waiting : .terminal) : .none }

  private func resume() {
    guard blockage.resumes(pathUsable: paths.online) else { return }
    blocked = false
    reasserting = phase.reasserting
    healAt = nil
    let ticket = heal.round(after: retry.resume())
    rounds += 1
    later(ticket.delay) {
      guard self.heal.due(ticket.id), self.session == nil, self.routes, !self.blocked else { return }
      guard self.paths.online else {
        self.blocked = true
        self.armHeal()
        return
      }
      self.connect()
    }
  }

  private func armHeal() {
    guard let ticket = heal.arm(blockage, spread: spread) else {
      if blockage != .waiting { healAt = nil }
      return
    }
    healAt = now + ticket.delay
    later(ticket.delay) {
      guard self.heal.due(ticket.id) else { return }
      self.healAt = nil
      if self.blockage.resumes(pathUsable: self.paths.online) { self.resume() } else { self.armHeal() }
    }
  }

  private func cancelHeal() {
    heal.cancel()
    healAt = nil
  }

  private func dead(_ link: Link) -> Bool { link.expired || link.key == nil || link.key != path.key }

  private func watch() {
    guard let link = session, link.ready else { return }
    later(Self.detect) { if self.session === link, self.dead(link) { self.lost() } }
  }

  private func schedule(_ check: PathReducer.Check) {
    guard let active = session, active.ready else { return }
    later(check.delay) {
      guard self.session === active, self.paths.current(check.ticket) else { return }
      guard self.candidate == nil else {
        self.schedule(PathReducer.Check(ticket: check.ticket, delay: 1, abandonStandby: false))
        return
      }
      if self.paths.confirm(check.ticket, stale: self.dead(active)) { self.renewSession() }
    }
  }

  private func connect() {
    guard credentialsValid, !locked else { reject(.credentialsInvalid); return }
    launch(switching: false)
  }

  private func renewSession() {
    candidate = nil
    guard credentialsValid, !locked else { lost(renewing: true); return }
    launch(switching: true)
  }

  private func launch(switching: Bool) {
    let link = Link(key: paths.usable)
    if switching { candidate = link } else { session = link }
    dials += 1
    later(dial == .ok && !dead(link) ? Self.handshake : 1) {
      guard self.session === link || self.candidate === link else { return }
      switch self.dial == .ok && self.dead(link) ? .fail : self.dial {
      case .ok:
        if switching {
          link.ready = true
          self.session = link
          self.candidate = nil
          self.retry.authenticated()
          self.renewals += 1
          self.adopt(link)
        } else {
          self.routes = true
          self.activate(link)
        }
      case .fail: if switching { self.candidate = nil } else { self.lost() }
      case .leaseFail: if switching { self.candidate = nil } else { self.lost(reason: .leaseFailed) }
      case .rejected: if switching { self.candidate = nil } else { self.reject(.rejected) }
      }
    }
  }

  private func activate(_ link: Link) {
    link.ready = true
    retry.authenticated()
    failures = 0
    watched = 0
    adopt(link)
    started = true
  }

  private func adopt(_ link: Link) {
    blocked = false
    terminal = nil
    cancelHeal()
    reasserting = phase.reasserting
    if let check = paths.establish(link.key) { schedule(check) }
  }

  private func suspend() {
    candidate = nil
    session = nil
    paths.drop()
  }

  private func apply(_ outcome: DropOutcome, _ failure: TunnelStartFailure) -> Bool {
    switch outcome.routes {
    case .terminate:
      terminate(failure, .failure, stopping: false)
      return false
    case .blocked:
      blocked = true
      if outcome.disableOnDemand { terminal = failure }
      armHeal()
    case .reassert:
      blocked = false
    }
    if !reasserting && phase.reasserting { reassertions += 1 }
    reasserting = phase.reasserting
    return true
  }

  private func lost(renewing: Bool = false, reason: TunnelStartFailure = .handshakeFailed) {
    gate.cancel()
    suspend()
    let delay = retry.next(renewing: renewing)
    let outcome = DropOutcome.decide(routesInstalled: routes, cause: delay == nil ? .retriesExhausted : .transportLost)
    guard apply(outcome, reason), outcome.routes == .reassert, let delay else { return }
    let ticket = gate.schedule()
    later(delay) { if self.gate.due(ticket) { self.connect() } }
  }

  private func reject(_ cause: DropCause) {
    if cause == .transportLost { lost(renewing: true); return }
    gate.cancel()
    let outcome = DropOutcome.decide(routesInstalled: routes, cause: cause)
    if outcome.routes != .terminate { suspend() }
    _ = apply(outcome, cause.failure(.handshakeFailed))
  }

  private func terminate(_ failure: TunnelStartFailure?, _ removal: Removal, stopping: Bool) {
    generation += 1
    holdToken += 1
    cancelHeal()
    candidate = nil
    session = nil
    paths = PathReducer()
    if routes {
      routes = false
      removals.append(removal)
      if removal == .failure { violations.append("a failure removed installed routes at \(now)") }
    }
    blocked = false
    reasserting = false
    if stopping {
      running = false
      return
    }
    guard !started else {
      running = false
      ended(failure)
      return
    }
    let count = StartThrottle.failures(failures, last: failureAt, now: Int64(now))
    failures = count + 1
    failureAt = Int64(now)
    let token = holdToken
    // The start stays pending, so the system shows connecting during the hold.
    after(StartThrottle.hold(failures: count, manual: manual)) {
      guard self.holdToken == token, self.running else { return }
      self.running = false
      self.ended(failure)
    }
  }
}

extension LifecycleTests {
  static func protected(_ configure: (LifecycleModel) -> Void = { _ in }) -> LifecycleModel {
    let model = LifecycleModel()
    configure(model)
    model.connectTapped()
    model.advance(10)
    #expect(model.phase == .protected && model.status == "connected" && model.routes)
    return model
  }

  // Routes, once installed, leave only through a stop or a killed process.
  static func expectSafe(_ model: LifecycleModel, removals: [LifecycleModel.Removal] = []) {
    #expect(model.violations == [])
    #expect(model.removals == removals)
  }

  @Test func wifiDropsAndReturnsOnTheSameNetwork() {
    let model = Self.protected()
    model.move(to: Net.offline)
    model.advance(6)
    #expect(model.phase == .recovering && model.status == "reasserting" && model.routes)
    model.advance(2)
    model.move(to: Net.home)
    model.advance(1)
    #expect(model.phase == .protected && model.dials == 2 && model.renewals == 0)
    Self.expectSafe(model)

    // A blip shorter than the worker's detection keeps the session.
    let brief = Self.protected()
    brief.move(to: Net.offline)
    brief.advance(1)
    brief.move(to: Net.home)
    brief.advance(30)
    #expect(brief.phase == .protected && brief.dials == 1 && brief.reassertions == 0)
    Self.expectSafe(brief)
  }

  @Test func wifiToCellularAndBackRenewsWithoutPausing() {
    let model = Self.protected()
    model.move(to: Net.cellular)
    model.advance(0.3)
    #expect(model.renewals == 0)
    model.advance(10)
    #expect(model.phase == .protected && model.renewals == 1 && model.reassertions == 0)
    model.move(to: Net.home)
    model.advance(10)
    #expect(model.phase == .protected && model.renewals == 2 && model.reassertions == 0 && model.dials == 3)
    Self.expectSafe(model)
  }

  @Test func wifiToADifferentWifiRenews() {
    // Straight from one network to the other.
    let direct = Self.protected()
    direct.move(to: Net.cafe)
    direct.advance(10)
    #expect(direct.phase == .protected && direct.renewals == 1 && direct.reassertions == 0)
    Self.expectSafe(direct)

    // With the usual short gap. The interface type never changes.
    let gap = Self.protected()
    gap.move(to: Net.offline)
    gap.advance(0.5)
    gap.move(to: Net.cafe)
    gap.advance(10)
    #expect(gap.phase == .protected && gap.renewals == 1 && gap.reassertions == 0)
    Self.expectSafe(gap)
  }

  @Test func flappingInsideTheDebounceWindow() {
    let back = Self.protected()
    for next in [Net.cellular, Net.home, Net.cellular, Net.home] {
      back.move(to: next)
      back.advance(0.1)
    }
    back.advance(30)
    #expect(back.phase == .protected && back.renewals == 0 && back.dials == 1)
    Self.expectSafe(back)

    let away = Self.protected()
    for next in [Net.cellular, Net.home, Net.cafe, Net.cellular] {
      away.move(to: next)
      away.advance(0.1)
    }
    away.advance(30)
    #expect(away.phase == .protected && away.renewals == 1 && away.reassertions == 0)
    Self.expectSafe(away)
  }

  @Test func lossDuringTheFirstHandshakeInstallsNothing() {
    let model = LifecycleModel()
    model.connectTapped()
    model.advance(0.1)
    model.move(to: Net.offline)
    model.advance(20)
    #expect(!model.routes && model.status == "disconnected" && model.removals == [])
    // The open app watched three failed starts and stopped the loop.
    #expect(model.saved?.onDemand == false && model.starts == 3)
    model.move(to: Net.home)
    model.advance(40)
    #expect(model.status == "disconnected" && model.starts == 3)
    model.connectTapped()
    model.advance(5)
    #expect(model.phase == .protected && model.saved?.onDemand == true)
    Self.expectSafe(model)

    // With the app closed the system keeps trying and the tunnel comes up.
    let closed = LifecycleModel()
    closed.connectTapped()
    closed.appRunning = false
    closed.advance(0.1)
    closed.move(to: Net.offline)
    closed.advance(120)
    #expect(!closed.routes && closed.status != "connected" && closed.saved?.onDemand == true)
    closed.move(to: Net.home)
    closed.advance(40)
    #expect(closed.phase == .protected && closed.starts > 3)
    Self.expectSafe(closed)
  }

  @Test func lossDuringRenewalKeepsRoutes() {
    let model = Self.protected()
    model.move(to: Net.cellular)
    model.advance(0.45)
    #expect(model.candidate != nil)
    model.move(to: Net.offline)
    model.advance(9)
    #expect(model.phase == .recovering && model.routes && model.renewals == 0)
    model.move(to: Net.cellular)
    model.advance(2)
    #expect(model.phase == .protected)
    Self.expectSafe(model)

    // The network changes again while the renewal is in flight.
    let twice = Self.protected()
    twice.move(to: Net.cellular)
    twice.advance(0.45)
    twice.move(to: Net.cafe)
    twice.advance(10)
    #expect(twice.phase == .protected && twice.renewals == 1 && twice.reassertions == 0)
    Self.expectSafe(twice)
  }

  // The path looks usable but nothing answers, for example a captive network.
  static func exhausted() -> LifecycleModel {
    let model = Self.protected()
    model.dial = .fail
    model.move(to: Net.cafe)
    model.advance(60)
    #expect(model.phase == .blocked && model.status == "reasserting" && model.routes)
    #expect(model.dials == 6 && model.terminal == nil)
    return model
  }

  @Test func exhaustedRetriesResumeWhenTheNetworkReturns() {
    let model = Self.exhausted()
    model.advance(200)
    // Before the slow timer nothing is spent without a new path.
    #expect(model.phase == .blocked && model.dials == 6)
    model.dial = .ok
    model.move(to: Net.home)
    #expect(model.phase == .recovering && model.routes)
    model.advance(1.9)
    #expect(model.dials == 6)
    model.advance(1)
    #expect(model.phase == .protected && model.status == "connected" && model.dials == 7)
    #expect(model.starts == 1)
    Self.expectSafe(model)
  }

  @Test func tenMinuteOutageThenWifiReturnsWithoutUserAction() {
    let model = Self.exhausted()
    model.advance(600)
    // One healing round ran on the stable network and failed.
    #expect(model.phase == .blocked && model.dials == 10 && model.rounds == 1)
    model.move(to: Net.offline)
    model.advance(600)
    // Without a path the timer spends nothing.
    #expect(model.phase == .blocked && model.routes && model.dials == 10 && model.rounds == 1)
    model.dial = .ok
    model.move(to: Net.home)
    model.advance(5)
    #expect(model.phase == .protected && model.dials == 11 && model.starts == 1)
    Self.expectSafe(model)

    // A wake on a usable network resumes too.
    let asleep = Self.exhausted()
    asleep.dial = .ok
    asleep.sleep(3600, forgotten: true)
    asleep.advance(5)
    #expect(asleep.phase == .protected && asleep.dials == 7)
    Self.expectSafe(asleep)
  }

  @Test func silentGatewayGetsBoundedRoundsPerNetworkChange() {
    let model = Self.exhausted()
    model.move(to: Net.home)
    model.advance(300)
    // One round: the resumed attempt and three retries, then blocked again.
    #expect(model.phase == .blocked && model.routes && model.dials == 10)
    model.advance(20)
    #expect(model.dials == 10)
    model.move(to: Net.cellular)
    model.advance(3.9)
    // The second round waits four seconds first.
    #expect(model.dials == 10 && model.phase == .recovering)
    model.advance(300)
    #expect(model.phase == .blocked && model.dials == 14)
    // Flapping during the wait cannot start a second round or shorten the wait.
    model.move(to: Net.home)
    for next in [Net.offline, Net.cafe, Net.offline, Net.home] {
      model.advance(1)
      model.move(to: next)
    }
    model.advance(3.9)
    #expect(model.dials == 14)
    model.dial = .ok
    model.advance(10)
    #expect(model.phase == .protected && model.dials == 15 && model.starts == 1)
    Self.expectSafe(model)
  }

  @Test func accessRejectedOnTheResumedAttemptIsTerminal() {
    let model = Self.exhausted()
    model.dial = .rejected
    model.move(to: Net.home)
    model.advance(30)
    #expect(model.phase == .blocked && model.terminal == .accessRejected && model.routes && model.dials == 7)
    model.appPoll()
    #expect(model.saved?.onDemand == false)
    model.dial = .ok
    model.move(to: Net.cellular)
    model.sleep(600, forgotten: false, wakeOn: Net.home)
    model.advance(600)
    #expect(model.phase == .blocked && model.dials == 7 && model.routes)
    Self.expectSafe(model)

    // Credentials that became invalid during the outage end the same way.
    let expired = Self.exhausted()
    expired.credentialsValid = false
    expired.move(to: Net.home)
    expired.advance(30)
    #expect(expired.phase == .blocked && expired.terminal == .credentialsInvalid && expired.dials == 6)
    expired.move(to: Net.cellular)
    expired.advance(600)
    #expect(expired.phase == .blocked && expired.dials == 6)
    Self.expectSafe(expired)
  }

  @Test func healScheduleHasOneTicketAndBoundedJitter() {
    var heal = HealSchedule()
    let refused = heal.arm(.terminal, spread: 0.5)
    let idle = heal.arm(.none, spread: 0.5)
    #expect(refused == nil && idle == nil && !heal.armed)
    let first = heal.arm(.waiting, spread: 0)
    #expect(first?.delay == 300 && heal.armed)
    let second = heal.arm(.waiting, spread: 1)
    #expect(second == nil)
    let fired = heal.due(first?.id ?? 0)
    let again = heal.due(first?.id ?? 0)
    #expect(fired && !again && !heal.armed)
    for (spread, delay) in [(-4.0, 300.0), (0.25, 315), (1, 360), (9, 360)] {
      var next = HealSchedule()
      #expect(next.arm(.waiting, spread: spread)?.delay == delay)
    }
    for _ in 0..<200 {
      var random = HealSchedule()
      let delay = random.arm(.waiting)?.delay ?? 0
      #expect((300...360).contains(delay))
    }

    // A round started by a path change or a wake takes the ticket over.
    let slow = heal.arm(.waiting, spread: 0)
    let round = heal.round(after: 4)
    #expect(round.delay == 4 && round.id != slow?.id)
    let stale = heal.due(slow?.id ?? 0)
    let stacked = heal.arm(.waiting, spread: 0)
    #expect(!stale && stacked == nil)
    let started = heal.due(round.id)
    #expect(started)

    // Disconnect and a refusal both clear a pending ticket.
    let pending = heal.arm(.waiting, spread: 0)
    heal.cancel()
    let cancelled = heal.due(pending?.id ?? 0)
    #expect(!cancelled && !heal.armed)
    let waiting = heal.arm(.waiting, spread: 0)
    _ = heal.arm(.terminal, spread: 0)
    let cleared = heal.due(waiting?.id ?? 0)
    #expect(!cleared && !heal.armed)
  }

  @Test func silentGatewayOnStableWifiHealsWithoutUserAction() {
    let model = Self.exhausted()
    model.advance(1200)
    // Three slow rounds in twenty minutes, four attempts each, routes kept.
    #expect(model.phase == .blocked && model.routes && model.rounds == 3 && model.dials == 18)
    #expect(model.status == "reasserting" && model.starts == 1)
    model.dial = .ok
    let due = model.healAt ?? 0
    model.advance(due - model.now - 1)
    #expect(model.phase == .blocked && model.dials == 18)
    model.advance(40)
    #expect(model.phase == .protected && model.status == "connected" && model.dials == 19)
    #expect(model.starts == 1 && model.healAt == nil)
    Self.expectSafe(model)

    // The jitter window bounds when the first slow round can start.
    for spread in [0.0, 1.0] {
      let edge = LifecycleModel()
      edge.spread = spread
      edge.connectTapped()
      edge.advance(10)
      edge.dial = .fail
      edge.move(to: Net.cafe)
      edge.advance(60)
      let wait = (edge.healAt ?? 0) - edge.now
      #expect(wait > 240 && wait <= 360)
    }
  }

  @Test func refusalOnAHealedAttemptIsTerminal() {
    let model = Self.exhausted()
    model.dial = .rejected
    model.advance(400)
    #expect(model.phase == .blocked && model.terminal == .accessRejected && model.routes)
    #expect(model.dials == 7 && model.rounds == 1 && model.healAt == nil)
    model.appPoll()
    #expect(model.saved?.onDemand == false)
    model.dial = .ok
    model.advance(7200)
    #expect(model.phase == .blocked && model.dials == 7 && model.rounds == 1 && model.routes)
    Self.expectSafe(model)
  }

  @Test func healTimerAroundSleepAndWakeStartsOneRound() {
    // The timer comes due just after a wake that already started a round.
    let model = Self.exhausted()
    model.dial = .ok
    model.advance((model.healAt ?? 0) - model.now - 1)
    model.sleep(900, forgotten: true)
    #expect(model.phase == .recovering && model.rounds == 1 && model.routes)
    model.advance(30)
    #expect(model.phase == .protected && model.dials == 7 && model.rounds == 1)
    Self.expectSafe(model)

    // The timer fires first. The wake during the round's wait adds nothing.
    let late = Self.exhausted()
    late.dial = .ok
    late.advance((late.healAt ?? 0) - late.now + 0.5)
    #expect(late.phase == .recovering && late.rounds == 1 && late.dials == 6)
    late.sleep(900, forgotten: true)
    late.advance(30)
    #expect(late.phase == .protected && late.dials == 7 && late.rounds == 1)
    Self.expectSafe(late)

    // A long sleep only delays the timer. Waking without a path spends no attempt.
    let asleep = Self.exhausted()
    asleep.sleep(86400, forgotten: true, wakeOn: Net.offline)
    asleep.advance(1000)
    #expect(asleep.phase == .blocked && asleep.rounds == 1 && asleep.dials == 6 && asleep.routes)
    #expect(asleep.healAt != nil)
    Self.expectSafe(asleep)
  }

  @Test func userDisconnectWhileWaitingForTheHealTimer() {
    let model = Self.exhausted()
    model.dial = .ok
    model.advance(100)
    #expect(model.healAt != nil)
    model.disconnectTapped()
    #expect(model.healAt == nil)
    model.advance(7200)
    #expect(model.status == "disconnected" && model.dials == 6 && model.rounds == 0 && model.starts == 1)
    Self.expectSafe(model, removals: [.stop(.userInitiated)])
  }

  @Test func userDisconnectDuringTheResumeWait() {
    let model = Self.exhausted()
    model.dial = .ok
    model.move(to: Net.home)
    model.advance(1)
    #expect(model.phase == .recovering)
    model.disconnectTapped()
    model.advance(600)
    #expect(model.status == "disconnected" && model.dials == 6 && model.starts == 1 && !model.routes)
    Self.expectSafe(model, removals: [.stop(.userInitiated)])

    let blocked = Self.exhausted()
    blocked.disconnectTapped()
    blocked.move(to: Net.home)
    blocked.advance(600)
    #expect(blocked.status == "disconnected" && blocked.dials == 6)
    blocked.dial = .ok
    blocked.connectTapped()
    blocked.advance(5)
    #expect(blocked.phase == .protected && blocked.starts == 2)
    Self.expectSafe(blocked, removals: [.stop(.userInitiated)])
  }

  @Test func outageWithoutAPathWaitsWithoutSpendingRetries() {
    let model = Self.protected()
    model.move(to: Net.offline)
    model.advance(3600)
    #expect(model.phase == .recovering && model.routes && model.dials == 1)
    model.move(to: Net.cellular)
    model.advance(2)
    #expect(model.phase == .protected && model.dials == 2)
    Self.expectSafe(model)
  }

  @Test func sleepAndWakeOnTheSameNetwork() {
    let live = Self.protected()
    live.sleep(600, forgotten: false)
    #expect(live.routes && live.phase == .protected)
    live.advance(30)
    #expect(live.phase == .protected && live.dials == 1 && live.reassertions == 0)
    Self.expectSafe(live)

    let stale = Self.protected()
    stale.sleep(7200, forgotten: true)
    #expect(stale.routes)
    stale.advance(2.9)
    #expect(stale.renewals == 0)
    stale.advance(30)
    #expect(stale.phase == .protected && stale.renewals == 1 && stale.reassertions == 0)
    Self.expectSafe(stale)
  }

  @Test func sleepAndWakeOnADifferentNetwork() {
    let model = Self.protected()
    model.sleep(7200, forgotten: true, wakeOn: Net.cafe)
    #expect(model.routes)
    model.advance(1)
    #expect(model.phase == .protected && model.renewals == 1)
    model.advance(30)
    #expect(model.renewals == 1 && model.reassertions == 0)
    Self.expectSafe(model)

    let dark = Self.protected()
    dark.sleep(7200, forgotten: true, wakeOn: Net.offline)
    dark.advance(30)
    #expect(dark.phase == .recovering && dark.routes)
    dark.move(to: Net.cellular)
    dark.advance(2)
    #expect(dark.phase == .protected)
    Self.expectSafe(dark)
  }

  @Test func accessRejectedMidSessionBlocksAndRetiresOnDemand() {
    let model = Self.protected()
    model.dial = .rejected
    model.expire()
    model.advance(30)
    #expect(model.phase == .blocked && model.terminal == .accessRejected && model.routes)
    #expect(model.status == "reasserting" && model.dials == 2)
    #expect(model.saved?.onDemand == true)
    model.appPoll()
    #expect(model.saved?.onDemand == false && model.routes)
    // A killed provider is no longer restarted into the same refusal.
    model.kill()
    model.advance(600)
    #expect(model.status == "disconnected" && model.starts == 1)
    Self.expectSafe(model, removals: [.killed])
  }

  @Test func terminalStartFailureCannotLoopOnDemand() {
    // The app is not running, so nothing can retire on demand yet.
    let model = Self.protected { $0.appRunning = false }
    model.dial = .rejected
    model.kill()
    model.advance(600)
    #expect(!model.routes && model.status != "connected")
    #expect(model.starts > 3 && model.starts <= 26)
    #expect(model.dials == model.starts)
    model.appRunning = true
    model.advance(60)
    let settled = model.starts
    #expect(model.saved?.onDemand == false && !model.wanted)
    model.advance(3600)
    #expect(model.starts == settled && model.status == "disconnected")
    Self.expectSafe(model, removals: [.killed])

    // Expired or missing credentials fail before any network exchange.
    let expired = Self.protected()
    expired.credentialsValid = false
    expired.kill()
    expired.advance(600)
    #expect(expired.starts == 2 && expired.dials == 1 && expired.saved?.onDemand == false)
    expired.connectTapped()
    #expect(expired.status == "disconnected")
    Self.expectSafe(expired, removals: [.killed])
  }

  @Test func userDisconnectWhileReasserting() {
    let model = Self.protected()
    model.move(to: Net.offline)
    model.advance(6)
    #expect(model.phase == .recovering)
    model.disconnectTapped()
    #expect(model.status == "disconnected" && !model.routes && model.saved?.onDemand == false)
    model.move(to: Net.home)
    model.advance(600)
    #expect(model.status == "disconnected" && model.starts == 1 && model.configuration == .idle)
    Self.expectSafe(model, removals: [.stop(.userInitiated)])
  }

  @Test func everyStopReasonRemovesRoutesAndIsDistinguishable() {
    for reason in StopCause.allCases {
      let model = Self.protected()
      model.stop(reason)
      #expect(!model.routes && model.status == "disconnected" && model.lastStop == reason)
      model.advance(30)
      switch reason {
      case .configurationRemoved:
        #expect(model.configuration == .removed && model.status == "disconnected")
      case .configurationDisabled, .providerDisabled, .superceded:
        #expect(model.configuration == .disabled && model.status == "disconnected")
      default:
        // The system restarts everything else while on demand stays enabled.
        #expect(model.configuration == .ready && model.phase == .protected && model.starts == 2)
      }
      Self.expectSafe(model, removals: [.stop(reason)])
    }
  }

  @Test func onDemandRestartsAfterKillAndReboot() {
    let model = Self.protected()
    model.kill()
    #expect(!model.routes && model.status == "disconnected")
    model.advance(5)
    #expect(model.phase == .protected && model.starts == 2)
    Self.expectSafe(model, removals: [.killed])

    // The keychain cannot be read between a reboot and the first unlock.
    let reboot = Self.protected { $0.appRunning = false }
    reboot.locked = true
    reboot.kill()
    reboot.advance(120)
    #expect(!reboot.routes && reboot.status != "connected" && reboot.dials == 1)
    #expect(reboot.saved?.onDemand == true)
    reboot.locked = false
    reboot.advance(40)
    #expect(reboot.phase == .protected)
    Self.expectSafe(reboot, removals: [.killed])

    // With automatic restart turned off the tunnel stays down.
    let manual = Self.protected { $0.reconnect = false }
    #expect(manual.saved?.onDemand == false && manual.configuration == .ready)
    manual.kill()
    manual.advance(600)
    #expect(manual.status == "disconnected" && manual.starts == 1)
    manual.setReconnect(true)
    manual.advance(5)
    #expect(manual.phase == .protected && manual.starts == 2)
    Self.expectSafe(manual, removals: [.killed])
  }

  @Test func leaseFailureAtStartRetriesWithoutRoutes() {
    let model = LifecycleModel()
    model.appRunning = false
    model.dial = .leaseFail
    model.connectTapped()
    model.advance(300)
    #expect(!model.routes && model.status != "connected" && model.saved?.onDemand == true)
    #expect(model.starts > 3 && model.starts <= 16)
    model.dial = .ok
    model.advance(40)
    #expect(model.phase == .protected)
    Self.expectSafe(model)
  }

  // Random event sequences with fixed seeds. The same invariants must hold
  // after every step, and a healthy network must end protected unless refused.
  @Test func randomSequencesKeepRoutesAndNeverOverclaim() {
    struct Random {
      var state: UInt64
      mutating func draw(_ bound: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(bound))
      }
    }
    let networks = [Net.home, Net.cafe, Net.cellular, Net.offline, Net.wifi("172.16.5.9")]
    let dials: [LifecycleModel.Dial] = [.ok, .ok, .ok, .fail, .leaseFail, .rejected]
    let pauses = [0.05, 0.2, 0.4, 1, 3, 6, 20, 90, 320, 700]
    var reached = Set<LinkPhase>()
    var failed = 0
    for seed in 1...3000 {
      var random = Random(state: UInt64(seed) &* 0x9E3779B97F4A7C15)
      let model = LifecycleModel()
      model.reconnect = random.draw(8) != 0
      model.spread = Double(random.draw(101)) / 100
      model.connectTapped()
      for _ in 0..<40 {
        switch random.draw(24) {
        case 0...6: model.move(to: networks[random.draw(networks.count)])
        case 7...8: model.dial = dials[random.draw(dials.count)]
        case 9: model.expire()
        case 10: model.sleep(Double(1 + random.draw(3600)), forgotten: random.draw(2) == 0,
                             wakeOn: random.draw(2) == 0 ? networks[random.draw(networks.count)] : nil)
        case 11: model.kill()
        case 12: model.stop(StopCause.allCases[random.draw(StopCause.allCases.count)])
        case 13: model.disconnectTapped()
        case 14: model.connectTapped()
        case 15: model.credentialsValid = random.draw(3) != 0
        case 16: model.locked = random.draw(2) == 0
        case 17: model.appRunning = random.draw(2) == 0
        case 18: model.appPoll()
        case 19: model.setReconnect(random.draw(2) == 0)
        default: break
        }
        model.advance(pauses[random.draw(pauses.count)])
        reached.insert(model.phase)
      }
      model.dial = .ok
      model.credentialsValid = true
      model.locked = false
      model.appRunning = true
      let refused = model.terminal != nil
      // Half the runs get no path change, so only the slow timer can heal.
      if seed % 2 == 0 {
        model.move(to: Net.offline)
        model.move(to: Net.home)
      } else if model.path != Net.home {
        model.move(to: Net.home)
      }
      model.advance(seed % 2 == 0 ? 200 : 800)
      let expectRunning = model.wanted && model.saved?.enabled == true && model.saved?.onDemand == true
      // A healthy network always brings protection back, except after a refusal.
      if expectRunning && model.phase != .protected && !(model.phase == .blocked && refused) { failed += 1 }
      if model.phase == .blocked && model.terminal == nil { failed += 1 }
      if model.phase == .protected && !(model.routes && model.status == "connected") { failed += 1 }
      if !model.violations.isEmpty || model.removals.contains(.failure) { failed += 1 }
      if failed > 0 {
        Issue.record("seed \(seed): \(model.violations.first ?? "ended \(model.phase) \(model.status)")")
        break
      }
    }
    #expect(failed == 0)
    #expect(reached == [.stopped, .starting, .protected, .recovering, .blocked])
  }
}

#if os(iOS)
struct SessionOriginTests {
  @Test func sessionIsolationAndPrivacy() {
    let id = UUID()
    func message(_ text: String) -> Data { Data([6]) + Data((id.uuidString + " " + text).utf8) }
    for ip in ["192.0.2.5", "2001:db8::1"] {
      var value = SessionOrigin()
      #expect(value.respond(message(ip), session: UUID(), appStart: true) == nil)
      #expect(value.respond(message(ip), session: id, appStart: false) == Data())
      #expect(value.respond(message("example.org"), session: id, appStart: true) == Data())
      #expect(value.respond(message(ip), session: id, appStart: true) == Data(ip.utf8))
      #expect(value.respond(message("192.0.2.7"), session: id, appStart: true) == Data(ip.utf8))
      #expect(value.respond(message(""), session: id, appStart: true) == Data(ip.utf8))
      #expect(value.respond(message("!"), session: id, appStart: true) == Data())
      #expect(value.respond(message(ip), session: id, appStart: true) == Data())
    }
  }
}
#endif
