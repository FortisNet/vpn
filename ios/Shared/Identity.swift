import Foundation
import CryptoKit
import Security
import Darwin

enum WireError: Error { case profile, key, transport, busy, stopped }

struct Invitation: Codable {
  let challenge: Data
  let issuer: Data
}

struct Proof: Codable {
  let device: Data
  let proof: Data
}

struct Profile: Codable {
  let challenge: Data
  let gateway: String
  let slot: Int
  let dual: Bool
  let ca: Data
  let client: Data
  let server: Data

  var revocationID: String {
    let digest = SHA256.hash(data: client).map { String(format: "%02x", $0) }.joined()
    return "\(slot) \(digest)"
  }

  var port: Int32 { 41201 + Int32(slot) }
  var address: String { "192.0.2.\(slot == 1 ? 1 : slot + 1)" }
  var address6: String { "fd46:5700:\(String(slot, radix: 16))::1" }

  func validate(device: Data, invitation: Invitation) throws {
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

  func verified(_ invite: Invitation, device: Data) throws -> Profile {
    let issuer = try P256.Signing.PublicKey(derRepresentation: invite.issuer)
    let sig = try P256.Signing.ECDSASignature(derRepresentation: signature)
    guard body.count <= 49152, issuer.isValidSignature(sig,
      for: Data("FortisWire iOS profile v1\n".utf8) + body) else { throw WireError.profile }
    let profile = try JSONDecoder().decode(Profile.self, from: body)
    try profile.validate(device: device, invitation: invite)
    return profile
  }
}

struct Installed: Codable {
  let invitation: Invitation
  let signed: SignedProfile
}

enum Identity {
  static let group = "C7Z98WBK8H.io.fortisnet.vpn.wire"
  private static let tag = Data("io.fortisnet.vpn.signing.v1".utf8)
  private static var query: [CFString: Any] {
    [kSecClass: kSecClassKey, kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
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
      kSecAttrTokenID: kSecAttrTokenIDSecureEnclave,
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
    [kSecClass: kSecClassGenericPassword, kSecAttrService: "io.fortisnet.vpn.v1",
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
    for target in [record("current"), record("pending"), signingKey] {
      let status = delete(target)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw WireError.key }
    }
  }

  static func request(_ text: String) throws -> String {
    guard text.utf8.count <= 1024 else { throw WireError.profile }
    let invite = try JSONDecoder().decode(Invitation.self, from: Data(text.utf8))
    guard invite.challenge.count == 32 else { throw WireError.profile }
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
    let status = SecItemCopyMatching(record("current") as CFDictionary, nil)
    if status == errSecItemNotFound { return false }
    guard status == errSecSuccess else { throw WireError.key }
    _ = try current()
    return true
  }

  static func current() throws -> (Profile, SecKey, String) {
    let installed: Installed = try load("current")
    let signer = try key()
    let profile = try installed.signed.verified(installed.invitation, device: point(signer))
    return (profile, signer, installed.signed.id)
  }
}
