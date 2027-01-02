import Network
import NetworkExtension
import OSLog
import UserNotifications

// One packet socket per association. Closing an old socket discards its queued
// packets. Swift owns the app ends and the worker owns the opposite ends.
private final class Channel {
  let fd: Int32
  let worker: Int32
  let source: DispatchSourceRead

  init(_ type: Int32, queue: DispatchQueue) throws {
    var pair = [Int32](repeating: -1, count: 2)
    guard socketpair(AF_UNIX, type, 0, &pair) == 0 else { throw WireError.transport }
    for socket in pair {
      // Darwin can default to only 4 KiB, smaller than one packetFlow burst.
      // Leave larger queues untouched. This hint must never block admission.
      if type == SOCK_DGRAM {
        var size: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        if getsockopt(socket, SOL_SOCKET, SO_RCVBUF, &size, &length) == 0, size < 65536 {
          size = 65536
          _ = setsockopt(socket, SOL_SOCKET, SO_RCVBUF, &size, length)
        }
      }
      var yes: Int32 = 1
      guard setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes))) == 0,
            fcntl(socket, F_SETFL, O_NONBLOCK) == 0 else {
        pair.forEach { close($0) }
        throw WireError.transport
      }
    }
    fd = pair[0]
    worker = pair[1]
    source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
    source.setCancelHandler { [fd] in close(fd) }
    source.activate()
  }

  func cancel() {
    shutdown(fd, SHUT_RDWR)
    source.cancel()
  }
}

// The detached worker holds this object through native shutdown, even if
// the provider has already discarded its session on the control queue.
private final class Health: @unchecked Sendable {
  let pointer = FWHealthCreate()
  var loss: Int { Int(FWLossPermille(pointer)) }
  var jitter: Int { Int(FWJitterMs(pointer)) }
  var fast: Bool { FWHealthFast(pointer) }
  var progress: StandbyPolicy.Progress {
    .init(control: FWHealthControl(pointer), received: FWHealthReceived(pointer))
  }
  var age: Int64 { FWHealthAge(pointer) }
  func arm(_ enabled: Bool) { FWHealthArm(pointer, enabled) }
  deinit { FWHealthDestroy(pointer) }
}

// SecKey is immutable. Keep the key and health meter alive together until
// the blocking native call returns, including cancellation during admission.
private final class WorkerContext: @unchecked Sendable {
  let key: SecKey
  let health: Health
  init(_ key: SecKey, _ health: Health) {
    self.key = key
    self.health = health
  }
}

private final class Session {
  let health = Health()
  var reserve = false
  // Only this candidate may publish its ticket after the exit proof.
  var regional: (old: String, next: ProductProfile)?
  var admission: Task<Void, Never>?
  let association = UUID().uuidString
  // The network this association was opened on.
  var pathKey: String?
  let control: Channel
  let packets: Channel
  var policy: TunnelPolicy
  var ready = false

  init(slot: Int, queue: DispatchQueue) throws {
    policy = TunnelPolicy(slot: slot)
    control = try Channel(SOCK_STREAM, queue: queue)
    do { packets = try Channel(SOCK_DGRAM, queue: queue) }
    catch {
      control.cancel()
      close(control.worker)
      throw error
    }
  }
  func cancel() { admission?.cancel(); control.cancel(); packets.cancel() }
}

// All mutable state is confined to queue. Network and worker callbacks dispatch
// back to it before touching session ownership, retry policy or packetFlow.
final class PacketTunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {
  private let queue = DispatchQueue(label: "io.fortisnet.vpn.flow")
  private var session: Session?
  private var startReply: ((Error?) -> Void)?
  private var refresh: Task<Void, Never>?
  private var renewalConnectivity = RenewalConnectivity()
  private var productTask: Task<Void,Never>?
  private var profileID: String?
  private var initialTicket: String?
  private var monitor: NWPathMonitor?
  private var pathType: NWInterface.InterfaceType?
  private var paths = PathReducer()
  // No retry is pending. Routes stay installed and forwarding stays paused.
  private var blocked = false
  private var terminal: TunnelStartFailure?
  private var blockage: Blockage { blocked ? (terminal == nil ? .waiting : .terminal) : .none }
  private var heal = HealSchedule()
  private var healTimer: DispatchSourceTimer?
  private var manual = false
  private var held: ((Error?) -> Void)?
  private var holdRevision = 0
  private static let stopKey = "lastStop"
  private static let failuresKey = "startFailures"
  private static let failureTimeKey = "startFailureAt"
  private let lifecycleLog = Logger(subsystem: "io.fortisnet.vpn", category: "lifecycle")
  // Inner IP bytes accepted in each direction. Access only on queue.
  private var uploaded: UInt64 = 0
  private var downloaded: UInt64 = 0
  // UI continuity belongs to this tunnel, not to a gateway association.
  // Keep the pre-VPN address only in the provider's volatile memory.
  private var displayID = UUID()
  private var originalAddress = SessionOrigin()
  private var adapterDrops = 0
  private var transport = TransportGate()
  private var retry = RetryBudget()
  private var generation = 0
  private var reads = ReadGate()
  private let scratch = PacketScratch()
  private var routesInstalled = false
  private var peer: String?
  private var failed = Set<String>()

