import Foundation
import Network
import NetworkExtension

struct TunnelPolicy {
  enum Stage { case offer, slot, suite, ready, active, ended }
  enum Action { case wait, grant, activate, renew }
  private(set) var stage = Stage.offer
  let slot: Int

  mutating func receive(_ byte: UInt8) throws -> Action {
    switch (stage, byte) {
    case (.offer, 80): stage = .slot // P
    case (.slot, _) where Int(byte) == slot && (1...32).contains(slot):
      stage = .suite
      return .grant
    case (.suite, 65), (.suite, 67), (.suite, 75): stage = .ready // AES, ChaCha or gateway AEGIS
    case (.ready, 82): // R
      stage = .active
      return .activate
    case (.active, 78): // N
      stage = .ended
      return .renew
    default: throw WireError.transport
    }
    return .wait
  }

  static func family(_ packet: Data, dual: Bool) -> Int32? {
    guard packet.count <= 1420, let first = packet.first else { return nil }
    switch first >> 4 {
    case 4 where packet.count >= 20: return AF_INET
    case 6 where dual && packet.count >= 40: return AF_INET6
    default: return nil
    }
  }

  static func tunnelMTU(_ link: Int?) -> Int {
    guard let link, link > 0 else { return 1420 }
    return min(1420, max(1280, link - 80))
  }

  static func interfaceMTU(_ name: String?) -> Int? {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard let name, getifaddrs(&head) == 0 else { return nil }
    defer { freeifaddrs(head) }
    var item = head
    while let entry = item?.pointee {
      if entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
         String(cString: entry.ifa_name) == name, let data = entry.ifa_data {
        return Int(data.assumingMemoryBound(to: if_data.self).pointee.ifi_mtu)
      }
      item = entry.ifa_next
    }
    return nil
  }

  // Addresses tell two networks of one interface type apart without location
  // access. Self-assigned IPv4 is skipped. IPv6 counts only without IPv4.
  static func identity(name: String, v4: [String], v6: [String]) -> String {
    let routed = v4.filter { !$0.hasPrefix("169.254.") }.sorted()
    let global = v6.filter { !$0.lowercased().hasPrefix("fe80") }.sorted()
    return ([name] + (routed.isEmpty ? global : routed)).joined(separator: ",")
  }

  static func interfaceIdentity(_ name: String?) -> String {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard let name, getifaddrs(&head) == 0 else { return name ?? "" }
    defer { freeifaddrs(head) }
    var v4 = [String](), v6 = [String]()
    var item = head
    while let entry = item?.pointee {
      item = entry.ifa_next
      guard String(cString: entry.ifa_name) == name, let address = entry.ifa_addr else { continue }
      let family = Int32(address.pointee.sa_family)
      guard family == AF_INET || family == AF_INET6 else { continue }
      var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                        nil, 0, NI_NUMERICHOST) == 0 else { continue }
      // Drop the scope suffix of link-local IPv6.
      let text = String(String(cString: host).prefix { $0 != "%" })
      if family == AF_INET { v4.append(text) } else { v6.append(text) }
    }
    return identity(name: name, v4: v4, v6: v6)
  }

  static func settings(_ profile: Profile, linkMTU: Int? = nil) -> NEPacketTunnelNetworkSettings {
    let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: profile.gateway)
    settings.mtu = NSNumber(value: tunnelMTU(linkMTU))
    let v4 = NEIPv4Settings(addresses: [profile.address], subnetMasks: ["255.255.255.255"])
    v4.includedRoutes = [.default()]
    settings.ipv4Settings = v4
    // Capture IPv6 even on exit/1. The packet pump discards it unless dual was negotiated.
    let v6 = NEIPv6Settings(addresses: [profile.address6], networkPrefixLengths: [128])
    v6.includedRoutes = [.default()]
    settings.ipv6Settings = v6
    let dns = NEDNSSettings(servers: ["1.1.1.1"])
    dns.matchDomains = [""]
    dns.matchDomainsNoSearch = true
    settings.dnsSettings = dns
    return settings
  }
}

// Defer only an already scheduled retry. This gate never starts an attempt
// on its own. A new round after exhaustion comes from RetryBudget.resume.
struct TransportGate {
  private var observed = false
  private var offline = false
  private var revision: UInt64 = 0
  private var pending: UInt64?

