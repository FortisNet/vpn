import Foundation
import CryptoKit
import Security
import Darwin

// Stable codes are passed across the Network Extension boundary without
// including a URL, key, account identifier or underlying error description.
enum TunnelStartFailure: Int, CustomNSError {
  case leaseFailed = 1, handshakeFailed, setupTimeout, networkSettingsFailed
  // Terminal. Restarting on demand cannot succeed until the user acts.
  case accessRejected, credentialsInvalid
  static var errorDomain: String { "io.fortisnet.vpn.start" }
  var errorCode: Int { rawValue }
}

enum WireError: Error { case profile, key, transport, busy, stopped }

struct Invitation: Codable {
  let challenge: Data
  let issuer: Data
  var host: String? = nil
  var slot: Int? = nil
}

struct Proof: Codable {
  let device: Data
  let proof: Data
}

struct Profile: Codable {
  let challenge: Data
  var gateway: String
  let slot: Int
  let dual: Bool
  let ca: Data
  let client: Data
  var server: Data
  var nextChallenge: Data? = nil
  var renewAfter: Int64? = nil

  var location: String? = nil
  var backups: [String: Data]? = nil

  func forPeer(_ address: String) throws -> Profile {
    if address == gateway { return self }
    guard let pin = backups?[address] else { throw WireError.profile }
    var peer = self
    peer.gateway = address
    peer.server = pin
    peer.location = nil
    peer.backups = nil
    return peer
  }

  var revocationID: String {
    let digest = SHA256.hash(data: client).map { String(format: "%02x", $0) }.joined()
    return "\(slot) \(digest)"
  }

  var port: Int32 { 41201 + Int32(slot) }
  var address: String { "192.0.2.\(slot == 1 ? 1 : slot + 1)" }
  var address6: String { "fd46:5700:\(String(slot, radix: 16))::1" }

  func validate(device: Data, invitation: Invitation) throws {
    guard (backups == nil) == (location == nil) else { throw WireError.profile }
    if let backups {
      guard let location, !location.isEmpty, location.count <= 70, (1...3).contains(backups.count),
            backups[gateway] == nil, !backups.values.contains(server),
            Set(backups.values).count == backups.count else { throw WireError.profile }
      var keys = Set<Data>()
      for der in [server] + Array(backups.values) {
        guard der.count <= 16384, let cert = SecCertificateCreateWithData(nil, der as CFData),
              let key = SecCertificateCopyKey(cert),
              let point = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              keys.insert(point).inserted else { throw WireError.profile }
      }
      for address in backups.keys {
        try forPeer(address).validate(device: device, invitation: invitation)
      }
    }
    var ip = in_addr()
    guard (1...32).contains(slot), challenge.count == 32, challenge == invitation.challenge,
          !gateway.utf8.contains(0), inet_pton(AF_INET, gateway, &ip) == 1,
          gateway == String(cString: inet_ntoa(ip)), (1...223).contains(Int(UInt32(bigEndian: ip.s_addr) >> 24)),
          let root = SecCertificateCreateWithData(nil, ca as CFData),
          let rootKey = SecCertificateCopyKey(root),
          let raw = SecKeyCopyExternalRepresentation(rootKey, nil) as Data?,
          raw != device, raw == (try P256.Signing.PublicKey(derRepresentation: invitation.issuer)).x963Representation
    else { throw WireError.profile }
    for (data, host) in [(client, "client.test"), (server, "server.test")] {
      guard data.count <= 16384, let leaf = SecCertificateCreateWithData(nil, data as CFData),
            let key = SecCertificateCopyKey(leaf),
            let point = SecKeyCopyExternalRepresentation(key, nil) as Data?,
            point != raw, (host == "client.test" ? point == device : point != device)
      else { throw WireError.profile }
      var trust: SecTrust?
      let policy = host == "server.test" ? SecPolicyCreateSSL(true, host as CFString)
        : SecPolicyCreateSSL(false, nil)
      guard SecTrustCreateWithCertificates(leaf, policy, &trust) == errSecSuccess,
            let trust, SecTrustSetAnchorCertificates(trust, [root] as CFArray) == errSecSuccess,
            SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
            SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
            SecTrustEvaluateWithError(trust, nil) else { throw WireError.profile }
    }
  }

  func credentials() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    do {
      for (name, cert) in [("ca", ca), ("client", client), ("server", server)] {
        let body = cert.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        let pem = "-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n"
        try Data(pem.utf8).write(to: dir.appendingPathComponent(name + ".pem"), options: .atomic)
      }
      return dir
    } catch {
      try? FileManager.default.removeItem(at: dir)
      throw error
    }
  }
}

struct SignedProfile: Codable {
  let body: Data
  let signature: Data
  var id: String { Data(SHA256.hash(data: body)).base64EncodedString() }

