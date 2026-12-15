import Network
import NetworkExtension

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

private final class Session {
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
  func cancel() { control.cancel(); packets.cancel() }
}

final class PacketTunnelProvider: NEPacketTunnelProvider {
  private let queue = DispatchQueue(label: "io.fortisnet.vpn.flow")
  private var session: Session?
  private var startReply: ((Error?) -> Void)?
  private var refresh: Task<Void, Never>?
  private var profileID: String?
  private var monitor: NWPathMonitor?
  private var transport = TransportGate()
  private var retry = RetryBudget()
  private var generation = 0
  private var reads = ReadGate()
  private var routesInstalled = false
  private var peer: String?
  private var failed = Set<String>()

  override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
    queue.async {
      guard messageData == Data([1]), self.session?.ready == true,
            let peer = self.peer else { completionHandler?(nil); return }
      completionHandler?(Data(peer.utf8))
    }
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
      self.peer = config.serverAddress
      self.failed.removeAll()
      self.startReply = completionHandler
      self.retry = RetryBudget()
      self.transport = TransportGate()
      let epoch = self.generation
      let monitor = NWPathMonitor()
      self.monitor = monitor
      monitor.pathUpdateHandler = { [weak self] path in
        guard let self, self.generation == epoch else { return }
        // A path requiring a connection can become usable by dialing.
        if self.transport.update(available: path.status != .unsatisfied) {
          self.connect()
        }
      }
      monitor.start(queue: self.queue)
      self.connect()
    }
  }

  private func connect() {
    // Keep the installed routes and packet pump suspended during recovery.
    guard routesInstalled, !failed.isEmpty, let (profile, _, id) = try? Identity.current(),
          id == profileID, let location = profile.location, let backups = profile.backups else {
      prepareSession()
      return
    }
    let allowed = Set(backups.keys).union([profile.gateway])
    let epoch = generation
    refresh = Task { [weak self] in
      let listing = try? await GatewayDirectory.read()
      guard let self else { return }
      self.queue.async {
        guard self.generation == epoch, self.profileID == id else { return }
        self.refresh = nil
        self.peer = listing?.best(location: location, allowed: allowed, failed: self.failed,
                                   now: Int64(Date().timeIntervalSince1970)) ?? self.protocolConfiguration.serverAddress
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
          } catch { self.reject(error) }
        }
      }
    } catch { reject(error) }
  }

  private func openSession() {
    do {
      let (signed, key, id) = try Identity.current()
      guard id == profileID, let peer, let configured = protocolConfiguration.serverAddress else { throw WireError.profile }
      _ = try signed.forPeer(configured)
      let profile = try signed.forPeer(peer)
      let dir = try profile.credentials()
      let current: Session
      do { current = try Session(slot: profile.slot, queue: queue) }
      catch { try? FileManager.default.removeItem(at: dir); throw error }
      session = current
      current.control.source.setEventHandler { [weak self, weak current] in
        guard let self, let current, self.session === current else { return }
        self.handle(current, profile)
      }
      current.packets.source.setEventHandler { [weak self, weak current] in
        guard let self, let current, self.session === current else { return }
        self.deliver(current, profile.dual)
      }
      let packets = current.packets.worker, control = current.control.worker
      DispatchQueue.global(qos: .userInitiated).async {
        defer {
          close(control)
          close(packets)
          try? FileManager.default.removeItem(at: dir)
        }
        FWTransfer(packets, control, dir.path, profile.gateway, profile.port, profile.dual, key)
      }
      queue.asyncAfter(deadline: .now() + 20) { [weak self, weak current] in
        guard let self, let current, self.session === current, !current.ready else { return }
        self.lost()
      }
    } catch { reject(error) }
  }

  private func handle(_ current: Session, _ profile: Profile) {
    var byte: UInt8 = 0
    let n = read(current.control.fd, &byte, 1)
    if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
    guard n == 1 else { lost(); return }
    do {
      switch try current.policy.receive(byte) {
      case .wait: break
      case .grant:
        var grant: UInt8 = 71
        guard write(current.control.fd, &grant, 1) == 1 else { lost(); return }
      case .activate:
        if routesInstalled { activate(current, profile); return }
        setTunnelNetworkSettings(TunnelPolicy.settings(profile)) { error in
          self.queue.async {
            guard self.session === current else { return }
            if let error { self.terminate(error); return }
            self.routesInstalled = true
            self.activate(current, profile)
          }
        }
      case .renew: lost(renewing: true)
      }
    } catch { reject(error) }
  }

  private func activate(_ current: Session, _ profile: Profile) {
    current.ready = true
    retry.authenticated()
    failed.removeAll()
    reasserting = false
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
          do { try PacketBridge.send(packets, families: families, dual: dual, to: current.packets.fd) }
          catch { self.lost(); return }
        }
        self.readFlow()
      }
    }
  }

  private func deliver(_ current: Session, _ dual: Bool) {
    do {
      try PacketBridge.receive(from: current.packets.fd, dual: dual, ready: current.ready) {
        packetFlow.writePackets($0, withProtocols: $1)
      }
    } catch { lost() }
  }

  private func lost(renewing: Bool = false) {
    if !renewing, let peer { failed.insert(peer) }
    reads.suspend()
    session?.cancel()
    session = nil
    guard let delay = retry.next(renewing: renewing) else {
      // After a previously authenticated session, keep the default routes
      // while waiting for the user to explicitly disconnect and reconnect.
      if routesInstalled { reasserting = true }
      else { terminate(WireError.transport) }
      return
    }
    reasserting = true
    let epoch = generation
    queue.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self, self.generation == epoch, self.transport.shouldRetryNow() else { return }
      self.connect()
    }
  }

  private func reject(_ error: Error) {
    guard routesInstalled else { terminate(error); return }
    reads.suspend()
    session?.cancel()
    session = nil
    reasserting = true
  }

  private func terminate(_ error: Error, stopping: Bool = false) {
    monitor?.cancel()
    monitor = nil
    refresh?.cancel()
    refresh = nil
    generation += 1
    reads.suspend()
    session?.cancel()
    session = nil
    profileID = nil
    routesInstalled = false
    reasserting = false
    let reply = startReply
    startReply = nil
    if let reply { reply(error) }
    else if !stopping { cancelTunnelWithError(error) }
  }

  override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
    queue.async {
      self.terminate(WireError.stopped, stopping: true)
      completionHandler()
    }
  }
}