  mutating func schedule() -> UInt64 {
    revision &+= 1
    pending = revision
    return revision
  }

  mutating func cancel() { pending = nil }

  mutating func update(available: Bool) -> Bool {
    let restored = offline && available
    if available { observed = true }
    offline = observed && !available
    guard restored, pending != nil else { return false }
    pending = nil
    return true
  }

  mutating func due(_ ticket: UInt64) -> Bool {
    guard pending == ticket, !offline else { return false }
    pending = nil
    return true
  }
}

// Only the first failed rebuild after a promotion gets a short retry.
// Persistent directory or admission failures keep the normal backoff.
struct StandbySchedule {
  static let initial: Double = 0.75
  private var expedited = false
  mutating func promoted() { expedited = true }
  mutating func parked() { expedited = false }
  mutating func retry(jitter: Int = 0, loss: Int = 0,
                      spread: Int = Int.random(in: 0...100)) -> Double {
    defer { expedited = false }
    guard expedited else { return 15 }
    let extra = min(150, max(0, jitter)) + min(100, max(0, loss)) + min(100, max(0, spread))
    return Double(600 + extra) / 1000
  }
}

// Only a transport loss may initiate another attempt. The cold path has
// no authenticated owner and gets at most one other pinned address.
enum ProductRecovery {
  static func next(_ order: [String], last: String, failed: Set<String>, installed: Bool) -> String? {
    guard order.contains(last) else { return nil }
    if let unused = order.first(where: { !failed.contains($0) }) { return unused }
    guard installed else { return nil }
    return order.first(where: { $0 != last }) ?? last
  }
}

struct RetryBudget {
  private var remaining = 0
  private var rounds = 0
  mutating func authenticated() {
    remaining = 4
    rounds = 0
  }
  // A returned network or a wake earns one more bounded round after an
  // exhausted one. Each round waits longer before its first attempt, up to
  // 30 seconds, then retries after 2, 4 and 8 seconds.
  mutating func resume() -> Double {
    rounds += 1
    remaining = 3
    return Double(min(30, 1 << min(rounds, 5)))
  }
  mutating func next(renewing: Bool) -> Double? {
    guard remaining > 0 else { return nil }
    remaining -= 1
    return renewing && remaining == 3 ? 0.25 : Double(1 << (3 - remaining))
  }
}

// The system allows one pending read. During reauthentication the old
// completion may arrive after a new association has taken over.
struct ReadGate {
  private var epoch: UInt64 = 0
  private var outstanding: UInt64?
  private var dual: Bool?

  mutating func activate(dual: Bool) {
    epoch &+= 1
    self.dual = dual
  }
  mutating func suspend() { dual = nil }
  mutating func begin() -> UInt64? {
    guard dual != nil, outstanding == nil else { return nil }
    outstanding = epoch
    return epoch
  }
  mutating func accept(_ token: UInt64) -> Bool? {
    guard token == outstanding else { return nil }
    outstanding = nil
    return token == epoch ? dual : nil
  }
}

// One datagram carries one IP packet. Never replay queued data after a
// disconnect or spin while the native worker is applying backpressure.
// The provider runs all reads on one serial queue. Reuse scratch space, but
// copy each accepted datagram into independent storage for packetFlow.
final class PacketScratch {
  fileprivate var bytes = [UInt8](repeating: 0, count: 1421)
}

enum PacketBridge {
  @discardableResult
  static func send(_ packets: [Data], families: [NSNumber], dual: Bool, to fd: Int32) throws -> Int {
    var ignored: UInt64 = 0
    return try send(packets, families: families, dual: dual, to: fd, uploaded: &ignored)
  }

  static func send(_ packets: [Data], families: [NSNumber], dual: Bool, to fd: Int32,
                   uploaded: inout UInt64) throws -> Int {
    var drops = 0
    guard packets.count == families.count else { throw WireError.transport }
    for (data, family) in zip(packets, families) {
      guard TunnelPolicy.family(data, dual: dual) == family.int32Value else { continue }
      var count: Int
      repeat {
        count = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
      } while count < 0 && errno == EINTR
      if count < 0 && (errno == EAGAIN || errno == ENOBUFS) { drops += 1; continue }
      guard count == data.count else { throw WireError.transport }
      uploaded &+= UInt64(count)
    }
    return drops
  }