  // Only recovery metadata may be read before checking certificate validity.
  fileprivate func authenticatedBody(_ invite: Invitation) throws -> Profile {
    let issuer = try P256.Signing.PublicKey(derRepresentation: invite.issuer)
    let sig = try P256.Signing.ECDSASignature(derRepresentation: signature)
    guard body.count <= 49152, issuer.isValidSignature(sig,
      for: Data("FortisWire iOS profile v1\n".utf8) + body) else { throw WireError.profile }
    return try JSONDecoder().decode(Profile.self, from: body)
  }

  func verified(_ invite: Invitation, device: Data) throws -> Profile {
    let profile = try authenticatedBody(invite)
    try profile.validate(device: device, invitation: invite)
    return profile
  }
}

struct Installed: Codable {
  let invitation: Invitation
  let signed: SignedProfile
  var originalID: String? = nil
  var configurationID: String { originalID ?? signed.id }
}

// Unlike DispatchTime uptime, this clock includes the time spent asleep.
// The UTC end identifies a window even if its short JWT is renewed.
struct FreeEnd: Equatable {
  enum Action: Equatable {
    case wait(Double), retry, paid, replace(FreeEnd), disconnect, ignore
  }

  // The provider serializes callbacks. A consumed or replaced deadline
  // invalidates every old callback, including a wake queued with expiry.
  static func decide(expected: FreeEnd?, at now: Double,
                     read: () throws -> FreeEnd?) -> Action {
    guard let expected else { return .ignore }
    if now < expected.due { return .wait(expected.due - now) }
    do {
      guard let current = try read() else { return .paid }
      return expected.expired(at: now, current: current.window) ? .disconnect : .replace(current)
    } catch {
      return .retry
    }
  }

  let window: Int64
  let due: Double

  static var now: Double {
    var scale = mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    return Double(mach_continuous_time()) * Double(scale.numer) / Double(scale.denom) / 1e9
  }

  func expired(at instant: Double, current: Int64?) -> Bool {
    instant >= due && current == window
  }
}

struct ProductProfile: Codable {
  let id: String
  let expires: Int64
  let jwt: String
  let slot: Int
  let client: Data
  let ca: Data
  let servers: [String:Data]
  var freeUntil: Int64? = nil
  var freeRemainingMs: Int64? = nil
  var installedAt: Double? = nil
  var serverEpoch: Int64? = nil
  var gateways: [String]? = nil

  // The receipt orders the pinned group at issue time. Later publication
  // can make the same credential usable on the second pin.
  func confirmedPeers() throws -> [String] {
    let peers = gateways ?? servers.keys.sorted()
    guard (1...2).contains(servers.count), !peers.isEmpty, Set(peers).count == peers.count,
          peers.allSatisfy({ servers[$0] != nil }) else { throw WireError.profile }
    return peers
  }

  func orderedPeers() throws -> [String] {
    let confirmed = try confirmedPeers()
    return confirmed + servers.keys.filter { !confirmed.contains($0) }.sorted()
  }

  // Initial connection prefers a confirmed address. Recovery must keep
  // the alternate selected by the retry loop, even with a singleton hint.
  // After a verified handover the system preferences may still name the
  // previous city. Recover only on a member of the new committed group.
  func resumeRoute(_ peer: String, recovering: Bool) throws -> String {
    let desired = try servers[peer] != nil ? peer : confirmedPeers()[0]
    return try route(for: desired, recovering: recovering)
  }

  mutating func clampHandover(to deadline: Double, now: Double) throws {
    guard deadline > now, let offered = freeRemainingMs, (1...86_400_000).contains(offered)
    else { throw WireError.stopped }
    let remaining = Int64((deadline - now) * 1000)
    guard remaining > 0 else { throw WireError.stopped }
    freeRemainingMs = min(remaining, offered)
  }

  func route(for preferred: String, recovering: Bool = false) throws -> String {
    guard servers[preferred] != nil else { throw WireError.profile }
    let peers = try confirmedPeers()
    return recovering || peers.contains(preferred) ? preferred : peers[0]
  }

  // The monotonic clock includes sleep. A new installation always replaces
  // the anchor, while reopening a saved profile keeps its original age.
  func credentialTime(wall: Int64, elapsed: Double = FreeEnd.now) -> Int64 {
    guard let serverEpoch, (1...9_999_999_999).contains(serverEpoch),
          let installedAt, installedAt >= 0, elapsed >= installedAt else { return wall }
    return serverEpoch + Int64(elapsed - installedAt)
  }

  var remaining: Int64 { expires - credentialTime(wall: Int64(Date().timeIntervalSince1970)) }

  var freeEnd: FreeEnd? {
    deadline(now: FreeEnd.now, wall: Date().timeIntervalSince1970)
  }

  func deadline(now: Double, wall: Double) -> FreeEnd? {
    guard let window = freeUntil else { return nil }
    if let installedAt, installedAt <= now, let freeRemainingMs {
      return FreeEnd(window: window, due: installedAt + Double(freeRemainingMs) / 1000)
    }
    // Reboot or an older cached credential without a continuous anchor.
    return FreeEnd(window: window, due: now + max(0, Double(window) - wall))
  }