  private var candidate: Session?
  private var handoff: ExitHandoff?
  private var switchReply: ((Data?) -> Void)?
  private let handoffLog = Logger(subsystem: "io.fortisnet.vpn", category: "handoff")

  override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
    queue.async {
      // Answered while blocked too. The app reads why protection is paused.
      if messageData == Data([5]), self.profileID?.hasPrefix("direct-") == true {
        // Serialize with any in-flight renewal. A duplicate event cannot
        // race installation or create a second live worker.
        let connectivity = self.renewalConnectivity
        let previous = self.productTask
        previous?.cancel()
        self.productTask = Task {
          await previous?.value
          if !Task.isCancelled { await Identity.renewProducts(connectivity) }
        }
        completionHandler?(nil)
        return
      }
      if messageData == Data([4]) {
        let stop = StopCause(system: UserDefaults.standard.object(forKey: Self.stopKey) as? Int ?? 0)
        let text = "\(self.phase.rawValue) \(self.terminal?.rawValue ?? 0) \(stop)"
        completionHandler?(Data(text.utf8))
        return
      }
      guard self.session?.ready == true, let peer = self.peer else { completionHandler?(nil); return }
      #if os(iOS)
      if messageData.first == 6 {
        let reply = self.originalAddress.respond(messageData, session: self.displayID, appStart: self.manual)
        completionHandler?(reply)
        return
      }
      #endif
      if messageData == Data([3]) {
        completionHandler?(try? JSONEncoder().encode(ExchangeLog.shared.drain()))
        return
      }
      if messageData == Data([1]) {
        let time = DispatchTime.now().uptimeNanoseconds
        guard let health = self.session?.health else { completionHandler?(nil); return }
        let fields = " \(time) \(self.downloaded) \(self.uploaded)" + ProcessReading.fields()
          + " q:\(health.loss):\(health.jitter)"
        #if os(iOS)
        guard let id = self.session?.association else { completionHandler?(nil); return }
        completionHandler?(Data((peer + " " + id + fields + " session:" + self.displayID.uuidString).utf8))
        #else
        completionHandler?(Data((peer + fields).utf8))
        #endif
        return
      }
      if messageData.first == 7 {
        guard messageData.count <= 65536, let reply = completionHandler,
              self.profileID?.hasPrefix("direct-") == true, self.routesInstalled,
              self.refresh == nil, self.switchReply == nil else { completionHandler?(nil); return }
        do {
          let args = try JSONDecoder().decode([String:String].self, from: messageData.dropFirst())
          guard args["origin"] == peer, let target = args["gateway"], target != peer,
                let text = args["product"], let old = try Identity.product(),
                old.servers[peer] != nil else { throw WireError.profile }
          var next = try JSONDecoder().decode(ProductProfile.self, from: Data(text.utf8))
          next.installedAt = FreeEnd.now
          let key = try Identity.key()
          let signed = try next.profile(Identity.point(key), now: Int64(Date().timeIntervalSince1970))
          guard next.slot == old.slot, next.freeUntil == old.freeUntil,
                try next.route(for: target) == target else { throw WireError.profile }
          let destination = try signed.forPeer(target)
          if self.candidate != nil {
            guard self.candidate?.reserve == true, self.handoff?.phase != .confirming else { throw WireError.busy }
            self.abortSwitch()
          }
          self.switchReply = reply
          self.handoff = ExitHandoff(target: target, slot: next.slot)
          try self.launch(destination, key, switching: true, primary: peer, regionalTicket: next.jwt)
          self.candidate?.regional = (old.id, next)
        } catch {
          if self.switchReply != nil { self.abortSwitch() } else { reply(nil) }
        }
        return
      }
      guard messageData.first == 2, (8...16).contains(messageData.count),
            let target = String(data: messageData.dropFirst(), encoding: .ascii),
            self.switchReply == nil, target != peer, self.refresh == nil, self.routesInstalled,
            let id = self.profileID, let reply = completionHandler else { completionHandler?(nil); return }
      do {
        guard try Identity.renewal(id) == nil else { throw WireError.busy }
        let (signed, key, currentID) = try Identity.current()
        guard currentID == id, signed.location != nil else { throw WireError.profile }
        _ = try signed.forPeer(peer)
        let profile = try signed.forPeer(target)
        if let spare = self.candidate {
          guard spare.reserve, self.handoff?.target == target,
                self.handoff?.phase != .confirming else { throw WireError.busy }
          self.switchReply = reply
          if self.handoff?.phase == .parked { try self.promote(spare) }
          return
        }
        self.switchReply = reply
        self.handoff = ExitHandoff(target: target, slot: profile.slot)
        // Reserve both exits until the candidate proves it can carry traffic.
        try self.launch(profile, key, switching: true, primary: peer)
      } catch {
        if self.switchReply != nil { self.abortSwitch() }
        else { reply(nil) }
      }
    }
  }

  private var standbySchedule = StandbySchedule()
  private var standbyPolicy = StandbyPolicy()
  private var challenges = [(sent: Int64, probe: ExitProbe)]()
  private var armRevision = 0
  private var nowMS: Int64 { Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000) }

  private func scheduleStandby(after delay: Double) {
    guard let owner = session, owner.ready, let primary = peer, let id = profileID else { return }
    armRevision += 1
    let revision = armRevision
    queue.asyncAfter(deadline: .now() + delay) { [weak self, weak owner] in
      guard let self, let owner, self.session === owner, self.armRevision == revision,
            self.candidate == nil, self.refresh == nil, self.profileID == id,
            let (pool, key, currentID) = try? Identity.current(), currentID == id,
            let location = pool.location, let backups = pool.backups, backups.count == 1,
            (try? Identity.hasAccount(key)) == true else { return }
      let allowed = Set(backups.keys).union([pool.gateway])
      guard allowed.contains(primary) else { return }
      let path = self.paths.revision
      let association = owner.association
      Task { [weak self] in
        let listing = id.hasPrefix("direct-") ? nil : try? await GatewayDirectory.read(near: primary)
        guard let self else { return }
        self.queue.async {
          guard self.session?.association == association, self.armRevision == revision,
                self.candidate == nil, self.profileID == id, self.refresh == nil else { return }
          guard self.paths.revision == path, self.monitor?.currentPath.status == .satisfied,
                let target = id.hasPrefix("direct-") ? allowed.first(where: { $0 != primary }) : listing?.best(location: location, allowed: allowed, failed: [primary],
                                           now: Int64(Date().timeIntervalSince1970)) else {
            self.scheduleStandby(after: self.standbySchedule.retry(jitter: owner.health.jitter, loss: owner.health.loss))
            return
          }
          do {
            guard try Identity.renewal(id) == nil else { return }
            let (latest, signer, latestID) = try Identity.current()
            guard latestID == id, latest.location == location, latest.backups?.count == 1 else { return }
            _ = try latest.forPeer(primary)
            let profile = try latest.forPeer(target)
            self.handoff = ExitHandoff(target: target, slot: profile.slot)
            self.session?.health.arm(true)
            try self.launch(profile, signer, switching: true, primary: primary)
          } catch { self.abortSwitch(rebuild: true) }
        }
      }
    }
  }

  private func watchStandby(_ spare: Session, after delay: Int = 250) {
    queue.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self, weak spare] in
      guard let self, let spare, self.candidate === spare, self.handoff?.phase == .parked,
            let owner = self.session else { return }
      let fast = owner.health.fast
      let progress = owner.health.progress
      let age = owner.health.age
      let now = self.nowMS
      self.challenges.removeAll { now - $0.sent > 1500 }
      let action = self.standbyPolicy.sample(now: now, active: age, spare: spare.health.age,
                                            online: self.monitor?.currentPath.status == .satisfied, fast: fast,
                                            loss: owner.health.loss, jitter: owner.health.jitter,
                                            steady: FWHealthSteady(owner.health.pointer), progress: progress)
      do {
        switch action {
        case .challenge:
          let probe = ExitProbe(slot: owner.policy.slot)
          if self.challenges.count >= 10 { self.challenges.removeFirst() }
          self.challenges.append((self.nowMS, probe))
          let packet = probe.packet
          guard write(owner.packets.fd, packet, packet.count) == packet.count else { throw WireError.transport }
          self.watchStandby(spare, after: self.standbyPolicy.interval)
        case .promote:
          try self.promote(spare)
        case .wait:
          self.watchStandby(spare, after: self.standbyPolicy.nextSample(now: now, active: age, fast: fast))
        }
      } catch { self.abortSwitch() }
    }
  }

  private func promote(_ spare: Session) throws {
    guard (0...1200).contains(spare.health.age), let bytes = try handoff?.promote() else { throw WireError.transport }
    try sendProof(spare, bytes, phase: .confirming)
  }

  private func sendProof(_ current: Session, _ bytes: [UInt8], phase: ExitHandoff.Phase) throws {
    guard candidate === current, handoff?.pending(bytes, phase: phase) == true else { throw WireError.transport }
    func send(_ fd: Int32) -> Bool {
      let n = write(fd, bytes, bytes.count)
      return n == bytes.count || (n < 0 && (errno == EAGAIN || errno == EINTR || errno == ENOBUFS))
    }
    guard send(current.packets.fd) else { throw WireError.transport }
    handoffLog.info("Exit proof started, confirmation: \(phase == .confirming)")
    for delay in ExitHandoff.retryDelaysMS {
      queue.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self, weak current] in
        guard let self, let current, self.candidate === current,
              self.handoff?.pending(bytes, phase: phase) == true else { return }
        if !send(current.packets.fd) { self.abortSwitch() }
      }
    }
    queue.asyncAfter(deadline: .now() + 4) { [weak self, weak current] in
      guard let self, let current, self.candidate === current,
            self.handoff?.pending(bytes, phase: phase) == true else { return }
      self.handoffLog.error("Exit proof timed out, confirmation: \(phase == .confirming)")
      self.abortSwitch()
    }
  }

  private func disarm() {
    session?.health.arm(false)
    standbyPolicy = StandbyPolicy()
    challenges.removeAll()
    armRevision += 1
  }

  private func abortSwitch(rebuild: Bool = false) {
    let retrySpare = rebuild || candidate != nil || handoff != nil
    disarm()
    candidate?.cancel()
    candidate = nil
    handoff = nil
    let reply = switchReply
    switchReply = nil
    reply?(nil)
    if retrySpare { scheduleStandby(after: standbySchedule.retry(jitter: session?.health.jitter ?? 0, loss: session?.health.loss ?? 0)) }
  }

  private func checkCandidate(_ current: Session) throws {
    guard let bytes = try handoff?.admitted() else { throw WireError.transport }
    try sendProof(current, bytes, phase: .checking)
  }

  private func candidatePackets(_ current: Session, _ profile: Profile) {
    guard let phase = handoff?.phase else { return }
    do {
      // During the final round trip the original owner can recover. A
      // manual choice still takes precedence over automatic failover.
      if phase == .confirming, current.reserve, switchReply == nil, let owner = session,
         !standbyPolicy.stillNeeded(now: nowMS, active: owner.health.age,
                                   online: monitor?.currentPath.status == .satisfied,
                                   progress: owner.health.progress) {
        handoff?.withdrawPromotion()
        watchStandby(current)
      }
      try PacketBridge.receive(from: current.packets.fd, dual: profile.dual, ready: current.ready, scratch: scratch,
                               consume: { packet in
        // Drain only proofs here. The owner keeps both directions of
        // packetFlow until the serial queue commits the verified switch.
        if self.handoff?.accept(packet, park: current.reserve) == true {
          self.handoffLog.info("Candidate exit proof verified")
        }
        return true
      }) { _, _ in false }
      if phase == .checking && handoff?.phase == .parked {
        if switchReply != nil { try promote(current) }
        else {
          standbySchedule.parked()
          watchStandby(current)
        }
      } else if handoff?.phase == .complete {
        if let staged = current.regional {
          var next = staged.next
          if let end = freeEnd {
            try next.clampHandover(to: end.due, now: FreeEnd.now)
          }
          try Identity.installProduct(next, replacing: staged.old)
          current.regional = nil
          failed.removeAll()
        }
        disarm()
        current.reserve = false
        let old = session
        session = current
        peer = profile.gateway
        candidate = nil
        handoff = nil
        retry.authenticated()
        old?.cancel()
        adopt(current)
        let reply = switchReply
        switchReply = nil
        reply?(Data(profile.gateway.utf8))
        standbySchedule.promoted()
        scheduleStandby(after: reply == nil ? 0.65 : 0.25)
      } else if phase == .checking, handoff?.phase == .confirming, let bytes = handoff?.probe?.packet {
        try sendProof(current, bytes, phase: .confirming)
      }
    } catch { abortSwitch() }
  }

  private var freeEnd: FreeEnd?
  private var freeTimer: DispatchWorkItem?

  // A wake can occur before the deadline. Re-arm for the actual remainder
  // because the dispatch queue's delay may have paused during sleep.
  private func armFreeTimer(_ delay: Double) {
    freeTimer?.cancel()
    let epoch = generation
    let expected = freeEnd
    let ticket = DispatchWorkItem { [weak self] in
      guard let self, self.generation == epoch, self.freeEnd == expected else { return }
      _ = self.checkFreeEnd()
    }
    freeTimer = ticket
    queue.asyncAfter(deadline: .now() + max(0, delay), execute: ticket)
  }

  private func checkFreeEnd() -> Bool {
    let now = FreeEnd.now
    let action = FreeEnd.decide(expected: freeEnd, at: now) {
      // A missing product is ambiguous. Only a readable paid product
      // can cancel the stop without scheduling another window.
      guard let product = try Identity.product() else { throw WireError.profile }
      return product.freeEnd
    }
    switch action {
    case .ignore: return false
    case .wait(let delay): armFreeTimer(delay); return false
    case .retry: armFreeTimer(5); return false
    case .replace(let next):
      freeEnd = next
      armFreeTimer(next.due - now)
      return false
    case .paid:
      SessionAlerts.cancel(SessionAlert.allCases, delivered: true)
      freeTimer?.cancel()
      freeEnd = nil
      return false
    case .disconnect:
      freeEnd = nil
    }
    // The containing app scheduled expiry with the OS at Connect.
    // Do not race that request with a second notification here.
    terminate(WireError.stopped, planned: true)
    return true
  }

  override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
    queue.async {
      guard self.profileID == nil, let config = self.protocolConfiguration as? NETunnelProviderProtocol,
            config.includeAllNetworks, !config.excludeLocalNetworks,
            let id = config.providerConfiguration?["profile"] as? String else {
        completionHandler(WireError.profile)
        return
      }
      self.profileID = id
      // Only the app adds this. On demand and Settings start without options.
      self.manual = options?["origin"] as? String == "app"
      self.paths = PathReducer()
      self.cancelHeal()
      self.blocked = false
      self.terminal = nil
      self.initialTicket = Identity.startTicket(options, id, config.serverAddress)
      let connectivity = RenewalConnectivity()
      self.renewalConnectivity = connectivity
      if id.hasPrefix("direct-") {
        self.productTask = Task { await Identity.renewProducts(connectivity) }
        if let end = try? Identity.product()?.freeEnd {
          self.freeEnd = end
          self.armFreeTimer(end.due - FreeEnd.now)
        }
      }
      self.uploaded = 0
      self.displayID = UUID()
      self.originalAddress = SessionOrigin()
      self.downloaded = 0
      self.peer = config.serverAddress
      self.failed.removeAll()
      self.startReply = completionHandler
      self.retry = RetryBudget()
      self.transport = TransportGate()
      self.standbySchedule = StandbySchedule()
      let epoch = self.generation
      let monitor = NWPathMonitor()
      self.monitor = monitor
      monitor.pathUpdateHandler = { [weak provider = self] path in
        guard let provider, provider.generation == epoch else { return }
        let (snapshot, kind) = Self.snapshot(path)
        if snapshot.key != nil { provider.pathType = kind }
        if let check = provider.paths.observe(snapshot) { provider.schedule(check) }
        if provider.paths.arrived { provider.resume() }
        // A path requiring a connection can become usable by dialing.
        connectivity.update(online: path.status != .unsatisfied)
        if provider.transport.update(available: path.status != .unsatisfied) {
          provider.connect()
        }
      }
      monitor.start(queue: self.queue)
      self.connect()
    }
  }

  private static func snapshot(_ path: Network.NWPath) -> (PathSnapshot, NWInterface.InterfaceType?) {
    let status: PathSnapshot.Status = path.status == .satisfied ? .satisfied
      : (path.status == .unsatisfied ? .unsatisfied : .requiresConnection)
    let links: [(NWInterface.InterfaceType, PathSnapshot.Link)] =
      [(.wifi, .wifi), (.cellular, .cellular), (.wiredEthernet, .wired)]
    guard let (kind, link) = links.first(where: { path.usesInterfaceType($0.0) }) else {
      return (PathSnapshot(status: status, link: nil), nil)
    }
    // The tunnel interface has another type and never enters the identity.
    let name = path.availableInterfaces.first { $0.type == kind }?.name
    return (PathSnapshot(status: status, link: link, identity: TunnelPolicy.interfaceIdentity(name)), kind)
  }

  // One check per network change, restored path or wake. A newer event
  // replaces the ticket, so flapping inside the delay renews at most once.
  private func schedule(_ check: PathReducer.Check) {
    if check.abandonStandby && candidate?.reserve == true { abortSwitch() }
    guard let active = session, active.ready else { return }
    let epoch = generation
    queue.asyncAfter(deadline: .now() + check.delay) { [weak self, weak active] in
      guard let self, let active, self.generation == epoch, self.session === active,
            self.paths.current(check.ticket) else { return }
      // A manual switch, renewal or confirmation in flight finishes or times out first.
      let busy = self.refresh != nil || self.switchReply != nil
        || (self.candidate != nil && (self.candidate?.reserve == false || self.handoff?.phase == .confirming))
      guard !busy else {
        self.schedule(PathReducer.Check(ticket: check.ticket, delay: 1, abandonStandby: false))
        return
      }
      let stale = PathReducer.stale(age: active.health.age, fast: active.health.fast)
      if self.paths.confirm(check.ticket, stale: stale) {
        self.lifecycleLog.info("Renewing after network change, stale: \(stale)")
        self.renewSession()
      }
    }
  }

  // After the retries ran out on a network failure. A usable path or a wake
  // earns one more bounded round. A refusal stays blocked.
  private func resume() {
    guard blockage.resumes(pathUsable: paths.online) else { return }
    blocked = false
    reasserting = phase.reasserting
    healTimer?.cancel()
    healTimer = nil
    let ticket = heal.round(after: retry.resume())
    lifecycleLog.info("Retrying a blocked tunnel in \(ticket.delay) s")
    let epoch = generation
    queue.asyncAfter(deadline: .now() + ticket.delay) { [weak self] in
      guard let self, self.generation == epoch, self.heal.due(ticket.id),
            self.session == nil, self.refresh == nil, self.routesInstalled, !self.blocked else { return }
      // The path left again during the wait. The next arrival starts over.
      guard self.paths.online else {
        self.blocked = true
        self.armHeal()
        return
      }
      self.connect()
    }
  }

  // The gateway may come back while the network never changes. The timer
  // tolerates a wide leeway and does not run during sleep, so it cannot keep
  // the device awake. A wake starts its own check.
  private func armHeal() {
    guard let ticket = heal.arm(blockage) else {
      if blockage != .waiting {
        healTimer?.cancel()
        healTimer = nil
      }
      return
    }
    healTimer?.cancel()
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + ticket.delay, leeway: .seconds(30))
    let epoch = generation
    timer.setEventHandler { [weak self] in
      guard let self, self.generation == epoch, self.heal.due(ticket.id) else { return }
      self.healTimer?.cancel()
      self.healTimer = nil
      if self.blockage.resumes(pathUsable: self.paths.online) { self.resume() } else { self.armHeal() }
    }
    healTimer = timer
    timer.resume()
  }

  private func cancelHeal() {
    heal.cancel()
    healTimer?.cancel()
    healTimer = nil
  }

  private var phase: LinkPhase {
    LinkPhase.of(starting: profileID != nil, routes: routesInstalled,
                 forwarding: session?.ready == true, retrying: !blocked)
  }

  private func adopt(_ current: Session) {
    blocked = false
    terminal = nil
    cancelHeal()
    reasserting = phase.reasserting
    if let check = paths.establish(current.pathKey) { schedule(check) }
  }

  private func connect() {
    // Keep the installed routes and packet pump suspended during recovery.
    guard routesInstalled, !failed.isEmpty, let (profile, _, id) = try? Identity.current(),
          id == profileID, let location = profile.location, let backups = profile.backups else {
      prepareSession()
      return
    }
    let allowed = Set(backups.keys).union([profile.gateway])
    if id.hasPrefix("direct-") {
      if let last = peer {
        peer = ProductRecovery.next([profile.gateway] + backups.keys.sorted(),
          last: last, failed: failed, installed: true) ?? last
      }
      prepareSession()
      return
    }
    let epoch = generation
    refresh = Task { [weak self] in
      let listing = try? await GatewayDirectory.read(near: profile.gateway)
      guard let self else { return }
      self.queue.async {
        guard self.generation == epoch, self.profileID == id else { return }
        self.refresh = nil
        guard let eligible = listing?.recovery(location: location, allowed: allowed, failed: self.failed,
                                              now: Int64(Date().timeIntervalSince1970)) else {
          self.lost()
          return
        }
        self.peer = eligible
        self.prepareSession()
      }
    }
  }

  private func prepareSession() {
    do {
      guard let id = profileID, let (old, invite, key) = try Identity.renewal(id) else {
        openSession()
        return
      }
      initialTicket = nil
      let epoch = generation
      refresh = Task { [weak self] in
        let updated = try? await DeviceExchange.fetch(invite, key)
        guard let self else { return }
        self.queue.async {
          guard self.generation == epoch, self.profileID == id else { return }
          self.refresh = nil
          do {
            if let updated { try Identity.replace(old, with: updated) }
            // An unavailable issuer need not interrupt an unexpired, still-pinned session.
            self.openSession()
          } catch { self.reject(DropCause.of(error)) }
        }
      }
    } catch { reject(DropCause.of(error)) }
  }

  // A same-peer refresh gets its own control and packet socket. The serial
  // queue keeps packetFlow on A until B has a verified slot and both grants.
  private func renewSession() {
    abortSwitch()
    do {
      guard let id = profileID, let peer, try Identity.renewal(id) == nil else {
        lost(renewing: true)
        return
      }
      let (signed, key, currentID) = try Identity.current()
      guard currentID == id else { throw WireError.profile }
      try launch(signed.forPeer(peer), key, switching: true)
    } catch { lost(renewing: true) }
  }

  private func openSession() {
    do {
      let (signed, key, id) = try Identity.current()
      guard id == profileID, let peer, let configured = protocolConfiguration.serverAddress else { throw WireError.profile }
      var target = peer
      if id.hasPrefix("direct-"), let product = try Identity.product() {
        // Preferences can still name the previous region after promotion.
        // Select exclusively from this device's committed, verified group.
        target = try product.resumeRoute(peer, recovering: !failed.isEmpty)
      } else {
        _ = try signed.forPeer(configured)
      }
      let profile = try signed.forPeer(target)
      self.peer = target
      let ticket = initialTicket
      initialTicket = nil
      try launch(profile, key, switching: false, startup: ticket)
    } catch { reject(DropCause.of(error)) }
  }

  private func launch(_ profile: Profile, _ key: SecKey, switching: Bool, primary: String? = nil, startup: String? = nil, regionalTicket: String? = nil) throws {
    let direct = profileID?.hasPrefix("direct-") == true
    let dir = try profile.credentials()
    let current: Session
    do { current = try Session(slot: profile.slot, queue: queue) }
    catch { try? FileManager.default.removeItem(at: dir); throw error }
    current.reserve = primary != nil
    current.pathKey = paths.usable
    if switching { candidate = current } else { session = current }
    current.control.source.setEventHandler { [weak self, weak current] in
      guard let self, let current, self.session === current || self.candidate === current else { return }
      self.handle(current, profile)
    }
    current.packets.source.setEventHandler { [weak self, weak current] in
      guard let self, let current else { return }
      if self.candidate === current { self.candidatePackets(current, profile) }
      else if self.session === current { self.deliver(current, profile.dual) }
    }
    let packets = current.packets.worker, control = current.control.worker
    let context = WorkerContext(key, current.health)
    current.admission = Task.detached(priority: .userInitiated) {
      @Sendable func cleanup() {
        close(control)
        close(packets)
        try? FileManager.default.removeItem(at: dir)
      }
      let ticket: String
      do {
        try Task.checkCancellation()
        if direct, let regionalTicket { ticket = regionalTicket }
        else if direct { ticket = try Identity.productTicket(context.key, profile) }
        else if let startup { ticket = startup }
        else { ticket = try await Identity.lease(context.key, profile.gateway, primary: primary) }
        try Task.checkCancellation()
      }
      catch {
        // Distinguish an authorization request failure from worker EOF.
        var leaseFailure: UInt8 = 76
        _ = write(control, &leaseFailure, 1)
        cleanup()
        return
      }
      // The blocking packet pump must not occupy Swift's cooperative executor.
      DispatchQueue.global(qos: .userInitiated).async {
        defer { cleanup() }
        withExtendedLifetime(context) {
          FWTransferAuthorized(packets, control, dir.path, profile.gateway, profile.port, profile.dual,
                               context.key, context.health.pointer, ticket)
        }
      }
    }
    queue.asyncAfter(deadline: .now() + 20) { [weak self, weak current] in
      guard let self, let current else { return }
      if self.candidate === current && !current.ready { self.abortSwitch() }
      else if self.session === current && !current.ready { self.lost(reason: .setupTimeout) }
    }
  }

  private func handle(_ current: Session, _ profile: Profile) {
    let switching = candidate === current
    func failed() {
      if switching { abortSwitch() } else { lost() }
    }
    var byte: UInt8 = 0
    let n = read(current.control.fd, &byte, 1)
    if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
    guard n == 1 else { failed(); return }
    if byte == 76 && !switching && !current.ready {
      lost(reason: .leaseFailed)
      return
    }
    do {
      switch try current.policy.receive(byte) {
      case .wait: break
      case .grant:
        var grant: UInt8 = 71
        guard write(current.control.fd, &grant, 1) == 1 else { failed(); return }
      case .activate:
        if switching {
          current.ready = true
          if handoff == nil {
            guard let previous = session, previous.ready, peer == profile.gateway else {
              throw WireError.transport
            }
            session = current
            candidate = nil
            retry.authenticated()
            previous.cancel()
            adopt(current)
            scheduleStandby(after: StandbySchedule.initial)
            return
          }
          try checkCandidate(current)
          return
        }
        if routesInstalled { activate(current, profile); return }
        let path = monitor?.currentPath
        let link = path?.availableInterfaces.first { interface in
          interface.type == pathType && path?.usesInterfaceType(interface.type) == true
        }
        let mtu = TunnelPolicy.interfaceMTU(link?.name)
        setTunnelNetworkSettings(TunnelPolicy.settings(profile, linkMTU: mtu)) { error in
          self.queue.async {
            guard self.session === current else { return }
            if error != nil { self.terminate(TunnelStartFailure.networkSettingsFailed); return }
            self.routesInstalled = true
            self.activate(current, profile)
          }
        }
      case .renew:
        if switching { abortSwitch() } else { renewSession() }
      }
    } catch {
      // The gateway broke the signed slot or message order.
      if switching { abortSwitch() } else { reject(.rejected) }
    }
  }

  private func activate(_ current: Session, _ profile: Profile) {
    current.ready = true
    retry.authenticated()
    failed.removeAll()
    UserDefaults.standard.removeObject(forKey: Self.failuresKey)
    adopt(current)
    scheduleStandby(after: StandbySchedule.initial)
    reads.activate(dual: profile.dual)
    readFlow()
    let reply = startReply
    startReply = nil
    reply?(nil)
  }

  private func readFlow() {
    guard let token = reads.begin() else { return }
    packetFlow.readPackets { [weak self] packets, families in
      guard let self else { return }
      self.queue.async {
        if let dual = self.reads.accept(token), let current = self.session, current.ready {
          do { self.adapterDrops &+= try PacketBridge.send(packets, families: families, dual: dual, to: current.packets.fd, uploaded: &self.uploaded) }
          catch {
            self.lost()
            return
          }
        }
        self.readFlow()
      }
    }
  }

  private func submit(_ packets: [Data], _ families: [NSNumber]) -> Bool {
    guard packetFlow.writePackets(packets, withProtocols: families) else { return false }
    for packet in packets { downloaded &+= UInt64(packet.count) }
    return true
  }

  private func deliver(_ current: Session, _ dual: Bool) {
    do {
      try PacketBridge.receive(from: current.packets.fd, dual: dual, ready: current.ready && session === current, scratch: scratch,
          consume: { packet in
            guard !self.challenges.isEmpty, let peer = self.peer,
                  packet.count >= 40, packet[9] == 17, packet[20] == 0, packet[21] == 53 else { return false }
            let bytes = Array(packet)
            guard let index = self.challenges.firstIndex(where: { $0.probe.matches(bytes, expected: peer) })
            else { return false }
            let sent = self.challenges.remove(at: index).sent
            let now = self.nowMS
            if now - sent <= 1000 { self.standbyPolicy.proved(at: now) }
            return true
          }) {
        submit($0, $1)
      }
    } catch { lost() }
  }

  private func suspend() {
    abortSwitch()
    reads.suspend()
    session?.cancel()
    session = nil
    paths.drop()
  }

  // Returns false once the tunnel has been torn down.
  private func apply(_ outcome: DropOutcome, _ failure: TunnelStartFailure) -> Bool {
    if checkFreeEnd() { return false }
    switch outcome.routes {
    case .terminate:
      terminate(failure)
      return false
    case .blocked:
      blocked = true
      if outcome.disableOnDemand { terminal = failure }
      lifecycleLog.error("Forwarding blocked with routes kept, failure \(failure.rawValue)")
      armHeal()
    case .reassert:
      blocked = false
    }
    reasserting = phase.reasserting
    return true
  }

  private func lost(renewing: Bool = false, reason: TunnelStartFailure = .handshakeFailed) {
    transport.cancel()
    if !renewing, let peer { failed.insert(peer) }
    suspend()
    // No routes exist during the first handshake. A silent first exit
    // can fail before RetryBudget has ever been armed. Try its peer once.
    if !routesInstalled, !renewing, reason == .handshakeFailed || reason == .setupTimeout,
       profileID?.hasPrefix("direct-") == true, let last = peer,
       let product = try? Identity.product(), let order = try? product.orderedPeers(),
       let alternate = ProductRecovery.next(order, last: last, failed: failed, installed: false) {
      peer = alternate
      prepareSession()
      return
    }
    // After a previously authenticated session, keep the default routes
    // while retrying and after the last retry, until an explicit disconnect.
    let delay = retry.next(renewing: renewing)
    let outcome = DropOutcome.decide(routesInstalled: routesInstalled,
                                     cause: delay == nil ? .retriesExhausted : .transportLost)
    guard apply(outcome, reason), outcome.routes == .reassert, let delay else { return }
    let epoch = generation
    let ticket = transport.schedule()
    queue.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self, self.generation == epoch, self.transport.due(ticket) else { return }
      self.connect()
    }
  }

  private func reject(_ cause: DropCause) {
    // A local, passing failure takes the ordinary bounded retry.
    if cause == .transportLost { lost(renewing: true); return }
    transport.cancel()
    let outcome = DropOutcome.decide(routesInstalled: routesInstalled, cause: cause)
    if outcome.routes != .terminate { suspend() }
    _ = apply(outcome, cause.failure(.handshakeFailed))
  }

  private func terminate(_ error: Error, stopping: Bool = false, planned: Bool = false) {
    freeTimer?.cancel()
    freeTimer = nil
    freeEnd = nil
    // A stop during a held failure answers the system at once.
    if let pending = held {
      held = nil
      holdRevision += 1
      pending(error)
    }
    monitor?.cancel()
    monitor = nil
    pathType = nil
    refresh?.cancel()
    refresh = nil
    generation += 1
    abortSwitch()
    reads.suspend()
    session?.cancel()
    session = nil
    paths = PathReducer()
    cancelHeal()
    productTask?.cancel()
    productTask = nil
    originalAddress = SessionOrigin()
    profileID = nil
    routesInstalled = false
    blocked = false
    reasserting = false
    let reply = startReply
    startReply = nil
    guard let reply else {
      if !stopping { cancelTunnelWithError(planned ? nil : error) }
      return
    }
    guard !stopping && !planned else { reply(error); return }
    // Routes were never installed. With on demand enabled the system starts
    // again, so a repeated failure is answered late instead of in a loop.
    let defaults = UserDefaults.standard
    let now = Int64(Date().timeIntervalSince1970)
    let failures = StartThrottle.failures(defaults.integer(forKey: Self.failuresKey),
                                          last: Int64(defaults.integer(forKey: Self.failureTimeKey)), now: now)
    defaults.set(failures + 1, forKey: Self.failuresKey)
    defaults.set(Int(now), forKey: Self.failureTimeKey)
    let hold = StartThrottle.hold(failures: failures, manual: manual)
    guard hold > 0 else { reply(error); return }
    held = reply
    holdRevision += 1
    let revision = holdRevision
    queue.asyncAfter(deadline: .now() + hold) { [weak self] in
      guard let self, self.holdRevision == revision, let reply = self.held else { return }
      self.held = nil
      reply(error)
    }
  }

  // Sleep keeps the routes, the session and its sockets. The system may keep
  // this process running, and a stale session is found on wake.
  override func sleep(completionHandler: @escaping () -> Void) {
    completionHandler()
  }

  override func wake() {
    queue.async {
      if self.checkFreeEnd() { return }
      if let check = self.paths.wake() { self.schedule(check) }
      self.resume()
    }
  }

  override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
    queue.async {
      if reason == .userInitiated && self.freeEnd != nil {
        SessionAlerts.cancel([.warning, .expiry], delivered: true)
      }
      let cause = StopCause(system: reason.rawValue)
      let outcome = DropOutcome.decide(routesInstalled: self.routesInstalled, cause: .stop(cause))
      // The app cannot read this process after it exits. Keep the reason for the next query.
      UserDefaults.standard.set(cause.rawValue, forKey: Self.stopKey)
      self.lifecycleLog.info("Stop \(String(describing: cause), privacy: .public), withdrawn: \(outcome.disableOnDemand)")
      self.terminate(WireError.stopped, stopping: true)
      completionHandler()
    }
  }
}