  static func receive(from fd: Int32, dual: Bool, ready: Bool,
                      scratch: PacketScratch = PacketScratch(),
                      consume: ((Data) -> Bool)? = nil,
                      deliver: ([Data], [NSNumber]) -> Bool) throws {
    var packets = [Data](), families = [NSNumber]()
    for _ in 0..<32 {
      let n = scratch.bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
      if n < 0 && (errno == EAGAIN || errno == EINTR) { break }
      guard n > 0 else { throw WireError.transport }
      guard ready else { continue }
      let data = Data(scratch.bytes.prefix(n))
      guard let family = TunnelPolicy.family(data, dual: dual) else { continue }
      if consume?(data) == true { continue }
      packets.append(data)
      families.append(NSNumber(value: family))
    }
    if !packets.isEmpty && !deliver(packets, families) { throw WireError.transport }
  }
}


// The directory ranks endpoints. Only the signed profile authorizes an address and key.
struct GatewayDirectory: Decodable {
  let version: Int
  let serverTime: Int64
  let nodes: [Entry]
  struct Entry: Decodable {
    let ipv4: String
    let location: String
    let vpnReady: Bool
    let lastSeen: Int64
    let cpuPercent: Int?
    var sustainedLoad: Bool? = nil
    var availableSlots: Int? = nil
    var gatewayCost: Int? = nil

    var selectionCost: Int {
      if let gatewayCost { return gatewayCost }
      let occupied = 32 - (availableSlots ?? 0)
      return 5500 + 25 * (cpuPercent ?? 100) + 2000 * occupied / 32
    }
  }

  func recovery(location: String, allowed: Set<String>, failed: Set<String>, now: Int64) -> String? {
    best(location: location, allowed: allowed, failed: failed, now: now)
      ?? best(location: location, allowed: allowed, failed: [], now: now)
  }

  func best(location: String, allowed: Set<String>, failed: Set<String>, now: Int64) -> String? {
    guard version == 1, nodes.count <= 256, (now-30...now+5).contains(serverTime) else { return nil }
    return nodes.filter { n in
      if let cost = n.gatewayCost, n.availableSlots == nil || !(0...10000).contains(cost) { return false }
      let maxAge: Int64 = n.availableSlots == nil ? 29 : 19
      guard (0...32).contains(n.availableSlots ?? 0), n.location == location, allowed.contains(n.ipv4), !failed.contains(n.ipv4),
            n.vpnReady, (serverTime-maxAge...serverTime+5).contains(n.lastSeen),
            (now-maxAge...now+5).contains(n.lastSeen) else { return false }
      return n.cpuPercent.map { (0...100).contains($0) } ?? true
    }.min { a, b in
      if (a.cpuPercent == nil) != (b.cpuPercent == nil) { return a.cpuPercent != nil }
      if (a.sustainedLoad == true) != (b.sustainedLoad == true) { return b.sustainedLoad == true }
      if a.selectionCost != b.selectionCost { return a.selectionCost < b.selectionCost }
      if a.lastSeen != b.lastSeen { return a.lastSeen > b.lastSeen }
      return a.ipv4 < b.ipv4
    }?.ipv4
  }

  static func read(near gateway: String) async throws -> GatewayDirectory {
    guard gateway.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }), let url = URL(string: "https://vpn.fortisnet.io/api/nodes/near/\(gateway)") else { throw WireError.transport }
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 3
    let session = URLSession(configuration: config, delegate: DeviceExchange(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let startedAt = Date()
    let start = DispatchTime.now().uptimeNanoseconds
    var status = 0
    var complete = false
    let request = DeviceExchange.apiRequest(url)
    var responseJSON = false
    var data = Data()
    defer { ExchangeLog.shared.record(3, status, start, complete, startedAt: startedAt, request: request,
                                      responseJSON: responseJSON, reply: complete ? data : nil) }
    let (bytes, response) = try await session.bytes(for: request)
    responseJSON = (response as? HTTPURLResponse)?.mimeType == "application/json"
    status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard let http = response as? HTTPURLResponse, http.url == url, http.statusCode == 200,
          http.mimeType == "application/json" else { throw WireError.transport }
    for try await byte in bytes {
      guard data.count < 65536 else { throw WireError.transport }
      data.append(byte)
    }
    let directory = try JSONDecoder().decode(GatewayDirectory.self, from: data)
    complete = true
    return directory
  }
}