  func profile(_ device: Data, now: Int64) throws -> Profile {
    let peers = try orderedPeers()
    let now = credentialTime(wall: now)
    guard expires > now, expires <= now + 3605, (29...31).contains(slot),
          id.range(of: "^[a-f0-9]{32}\\z", options: .regularExpression) != nil,
          !jwt.isEmpty, jwt.utf8.count <= 768,
          jwt.range(of: "^[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+\\z",options:.regularExpression) != nil,
          (1...2).contains(servers.count), Set(servers.values).count == servers.count, let gateway = peers.first, let server = servers[gateway],
          let cert = SecCertificateCreateWithData(nil, client as CFData), let pub = SecCertificateCopyKey(cert),
          let point = SecKeyCopyExternalRepresentation(pub,nil) as Data?, point == device,
          SecCertificateCreateWithData(nil,ca as CFData) != nil else { throw WireError.profile }
    for (ip, der) in servers {
      var addr = in_addr()
      guard !ip.utf8.contains(0), inet_pton(AF_INET, ip, &addr) == 1,
            SecCertificateCreateWithData(nil,der as CFData) != nil else { throw WireError.profile }
    }
    // DTLS checks the pinned server certificate and its chain. Only the
    // gateway verifies the JWT. Neither secret enters providerConfiguration.
    return Profile(challenge: Data(SHA256.hash(data: device)), gateway: gateway,
      slot: slot, dual: false, ca: ca, client: client, server: server,
      location: peers.count == 1 ? nil : "direct", backups: peers.count == 1 ? nil : servers.filter { $0.key != gateway && peers.contains($0.key) })
  }
}

// Owned by one tunnel generation. Network changes may wake a pending
// retry, never the normal renewal deadline or an in-flight request.
final class RenewalConnectivity: @unchecked Sendable {
  private let lock = NSLock()
  private var online = true
  private var sleeper: Task<Void, Never>?

  func update(online next: Bool) {
    lock.lock()
    defer { lock.unlock() }
    if next && !online { sleeper?.cancel() }
    online = next
  }

  private func schedule(_ seconds: UInt64, remaining: UInt64) -> Task<Void, Never>? {
    lock.lock()
    defer { lock.unlock() }
    if seconds == 0 && online { return nil }
    let delay = online ? min(seconds, remaining) : remaining
    let timer = Task<Void, Never> { try? await Task.sleep(nanoseconds: delay * 1_000_000_000) }
    sleeper = timer
    return timer
  }

  func pause(_ seconds: UInt64, remaining: UInt64) async -> Bool {
    guard let timer = schedule(seconds, remaining: remaining) else { return false }
    await withTaskCancellationHandler(operation: { await timer.value }, onCancel: { timer.cancel() })
    return true
  }
}

enum ProductRenewal {
  enum Denied: Error { case access }
  static func delay(_ remaining: Int64, spread: Int64 = .random(in: 0...30)) -> UInt64 {
    UInt64(max(0, remaining - 285 + min(30, max(0, spread))))
  }
  static func retry(_ failures: Int, spread: UInt64 = .random(in: 0...3)) -> UInt64 {
    (5 << min(3, max(0, failures))) + min(3, spread)
  }
}

enum Identity {
  static func product() throws -> ProductProfile? {
    if SecItemCopyMatching(record("product") as CFDictionary, nil) == errSecItemNotFound { return nil }
    let value: ProductProfile = try load("product")
    return value
  }

  private static let productLock = NSLock()
  static func installProduct(_ item: ProductProfile, replacing previous: String? = nil) throws {
    productLock.lock()
    defer { productLock.unlock() }
    if let previous, try product()?.id != previous { throw WireError.busy }
    guard SecItemCopyMatching(record("current") as CFDictionary, nil) == errSecItemNotFound else { throw WireError.busy }
    var anchored = item
    anchored.installedAt = FreeEnd.now
    _ = try anchored.profile(point(key()), now: Int64(Date().timeIntervalSince1970))
    if let until = item.freeUntil {
      guard until >= item.expires, (0...86_400_000).contains(item.freeRemainingMs ?? 0) else {
        throw WireError.profile
      }
    }
    try save(anchored, as: "product")
  }

  static func productTicket(_ key: SecKey, _ peer: Profile) throws -> String {
    guard let item = try product() else { throw WireError.profile }
    let latest = try item.profile(point(key),now:Int64(Date().timeIntervalSince1970)).forPeer(peer.gateway)
    guard latest.slot == peer.slot, latest.ca == peer.ca, latest.server == peer.server else { throw WireError.profile }
    return item.jwt
  }