// One switch at a time. Only the forwarding owner can touch packetFlow.
// A second fresh proof is required before releasing the old association.
struct ExitHandoff {
  enum Phase { case preparing, checking, parked, confirming, complete }
  private(set) var phase = Phase.preparing
  private(set) var probe: ExitProbe?
  let target: String
  let slot: Int

  // A dropped datagram must not consume the entire four-second proof window.
  // Reuse the challenge within a phase so delayed replies remain usable.
  static let retryDelaysMS = [300, 720, 1700]
  func pending(_ packet: [UInt8], phase expected: Phase) -> Bool {
    (expected == .checking || expected == .confirming) &&
      phase == expected && probe?.packet == packet
  }

  mutating func admitted() throws -> [UInt8] {
    guard phase == .preparing else { throw WireError.transport }
    phase = .checking
    return nextProbe()
  }

  private mutating func nextProbe() -> [UInt8] {
    let next = ExitProbe(slot: slot)
    probe = next
    return next.packet
  }

  mutating func promote() throws -> [UInt8] {
    guard phase == .parked else { throw WireError.transport }
    phase = .confirming
    return nextProbe()
  }

  // Only a verified reserve can return to parked after a late owner reply.
  mutating func withdrawPromotion() {
    guard phase == .confirming else { return }
    probe = nil
    phase = .parked
  }

  mutating func accept(_ packet: Data, park: Bool = false) -> Bool {
    guard let probe, probe.matches(Array(packet), expected: target) else { return false }
    self.probe = nil
    if phase == .checking && park {
      phase = .parked
    } else if phase == .checking {
      phase = .confirming
      _ = nextProbe()
    } else {
      phase = .complete
    }
    return true
  }
}

// Milliseconds on a monotonic clock. A late heartbeat alone is not enough
// to move a healthy device. Give the active exit a chance to prove liveness.
struct StandbyPolicy {
  enum Action { case wait, challenge, promote }
  private var challenged: Int64?
  private var healthyUntil: Int64 = 0
  private var attempts = 0
  private var window: Int64 = 500
  private(set) var interval = 100
  private var idleSince: Int64?
  // Ages can grow even when a delayed ACK advances during confirmation.
  // Compare the actual acknowledged send and delivered byte counter.
  struct Progress: Equatable {
    let control: Int64
    let received: UInt64
  }
  private var proofProgress: Progress?
  private var challengedProgress: Progress?
  private var guardedUntil: Int64 = 0
  static let threshold: Int64 = 1400
  static func nextCheck(_ age: Int64, fast: Bool = true) -> Int {
    guard fast else { return 750 }
    return max(100, min(1000, Int(threshold - age)))
  }

  func nextSample(now: Int64, active: Int64, fast: Bool) -> Int {
    if !fast, let idleSince, now - idleSince >= 30000 {
      return max(100, min(1000, 2800 - Int(active)))
    }
    return Self.nextCheck(active, fast: fast)
  }

  func stillNeeded(now: Int64, active: Int64, online: Bool, progress: Progress? = nil) -> Bool {
    online && now >= healthyUntil && active >= Self.threshold && progress == proofProgress
  }

  mutating func proved(at now: Int64) {
    challenged = nil
    healthyUntil = now + 1000
    // A probe recently contradicted the control timeout. Give this noisy
    // path one more reply window to avoid oscillating between healthy exits.
    guardedUntil = now + 20000
  }

  mutating func sample(now: Int64, active: Int64, spare: Int64, online: Bool, fast: Bool = true,
                       loss: Int = -1, jitter: Int = -1, steady: Bool = false,
                       progress: Progress? = nil) -> Action {
    if fast { idleSince = nil } else if idleSince == nil { idleSince = now }
    proofProgress = nil
    guard online, active >= (fast ? Self.threshold : 2800), now >= healthyUntil else {
      challenged = nil
      return .wait
    }
    if challenged != nil && progress != challengedProgress {
      challenged = nil
      return .wait
    }
    guard let start = challenged else {
      challengedProgress = progress
      // Fit extra proofs inside the original deadline on a noisy path.
      let stable = fast && steady && loss == 0 && (0...10).contains(jitter) && now >= guardedUntil
      window = now < guardedUntil ? 900 : (stable ? 300 : 500)
      interval = stable ? 75 : (now < guardedUntil ? 100 : (loss >= 30 || jitter >= 80 ? 50 : 100))
      challenged = now
      attempts = 1
      return .challenge
    }
    if Int64(attempts * interval) < window && now - start >= Int64(attempts * interval) {
      attempts += 1
      return .challenge
    }
    guard now - start >= (now < guardedUntil ? 900 : window), (0...1200).contains(spare) else { return .wait }
    challenged = nil
    proofProgress = progress
    return .promote
  }
}