  static func renewProducts(_ connectivity: RenewalConnectivity) async {
    struct Renewal: Decodable {
      let id, jwt, profile: String
      let gateways: [String]?
      let freeUntil, freeRemainingMs, serverEpoch: Int64?
      let expires: Int64
      let client: Data
    }
    struct Reply: Decodable { let product: Renewal }
    var failures = 0
    while !Task.isCancelled {
      var budget: UInt64 = 40
      do {
        guard let old = try product() else { return }
        let remaining = old.remaining
        guard remaining > 0 else { return }
        if remaining > 285 {
          try await Task.sleep(nanoseconds: ProductRenewal.delay(remaining) * 1_000_000_000)
          continue
        }
        budget = UInt64(remaining)
        if await connectivity.pause(0, remaining: budget) { continue }
        try Task.checkCancellation()
        var body = try signed("FortisNet renewal v1\n" + old.id, key())
        body["id"] = old.id
        let data = try await DeviceExchange.post(JSONEncoder().encode(body), limit: 65536,
          url: URL(string:"https://account.fortisnet.io/v1/vpn/renew")!)
        let proof = try JSONDecoder().decode(Reply.self,from:data).product
        guard proof.profile == "local-v1", old.slot == 29 else { return }
        let next = ProductProfile(id: proof.id, expires: proof.expires, jwt: proof.jwt,
          slot: old.slot, client: proof.client, ca: old.ca, servers: old.servers, freeUntil: proof.freeUntil,
          freeRemainingMs: proof.freeRemainingMs, serverEpoch: proof.serverEpoch, gateways: proof.gateways ?? old.gateways)
        try Task.checkCancellation()
        guard try product()?.id == old.id else { continue }
        guard next.slot == old.slot, next.servers == old.servers,
              next.ca == old.ca, next.expires > old.expires else { return }
        try installProduct(next, replacing: old.id)
        #if os(iOS)
        // Native renewal may learn about a purchase while Flutter is asleep.
        if old.freeUntil != nil && next.freeUntil == nil {
          SessionAlerts.cancel(SessionAlert.allCases, delivered: true)
        }
        #endif
        failures = 0
      } catch is ProductRenewal.Denied {
        return
      } catch {
        if Task.isCancelled { return }
        let wait = ProductRenewal.retry(failures)
        failures = min(failures + 1, 3)
        _ = await connectivity.pause(wait, remaining: budget)
      }
    }
  }


  static let group = "C7Z98WBK8H.io.fortisnet.vpn.wire"
  private static let tag = Data("io.fortisnet.vpn.signing.v1".utf8)
  private static var query: [CFString: Any] {
    [kSecUseDataProtectionKeychain: true, kSecClass: kSecClassKey, kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
     kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrApplicationTag: tag,
     kSecAttrAccessGroup: group, kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
     kSecReturnRef: true]
  }