// Lifecycle decisions below are plain values. The manager and the provider
// apply them, and tests replay them against scripted network events.

// The system configuration this app intends to save. A saved configuration
// that differs in any field is refused before the tunnel starts.
struct ManagerIntent: Equatable {
  enum Rule: Equatable { case connectAny, other }
  enum ProfileState { case valid, missing, invalid }

  var provider: String
  var gateway: String
  var profile: String
  var enabled = true
  var includeAllNetworks = true
  var excludeLocalNetworks = false
  // Not needed while includeAllNetworks is set. Recorded so that turning it
  // on is a deliberate, device-tested change.
  var enforceRoutes = false
  // Deliberately left outside the tunnel, as the system does by default.
  // Forcing Apple push, calls and carrier messaging through the tunnel
  // breaks their delivery, and the last one keeps Xcode device links working.
  var excludeCellularServices = true
  var excludeAPNs = true
  var excludeDeviceCommunication = true
  var onDemand: Bool
  var rules: [Rule]

  // On demand restarts the tunnel after a reboot or a killed provider. It is
  // only requested while the user wants protection and has a usable profile.
  static func make(provider: String, gateway: String, profile: String, wanted: Bool,
                   reconnect: Bool, state: ProfileState) -> ManagerIntent? {
    guard wanted, state == .valid, !gateway.isEmpty, !profile.isEmpty else { return nil }
    return ManagerIntent(provider: provider, gateway: gateway, profile: profile,
                         onDemand: reconnect, rules: reconnect ? [.connectAny] : [])
  }

  func matches(_ saved: ManagerIntent?) -> Bool { saved == self }
}

// What the app can tell from the saved configuration alone, without a
// running provider. Permission withdrawal and removal read differently.
enum ConfigurationState: String {
  case absent, idle, ready, disabled, removed, altered

  static func of(wanted: Bool, exists: Bool, enabled: Bool, matches: Bool) -> ConfigurationState {
    guard wanted else { return exists ? .idle : .absent }
    guard exists else { return .removed }
    guard enabled else { return .disabled }
    return matches ? .ready : .altered
  }
}

// Automatic restart is on unless the user turns it off. A build before this
// preference left a flag that the app retires once without changing it.
struct ReconnectChange: Equatable {
  let preference: Bool?
  let clearLegacy: Bool
  let onDemand: Bool

  static func of(requested: Bool, legacy: Bool, preference: Bool, wanted: Bool) -> ReconnectChange {
    if !requested && legacy {
      return ReconnectChange(preference: nil, clearLegacy: true, onDemand: wanted && preference)
    }
    return ReconnectChange(preference: requested, clearLegacy: legacy, onDemand: wanted && requested)
  }
}

// Raw values follow NEProviderStopReason, so no availability check is needed.
enum StopCause: Int, CaseIterable {
  case unknown = -1
  case none = 0, userInitiated, providerFailed, noNetwork, networkChanged, providerDisabled,
       authenticationCanceled, configurationFailed, idleTimeout, configurationDisabled,
       configurationRemoved, superceded, userLogout, userSwitch, connectionFailed, sleep,
       appUpdate, internalError

  init(system raw: Int) { self = StopCause(rawValue: raw) ?? .unknown }

  // The user or the system withdrew this tunnel. An automatic restart would
  // work against that choice. Every other stop should be restarted.
  var withdrawn: Bool {
    switch self {
    case .userInitiated, .providerDisabled, .authenticationCanceled, .configurationDisabled,
         .configurationRemoved, .superceded, .userLogout: return true
    default: return false
    }
  }
}

enum DropCause: Equatable {
  case transportLost, retriesExhausted, rejected, credentialsInvalid
  case stop(StopCause)

  // For local failures. A gateway that breaks the signed order is rejected
  // by the caller. A failed keychain read cannot be told apart from a missing
  // profile here, so the app confirms with its own read before it retires
  // automatic restart.
  static func of(_ error: Error) -> DropCause {
    switch error {
    case WireError.transport, WireError.busy, WireError.stopped: return .transportLost
    default: return .credentialsInvalid
    }
  }