  static func key(create: Bool = false) throws -> SecKey {
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let item { return item as! SecKey }
    guard create, status == errSecItemNotFound,
          let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                                       .privateKeyUsage, nil) else { throw WireError.key }
    let attrs: [CFString: Any] = [
      kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
      kSecUseDataProtectionKeychain: true, kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
      kSecPrivateKeyAttrs: [kSecAttrApplicationTag: tag, kSecAttrIsPermanent: true,
                           kSecAttrAccessGroup: group, kSecAttrAccessControl: access] as [CFString: Any]]
    guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, nil) else { throw WireError.key }
    return key
  }

  static func point(_ key: SecKey) throws -> Data {
    guard let pub = SecKeyCopyPublicKey(key),
          let bytes = SecKeyCopyExternalRepresentation(pub, nil) as Data?,
          bytes.count == 65, bytes.first == 4 else { throw WireError.key }
    return bytes
  }

  private static func record(_ name: String) -> [CFString: Any] {
    [kSecUseDataProtectionKeychain: true, kSecClass: kSecClassGenericPassword, kSecAttrService: "io.fortisnet.vpn.v1",
     kSecAttrAccount: name, kSecAttrAccessGroup: group]
  }
  private static func save<T: Encodable>(_ item: T, as name: String) throws {
    let data = try JSONEncoder().encode(item)
    var q = record(name)
    q[kSecValueData] = data
    q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let result = SecItemAdd(q as CFDictionary, nil)
    if result == errSecDuplicateItem {
      guard SecItemUpdate(record(name) as CFDictionary, [kSecValueData: data] as CFDictionary) == errSecSuccess
      else { throw WireError.key }
    } else if result != errSecSuccess { throw WireError.key }
  }
  private static func load<T: Decodable>(_ name: String) throws -> T {
    var q = record(name)
    q[kSecReturnData] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data
    else { throw WireError.profile }
    return try JSONDecoder().decode(T.self, from: data)
  }

  // The VPN manager must be removed first. Each step can be retried after a partial failure.
  static func forget(delete: ([CFString: Any]) -> OSStatus = { SecItemDelete($0 as CFDictionary) }) throws {
    var signingKey = query
    signingKey.removeValue(forKey: kSecReturnRef)
    for target in [record("current"), record("pending"), record("product"), record("account"), signingKey] {
      let status = delete(target)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw WireError.key }
    }
  }

  // Same DER as the registration proof. Reading diagnostics never creates a key.
  static func devicePublicKey() throws -> String {
    try P256.Signing.PublicKey(x963Representation: point(key(create: false)))
      .derRepresentation.base64EncodedString()
  }

  private static func signed(_ message: String, _ key: SecKey) throws -> [String: String] {
    let device = try P256.Signing.PublicKey(x963Representation: point(key)).derRepresentation
    guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256,
                                               Data(message.utf8) as CFData, nil) else { throw WireError.key }
    return ["device": device.base64EncodedString(), "proof": (signature as Data).base64EncodedString()]
  }

  static func accountProof(_ challenge: String) throws -> [String: String] {
    guard challenge.utf8.count == 43,
          challenge.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil else { throw WireError.key }
    var result = try signed("FortisNet device v1\n" + challenge, key(create: true))
    if let installed: Installed = try? load("current") {
      // Never reattach an expired profile. Once renewal is due, prove the
      // device key alone and retain the old signed successor for rotation.
      let profile = try installed.signed.authenticatedBody(installed.invitation)
      if let due = profile.renewAfter, Date().timeIntervalSince1970 >= Double(due) { return result }
      result["installed"] = String(decoding: try JSONEncoder().encode(installed.signed), as: UTF8.self)
    }
    return result
  }

  static func activateAccount() throws {
    try save(point(key()), as: "account")
  }

  static func hasAccount(_ key: SecKey) throws -> Bool {
    if try product() != nil { return true }
    guard let registered: Data = try? load("account") else { return false }
    return registered == (try point(key))
  }

  static func lease(_ key: SecKey, _ gateway: String, primary: String? = nil) async throws -> String {
    guard try hasAccount(key) else {
      if primary != nil { throw WireError.profile }
      return ""
    }
    let nonce = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    let stamp = Int(Date().timeIntervalSince1970)
    let message = primary.map { "FortisWire lease v2\n\($0)\n\(gateway)\n\(stamp)\n\(nonce)" }
      ?? "FortisWire lease v1\n\(gateway)\n\(stamp)\n\(nonce)"
    var body: [String: Any] = try signed(message, key)
    body["gateway"] = primary ?? gateway
    if primary != nil { body["standby"] = gateway }
    body["nonce"] = nonce
    body["stamp"] = stamp
    let response = try await DeviceExchange.post(JSONSerialization.data(withJSONObject: body), limit: 1024,
                                       url: URL(string: "https://vpn.fortisnet.io/api/lease")!)
    return try leaseTicket(response)
  }

  // One-shot Network Extension start options only. The gateway still verifies
  // both signatures and the certificate. Never persist the ticket in preferences.
  static func startOptions(_ ticket: String, _ id: String, _ gateway: String) -> [String: NSObject]? {
    guard !ticket.isEmpty, !id.hasPrefix("direct-") else { return nil }
    return ["admission": ticket as NSString, "profile": id as NSString, "gateway": gateway as NSString]
  }

  static func startTicket(_ options: [String: NSObject]?, _ id: String, _ gateway: String?) -> String? {
    guard !id.hasPrefix("direct-"), let gateway,
          options?["profile"] as? String == id, options?["gateway"] as? String == gateway,
          let token = options?["admission"] as? String, token.utf8.count <= 768 else { return nil }
    return try? leaseTicket(JSONSerialization.data(withJSONObject: ["admission": token]))
  }

  static func leaseTicket(_ response: Data) throws -> String {
    guard let body = try JSONSerialization.jsonObject(with: response) as? [String: Any] else { throw WireError.profile }
    guard let field = body["admission"] else { return "" }
    guard let token = field as? String, token.utf8.count <= 768,
          token.range(of: "^[A-Za-z0-9_-]+[.][A-Za-z0-9_-]+[.][A-Za-z0-9_-]+\\z",
                      options: .regularExpression) != nil else { throw WireError.profile }
    return token
  }

  static func matchesIssuer(_ pin: String) throws -> Bool {
    let stored: Installed = try load("current")
    return stored.invitation.issuer == Data(base64Encoded: pin)
  }

  static func enroll(_ text: String, pin: String? = nil, expectedGateway: String? = nil) async throws {
    guard text.utf8.count <= 1024, try !hasCurrent() else { throw WireError.profile }
    let invite: Invitation
    if let pin {
      guard text.isEmpty, let trusted = Data(base64Encoded: pin), trusted.count == 91 else {
        throw WireError.profile
      }
      let device = try P256.Signing.PublicKey(x963Representation: point(key(create: true))).derRepresentation
      let response = try await DeviceExchange.post(JSONEncoder().encode(["device": device]), limit: 1024)
      invite = try JSONDecoder().decode(Invitation.self, from: response)
      guard invite.issuer == trusted else { throw WireError.profile }
    } else {
      invite = try JSONDecoder().decode(Invitation.self, from: Data(text.utf8))
    }
    try DeviceExchange.check(invite)
    let signer = try key(create: true)
    let installed = try await DeviceExchange.fetch(invite, signer)
    if let expectedGateway {
      let profile = try installed.signed.verified(invite, device: point(signer))
      _ = try profile.forPeer(expectedGateway)
    }
    guard try !hasCurrent() else { throw WireError.busy }
    let result = SecItemDelete(record("pending") as CFDictionary)
    guard result == errSecSuccess || result == errSecItemNotFound else { throw WireError.key }
    try save(installed, as: "current")
  }

  // Replay the installed invitation with a new proof of possession. The issuer
  // may add signed backup pins without rotating the certificate or the slot.
  static func refreshPool(pin: String) async throws -> Bool {
    guard try product() == nil else { return false }
    let old: Installed = try load("current")
    guard old.invitation.issuer == Data(base64Encoded: pin), old.invitation.host != nil else { return false }
    let signer = try key()
    guard try hasAccount(signer) else { return false }
    let device = try point(signer)
    let before = try old.signed.verified(old.invitation, device: device)
    guard before.backups == nil, try DeviceExchange.next(old, before, now: Date()) == nil else { return false }
    let updated = try await DeviceExchange.fetch(old.invitation, signer)
    let after = try updated.signed.verified(old.invitation, device: device)
    guard after.backups != nil else { return false }
    try DeviceExchange.checkPoolUpdate(before, after)
    let current: Installed = try load("current")
    guard current.signed.id == old.signed.id, try product() == nil,
          try point(key()) == device, try hasAccount(signer) else { throw WireError.busy }
    try save(Installed(invitation: old.invitation, signed: updated.signed,
                       originalID: old.configurationID), as: "current")
    return true
  }

  static func recoverAccount(pin: String) async throws -> Bool {
    guard try product() == nil else { throw WireError.busy }
    let old: Installed = try load("current")
    let signer = try key()
    let device = try point(signer)
    let registered: Data = try load("account")
    guard registered == device else { throw WireError.key }
    let before = try old.signed.authenticatedBody(old.invitation)
    guard let due = before.renewAfter, Date().timeIntervalSince1970 >= Double(due) else { return false }
    let invite = try DeviceExchange.recoveryInvitation(old, pin, device, now: Date())
    let fresh = try await DeviceExchange.fetch(invite, signer)
    let current: Installed = try load("current")
    guard current.signed.id == old.signed.id, try point(key()) == device else { throw WireError.busy }
    guard try product() == nil, try hasAccount(signer) else { throw WireError.busy }
    try save(DeviceExchange.checkedReplacement(old, before, fresh, device), as: "current")
    return true
  }

  static func renewal(_ id: String) throws -> (Installed, Invitation, SecKey)? {
    if id.hasPrefix("direct-") { return nil }
    let stored: Installed = try load("current")
    guard stored.configurationID == id else { throw WireError.profile }
    guard stored.invitation.host != nil else { return nil }
    let signer = try key()
    let profile = try stored.signed.verified(stored.invitation, device: point(signer))
    guard let invite = try DeviceExchange.next(stored, profile, now: Date()) else { return nil }
    return (stored, invite, signer)
  }

  static func replace(_ old: Installed, with updated: Installed) throws {
    let stored: Installed = try load("current")
    guard stored.signed.id == old.signed.id else { throw WireError.busy }
    let device = try point(key())
    try save(DeviceExchange.rotation(old, updated, device), as: "current")
  }

  static func request(_ text: String) throws -> String {
    guard text.utf8.count <= 1024 else { throw WireError.profile }
    let invite = try JSONDecoder().decode(Invitation.self, from: Data(text.utf8))
    guard invite.host == nil, invite.slot == nil, invite.challenge.count == 32 else { throw WireError.profile }
    _ = try P256.Signing.PublicKey(derRepresentation: invite.issuer)
    let response = try proof(invite, key: key(create: true))
    try save(invite, as: "pending")
    return String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
  }

  static func proof(_ invite: Invitation, key: SecKey) throws -> Proof {
    let device = try P256.Signing.PublicKey(x963Representation: point(key)).derRepresentation
    let transcript = Data("FortisWire enrollment v1\n".utf8) + invite.challenge + device
    guard let proof = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, transcript as CFData, nil)
    else { throw WireError.key }
    return Proof(device: device, proof: proof as Data)
  }

  static func install(_ text: String) throws {
    guard text.utf8.count <= 65536 else { throw WireError.profile }
    let invite: Invitation = try load("pending")
    let signed = try JSONDecoder().decode(SignedProfile.self, from: Data(text.utf8))
    _ = try signed.verified(invite, device: point(key()))
    guard SecItemDelete(record("pending") as CFDictionary) == errSecSuccess else { throw WireError.key }
    try save(Installed(invitation: invite, signed: signed), as: "current")
  }

  // Distinguish first launch from a locked, expired or corrupt identity.
  static func hasCurrent() throws -> Bool {
    if try product() != nil { _ = try current(); return true }
    let status = SecItemCopyMatching(record("current") as CFDictionary, nil)
    if status == errSecItemNotFound { return false }
    guard status == errSecSuccess else { throw WireError.key }
    _ = try current()
    return true
  }

  static func current() throws -> (Profile, SecKey, String) {
    if let item = try product() {
      let signer = try key()
      let profile = try item.profile(point(signer),now:Int64(Date().timeIntervalSince1970))
      return (profile,signer,"direct-" + profile.challenge.base64EncodedString() + "-"+String(profile.slot))
    }
    let installed: Installed = try load("current")
    let signer = try key()
    let profile = try installed.signed.verified(installed.invitation, device: point(signer))
    return (profile, signer, installed.configurationID)
  }
}