  func failure(_ fallback: TunnelStartFailure) -> TunnelStartFailure {
    switch self {
    case .rejected: return .accessRejected
    case .credentialsInvalid: return .credentialsInvalid
    default: return fallback
    }
  }
}

// Installed routes survive every failure. Only a stop request or a failure
// before the first authenticated session removes them.
struct DropOutcome: Equatable {
  enum Routes: Equatable { case reassert, blocked, terminate }
  let routes: Routes
  let disableOnDemand: Bool

  // A network failure waits for the network. A refusal waits for the user.
  var blockage: Blockage {
    guard routes == .blocked else { return .none }
    return disableOnDemand ? .terminal : .waiting
  }

  static func decide(routesInstalled: Bool, cause: DropCause) -> DropOutcome {
    switch cause {
    case .stop(let reason):
      return DropOutcome(routes: .terminate, disableOnDemand: reason.withdrawn)
    case .transportLost:
      return DropOutcome(routes: routesInstalled ? .reassert : .terminate, disableOnDemand: false)
    case .retriesExhausted:
      return DropOutcome(routes: routesInstalled ? .blocked : .terminate, disableOnDemand: false)
    case .rejected, .credentialsInvalid:
      return DropOutcome(routes: routesInstalled ? .blocked : .terminate, disableOnDemand: true)
    }
  }
}

// Why forwarding is paused with routes kept. Only a pause caused by the
// network ends by itself: when a usable path arrives, when the device wakes
// on one, or on the slow heal timer. Rejected access and invalid
// credentials never retry alone.
enum Blockage: Equatable {
  case none, waiting, terminal

  func resumes(pathUsable: Bool) -> Bool { self == .waiting && pathUsable }
}

// A gateway can fall silent while the network stays up, so no path change
// ever comes. While blocked on a network failure one more round is tried on
// a slow timer. One ticket covers the timer and a round that a path change
// or a wake starts, so rounds never stack.
struct HealSchedule {
  static let interval = 300.0
  static let jitter = 60.0

  struct Ticket: Equatable {
    let id: UInt64
    let delay: Double
  }

  private var serial: UInt64 = 0
  private var pending: UInt64?
  var armed: Bool { pending != nil }

  private mutating func issue(_ delay: Double) -> Ticket {
    serial &+= 1
    pending = serial
    return Ticket(id: serial, delay: delay)
  }

  // The slow timer. Nil when one is already pending. A refusal clears it.
  mutating func arm(_ blockage: Blockage, spread: Double = .random(in: 0...1)) -> Ticket? {
    guard blockage == .waiting else {
      pending = nil
      return nil
    }
    guard pending == nil else { return nil }
    return issue(Self.interval + Self.jitter * min(1, max(0, spread)))
  }

  // A round starts after its own backoff. It replaces the slow timer.
  mutating func round(after delay: Double) -> Ticket { issue(delay) }

  mutating func cancel() { pending = nil }

  mutating func due(_ id: UInt64) -> Bool {
    guard pending == id else { return false }
    pending = nil
    return true
  }
}

// The state reported to the app. Protection is only claimed while routes
// are installed and an authenticated session is forwarding.
enum LinkPhase: String {
  case stopped, starting, protected, recovering, blocked

  static func of(starting: Bool, routes: Bool, forwarding: Bool, retrying: Bool) -> LinkPhase {
    if routes { return forwarding ? .protected : (retrying ? .recovering : .blocked) }
    return starting ? .starting : .stopped
  }

  var reasserting: Bool { self == .recovering || self == .blocked }
}

// A start requested by the system repeats for as long as on demand stays
// enabled. Hold each repeated failure so that the loop cannot spin.
enum StartThrottle {
  static let quiet: Int64 = 600
  static let holds: [Double] = [0, 1, 2, 5, 10, 30]

  static func failures(_ count: Int, last: Int64, now: Int64) -> Int {
    now >= last && now - last < quiet ? max(0, count) : 0
  }

  static func hold(failures: Int, manual: Bool) -> Double {
    manual ? 0 : holds[min(max(0, failures), holds.count - 1)]
  }

  static let patience = 3