// Never follow redirects or accept an enrollment URL supplied by an invitation.
// Process-local, bounded metadata. The extension and host have separate
// instances. Neither the request nor its response body enters this buffer.
final class ExchangeLog: @unchecked Sendable {
  static let shared = ExchangeLog()
  static let updated = Notification.Name("FortisExchangeUpdated")
  private let lock = NSLock()
  private var pending = [[Int]]()

  // The extension channel carries only fixed field-presence bits. Never
  // forward keys from the wire or any actual header or JSON values.
  static func fieldMask(_ data: Data?) -> Int {
    guard let data, !data.isEmpty, data.count <= 65536,
          let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return 0 }
    // Keep this order in sync with HttpPreview.nativeBody.
    let keys = ["device", "proof", "challenge", "slot", "gateway", "standby", "nonce",
                "stamp", "id", "product", "ticket", "signature", "profile", "nodes"]
    var mask = 0
    var known = 0
    for (index, key) in keys.enumerated() where object[key] != nil {
      mask |= 1 << index
      known += 1
    }
    if known < object.count { mask |= 1 << keys.count }
    return mask
  }

  func record(_ route: Int, _ status: Int, _ start: UInt64, _ complete: Bool,
              startedAt: Date, request: URLRequest, responseJSON: Bool, reply: Data?) {
    let elapsed = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    let flags = [request.value(forHTTPHeaderField: "Content-Type") == "application/json",
                 request.value(forHTTPHeaderField: "X-Fortis-App") != nil,
                 request.value(forHTTPHeaderField: "X-Fortis-Platform") != nil,
                 responseJSON]
    var headers = 0
    for (index, present) in flags.enumerated() where present { headers |= 1 << index }
    let preview = [headers, Self.fieldMask(request.httpBody), Self.fieldMask(reply)]
    lock.lock()
    if pending.count >= 32 { pending.removeFirst() }
    // Delivery to the app can be delayed. Send the original wall time
    // separately from monotonic duration. A missing body has unknown size.
    let timing = [Int(startedAt.timeIntervalSince1970 * 1000), reply?.count ?? -1]
    pending.append([route, status, elapsed, complete ? 1 : 0] + preview + timing)
    lock.unlock()
    NotificationCenter.default.post(name: Self.updated, object: nil)
  }

  func drain() -> [[Int]] {
    lock.lock()
    defer { lock.unlock() }
    let events = pending
    pending.removeAll(keepingCapacity: true)
    return events
  }
}

final class DeviceExchange: NSObject, URLSessionTaskDelegate {
  static let endpoint = URL(string: "https://vpn.fortisnet.io/api/enroll")!

  // The packet extension can renew when Flutter is not running. Both targets
  // carry the release version and build in their own Info.plist.
  static func apiRequest(_ url: URL) -> URLRequest {
    var request = URLRequest(url: url)
    let bundle = Bundle.main
    let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    let release = version.flatMap { name in build.map { name + "+" + $0 } }
    request.setValue(release ?? "unknown", forHTTPHeaderField: "X-Fortis-App")
    #if os(macOS)
    request.setValue("macos", forHTTPHeaderField: "X-Fortis-Platform")
    #else
    request.setValue("ios", forHTTPHeaderField: "X-Fortis-Platform")
    #endif
    return request
  }

  func urlSession(_ session: URLSession, task: URLSessionTask,
                  willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                  completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }

  struct Request: Codable {
    let slot: Int
    let challenge: Data
    let device: Data
    let proof: Data
  }

  static func check(_ invite: Invitation) throws {
    guard invite.host == endpoint.host, let slot = invite.slot, (1...32).contains(slot),
          invite.challenge.count == 32 else { throw WireError.profile }
    _ = try P256.Signing.PublicKey(derRepresentation: invite.issuer)
  }

  static func payload(_ invite: Invitation, _ key: SecKey) throws -> Data {
    try check(invite)
    let proof = try Identity.proof(invite, key: key)
    return try JSONEncoder().encode(Request(slot: invite.slot!, challenge: invite.challenge,
                                            device: proof.device, proof: proof.proof))
  }

  static func validated(_ data: Data, _ invite: Invitation, _ device: Data) throws -> Installed {
    try check(invite)
    guard data.count <= 65536 else { throw WireError.profile }
    let signed = try JSONDecoder().decode(SignedProfile.self, from: data)
    let profile = try signed.verified(invite, device: device)
    guard profile.slot == invite.slot, profile.nextChallenge?.count == 32,
          profile.nextChallenge != invite.challenge, profile.renewAfter != nil else { throw WireError.profile }
    return Installed(invitation: invite, signed: signed)
  }