  // The provider cannot change its own configuration. The app retires on
  // demand after a terminal failure, once its own profile read agrees, or
  // after it has watched several starts in a row fail for any reason.
  static func retire(_ failure: TunnelStartFailure, profileValid: Bool, repeats: Int = 1) -> Bool {
    if repeats >= patience { return true }
    switch failure {
    case .accessRejected: return true
    case .credentialsInvalid: return !profileValid
    default: return false
    }
  }
}

struct PathSnapshot: Equatable {
  enum Status { case satisfied, unsatisfied, requiresConnection }
  enum Link: String { case wifi, cellular, wired }
  var status: Status
  // Nil when no physical interface is in use, for example only the tunnel.
  var link: Link?
  // Interface name and its addresses. Two networks of the same type differ here.
  var identity = ""

  var key: String? {
    guard status == .satisfied, let link else { return nil }
    return link.rawValue + "|" + identity
  }
}

// Decides when the session must move to a new underlying network. A session
// remembers the network it was opened on. Each change, restored path or wake
// schedules one check, and a newer event replaces an older check.
struct PathReducer {
  static let debounce = 0.35
  // Long enough for a live session to acknowledge once in either cadence.
  static let settle = 3.0

  struct Check: Equatable {
    let ticket: UInt64
    let delay: Double
    let abandonStandby: Bool
  }

  private(set) var revision = 0
  private(set) var usable: String?
  private(set) var offline = false
  // The last observation brought a usable path that was not there before.
  private(set) var arrived = false
  var online: Bool { !offline && usable != nil }
  private var established: String?
  private var serial: UInt64 = 0
  private var pending: UInt64?

  static func stale(age: Int64, fast: Bool) -> Bool {
    age >= (fast ? StandbyPolicy.threshold : 2 * StandbyPolicy.threshold)
  }

  private mutating func schedule(_ delay: Double, abandonStandby: Bool) -> Check {
    serial &+= 1
    pending = serial
    return Check(ticket: serial, delay: delay, abandonStandby: abandonStandby)
  }

  mutating func observe(_ path: PathSnapshot) -> Check? {
    arrived = false
    if path.status == .unsatisfied {
      guard !offline else { return nil }
      offline = true
      revision += 1
      pending = nil
      return nil
    }
    // Ignore duplicate notifications, including those caused by tunnel settings.
    guard let key = path.key, offline || key != usable else { return nil }
    offline = false
    usable = key
    revision += 1
    arrived = true
    guard let established else { return nil }
    let moved = key != established
    return schedule(moved ? Self.debounce : Self.settle, abandonStandby: moved)
  }

  // Call with the network the new owner was opened on.
  mutating func establish(_ key: String?) -> Check? {
    established = key ?? usable
    pending = nil
    guard !offline, let usable, usable != established else { return nil }
    return schedule(Self.debounce, abandonStandby: false)
  }

  // No owner remains. Recovery is driven by the retry schedule instead.
  mutating func drop() {
    established = nil
    pending = nil
  }

  // Sleep never changes routes or the session. A wake only schedules a check.
  mutating func wake() -> Check? {
    guard established != nil, !offline else { return nil }
    return schedule(Self.settle, abandonStandby: false)
  }

  func current(_ ticket: UInt64) -> Bool { pending == ticket }

  // True when the session must be renewed on the current network.
  mutating func confirm(_ ticket: UInt64, stale: Bool) -> Bool {
    guard pending == ticket else { return false }
    pending = nil
    guard !offline, let usable, let established else { return false }
    return usable != established || stale
  }
}

/// Message 6 is local IPC only. An empty payload acknowledges that this
/// session has no address. A missing reply means the read must be retried.
struct SessionOrigin {
  private var address: String?
  private var erased = false

  mutating func respond(_ message: Data, session: UUID, appStart: Bool) -> Data? {
    guard message.first == 6, message.count <= 96,
          let text = String(data: message.dropFirst(), encoding: .utf8) else { return nil }
    let fields = text.split(separator: " ", omittingEmptySubsequences: false)
    guard fields.count == 2, fields[0] == session.uuidString else { return nil }
    let value = String(fields[1])
    if value == "!" {
      address = nil
      erased = true
    } else if appStart && !erased && address == nil &&
      (IPv4Address(value) != nil || IPv6Address(value) != nil) {
      address = value
    }
    return Data((address ?? "").utf8)
  }
}