  static func checkPoolUpdate(_ before: Profile, _ after: Profile) throws {
    guard before.backups == nil, after.backups?.isEmpty == false,
          before.challenge == after.challenge, before.nextChallenge == after.nextChallenge,
          before.renewAfter == after.renewAfter, before.slot == after.slot,
          before.ca == after.ca, before.client == after.client, before.dual == after.dual,
          before.server == after.server, before.gateway == after.gateway else { throw WireError.profile }
  }

  static func next(_ stored: Installed, _ profile: Profile, now: Date) throws -> Invitation? {
    guard let due = profile.renewAfter, let challenge = profile.nextChallenge,
          challenge.count == 32, challenge != stored.invitation.challenge else { throw WireError.profile }
    guard now.timeIntervalSince1970 >= Double(due) else { return nil }
    return Invitation(challenge: challenge, issuer: stored.invitation.issuer,
                      host: stored.invitation.host, slot: profile.slot)
  }

  static func recoveryInvitation(_ old: Installed, _ pin: String, _ device: Data, now: Date) throws -> Invitation {
    let invite = old.invitation
    try check(invite)
    guard invite.issuer == Data(base64Encoded: pin) else { throw WireError.profile }
    let profile = try old.signed.authenticatedBody(invite)
    guard profile.challenge == invite.challenge, profile.slot == invite.slot,
          let leaf = SecCertificateCreateWithData(nil, profile.client as CFData),
          let key = SecCertificateCopyKey(leaf),
          SecKeyCopyExternalRepresentation(key,nil) as Data? == device,
          let next = try next(old,profile,now:now) else { throw WireError.profile }
    return next
  }

  static func rotation(_ old: Installed, _ new: Installed, _ device: Data) throws -> Installed {
    let before = try old.signed.verified(old.invitation, device: device)
    return try checkedReplacement(old, before, new, device)
  }

  fileprivate static func checkedReplacement(_ old: Installed, _ before: Profile, _ new: Installed, _ device: Data) throws -> Installed {
    let after = try new.signed.verified(new.invitation, device: device)
    guard old.invitation.issuer == new.invitation.issuer, old.invitation.host == new.invitation.host,
          before.nextChallenge == after.challenge, before.client != after.client,
          before.ca == after.ca, before.server == after.server, before.slot == after.slot,
          before.dual == after.dual, before.gateway == after.gateway,
          before.backups == after.backups, before.location == after.location,
          let due = after.renewAfter, let prior = before.renewAfter, due > prior else { throw WireError.profile }
    return Installed(invitation: new.invitation, signed: new.signed, originalID: old.configurationID)
  }

  static func fetch(_ invite: Invitation, _ key: SecKey) async throws -> Installed {
    let data = try await post(payload(invite, key), limit: 65536)
    return try validated(data, invite, Identity.point(key))
  }

  static func post(_ body: Data, limit: Int, url: URL = endpoint) async throws -> Data {
    var request = apiRequest(url)
    request.httpMethod = "POST"
    request.httpBody = body
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    if url.path == "/v1/vpn/renew" { config.waitsForConnectivity = true }
    config.timeoutIntervalForRequest = url == endpoint ? 50 : 10
    config.timeoutIntervalForResource = url == endpoint ? 55 : 12
    let session = URLSession(configuration: config, delegate: DeviceExchange(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let startedAt = Date()
    let start = DispatchTime.now().uptimeNanoseconds
    var status = 0
    var complete = false
    let route = url == endpoint ? 1 : (url.path == "/v1/vpn/renew" ? 4 : 2)
    var responseJSON = false
    var data = Data()
    defer { ExchangeLog.shared.record(route, status, start, complete, startedAt: startedAt, request: request,
                                      responseJSON: responseJSON, reply: complete ? data : nil) }
    let (bytes, response) = try await session.bytes(for: request)
    status = (response as? HTTPURLResponse)?.statusCode ?? 0
    responseJSON = (response as? HTTPURLResponse)?.mimeType == "application/json"
    if url.path == "/v1/vpn/renew" && (status == 401 || status == 403) {
      throw ProductRenewal.Denied.access
    }
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
          http.url == url, http.mimeType == "application/json" else { throw WireError.transport }
    for try await byte in bytes {
      guard data.count < limit else { throw WireError.profile }
      data.append(byte)
    }
    complete = true
    return data
  }
}

// Process totals only. The host sums its sample with the packet provider's
// sample before returning to Flutter. No process enumeration or extra polling.
enum ProcessReading {
  static func fields() -> String {
    var usage = rusage()
    var vm = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.stride)
    let capacity = Int(count)
    let result = withUnsafeMutablePointer(to: &vm) {
      $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS, vm.phys_footprint > 0, getrusage(RUSAGE_SELF, &usage) == 0 else { return "" }
    let seconds = Int64(usage.ru_utime.tv_sec) + Int64(usage.ru_stime.tv_sec)
    let micros = seconds * 1_000_000 + Int64(usage.ru_utime.tv_usec) + Int64(usage.ru_stime.tv_usec)
    return " \(micros) \(vm.phys_footprint)"
  }
}
