import Foundation
import Security

func run(_ args: [String]) throws {
  let proc = Process()
  proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  proc.arguments = ["python3", CommandLine.arguments[1]] + args
  try proc.run()
  proc.waitUntilExit()
  precondition(proc.terminationStatus == 0)
}
func decode<T: Decodable>(_ name: String) throws -> T {
  try JSONDecoder().decode(T.self, from: Data(contentsOf: URL(fileURLWithPath: name)))
}
func rejected(_ body: () throws -> Void) {
  do { try body(); fatalError("invalid profile accepted") } catch {}
}
func test() throws {
  let legacy = try Identity.leaseTicket(Data("{}".utf8))
  let ticket = try Identity.leaseTicket(Data(#"{"admission":"abc.e_f.g-h"}"#.utf8))
  precondition(legacy.isEmpty && ticket == "abc.e_f.g-h")
  let options = Identity.startOptions(ticket, "a", "gateway")
  precondition(Identity.startTicket(options, "a", "gateway") == ticket)
  precondition(Identity.startTicket(options, "b", "gateway") == nil)
  precondition(Identity.startTicket(options, "a", "other") == nil)
  precondition(Identity.startOptions(ticket, "direct-a", "gateway") == nil)
  precondition(Identity.startTicket(Identity.startOptions("invalid", "a", "gateway"), "a", "gateway") == nil)
  for value in ["", "a.b", "a.b.c.d", "a.b.c\n", String(repeating: "a", count: 768) + ".b.c"] {
    rejected { _ = try Identity.leaseTicket(JSONSerialization.data(withJSONObject: ["admission": value])) }
  }
  rejected { _ = try Identity.leaseTicket(Data(#"{"admission":null}"#.utf8)) }
  let log = ExchangeLog()
  let request = DeviceExchange.apiRequest(URL(string: "https://example.invalid/test")!)
  for code in 200...240 {
    log.record(1, code, DispatchTime.now().uptimeNanoseconds, true,
               startedAt: Date(timeIntervalSince1970: 100), request: request,
               responseJSON: true, reply: Data("{}".utf8))
  }
  let recorded = log.drain()
  precondition(recorded.count == 32 && recorded.first?[1] == 209 && recorded.last?[1] == 240)
  precondition(recorded.allSatisfy { $0.count == 9 && $0[4] == 14 && $0[7] == 100000 && $0[8] == 2 })
  precondition(log.drain().isEmpty)
  let failure = TunnelStartFailure.leaseFailed as NSError
  precondition(failure.domain == TunnelStartFailure.errorDomain && failure.code == 1)
  let attrs = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256] as CFDictionary
  guard let key = SecKeyCreateRandomKey(attrs, nil) else { throw WireError.key }
  try run(["invite"])
  let invite: Invitation = try decode("invite.json")
  let device = try Identity.point(key)
  let proof = try Identity.proof(invite, key: key)
  let data = try invite.host == nil ? JSONEncoder().encode(proof) : DeviceExchange.payload(invite, key)
  try data.write(to: URL(fileURLWithPath: "proof.json"))
  try run(["issue", "--gateway", "127.0.0.1", "--dual"])
  let signed: SignedProfile = try decode("profile.json")
  let profile = try signed.verified(invite, device: device)
  if FileManager.default.fileExists(atPath: "revocation-id") {
    let expected = try String(contentsOfFile: "revocation-id", encoding: .utf8)
    precondition(profile.revocationID == expected && !profile.dual)
  }
  rejected { _ = try signed.verified(invite, device: Data()) }
  rejected { _ = try signed.verified(Invitation(challenge: Data(repeating: 0, count: 32), issuer: invite.issuer), device: device) }
  rejected { _ = try SignedProfile(body: signed.body + Data([0]), signature: signed.signature).verified(invite, device: device) }
  // CA-signed certificates with a different DNS identity must fail at enrollment.
  for name in ["outsider.pem", "alternate.pem"] {
    let pem = try String(contentsOfFile: name, encoding: .utf8)
    let der = Data(base64Encoded: pem.split(separator: "\n").dropFirst().dropLast().joined())!
    let wrong = Profile(challenge: profile.challenge, gateway: profile.gateway,
      slot: profile.slot, dual: profile.dual, ca: profile.ca, client: profile.client, server: der)
    rejected { try wrong.validate(device: device, invitation: invite) }
  }
  var deleted: [String] = []
  try Identity.forget { query in
    precondition(query[kSecAttrAccessGroup] as? String == Identity.group)
    precondition(query[kSecReturnRef] == nil)
    if let account = query[kSecAttrAccount] as? String {
      precondition(query[kSecAttrService] as? String == "io.fortisnet.vpn.v1")
      deleted.append(account)
      return errSecItemNotFound
    }
    precondition(query[kSecAttrApplicationTag] as? Data == Data("io.fortisnet.vpn.signing.v1".utf8))
    deleted.append("key")
    return errSecSuccess
  }
  precondition(deleted == ["current", "pending", "product", "account", "key"])
  let standbyDER = try Data(contentsOf: URL(fileURLWithPath: "standby.der"))
  let direct = ProductProfile(id: String(repeating:"a",count:32), expires: 1800003600,
    jwt: "abc.def.ghi", slot: 29, client: profile.client, ca: profile.ca,
    servers: ["192.0.2.1":profile.server, "192.0.2.2":standbyDER])
  let route = try direct.profile(device,now:1800000000)
  precondition(route.port == 41230 && route.address == "192.0.2.30")
  let standby = try route.forPeer("192.0.2.2")
  precondition(standby.slot == route.slot && standby.gateway != route.gateway)
  rejected { _ = try route.forPeer("192.0.2.3") }
  let duplicate = ProductProfile(id: direct.id, expires: direct.expires, jwt: direct.jwt, slot: direct.slot,
    client: direct.client, ca: direct.ca, servers: ["192.0.2.1":profile.server, "192.0.2.2":profile.server])
  rejected { _ = try duplicate.profile(device,now:1800000000) }
  rejected { _ = try direct.profile(device,now:1800003600) }
  rejected { _ = try direct.profile(device,now:1799999994) }
  rejected { _ = try direct.profile(Data(),now:1800000000) }
  rejected { try Identity.forget { _ in errSecInteractionNotAllowed } }
  var current = profile
  var single = profile
  single.backups = nil
  single.location = nil
  var expanded = single
  expanded.backups = ["192.0.2.2": standby.server]
  expanded.location = "London"
  try DeviceExchange.checkPoolUpdate(single, expanded)
  rejected { try DeviceExchange.checkPoolUpdate(single, single) }
  expanded.nextChallenge = Data([0])
  rejected { try DeviceExchange.checkPoolUpdate(single, expanded) }
  if invite.host != nil {
    let old = try DeviceExchange.validated(Data(contentsOf: URL(fileURLWithPath: "profile.json")), invite, device)
    var bad = invite
    bad.host = "untrusted.example"
    rejected { _ = try DeviceExchange.payload(bad, key) }
    let due = Date(timeIntervalSince1970: Double(profile.renewAfter!))
    let early = try DeviceExchange.next(old, profile, now: due.addingTimeInterval(-1))
    precondition(early == nil)
    let next = try DeviceExchange.next(old, profile, now: due)!
    let pin = invite.issuer.base64EncodedString()
    let later = due.addingTimeInterval(86400 * 40)
    rejected { _ = try DeviceExchange.recoveryInvitation(old, pin, device, now: Date()) }
    rejected { _ = try DeviceExchange.recoveryInvitation(old, "bad", device, now: later) }
    rejected { _ = try DeviceExchange.recoveryInvitation(old, pin, Data(), now: later) }
    let recovery = try DeviceExchange.recoveryInvitation(old, pin, device, now: later)
    precondition(recovery.challenge == next.challenge && recovery.slot == next.slot)
    try DeviceExchange.payload(next, key).write(to: URL(fileURLWithPath: "proof.json"))
    try run(["renew"])
    let bytes = try Data(contentsOf: URL(fileURLWithPath: "profile.json"))
    rejected { _ = try DeviceExchange.validated(bytes, invite, device) }
    let updated = try DeviceExchange.validated(bytes, next, device)
    let rotated = try DeviceExchange.rotation(old, updated, device)
    precondition(rotated.configurationID == old.configurationID)
    current = try rotated.signed.verified(next, device: device)
    let expected = try String(contentsOfFile: "revocation-id", encoding: .utf8)
    precondition(current.revocationID == expected && current.client != profile.client)
    print("Device proof, renewal boundary, replacement pin and stable VPN configuration passed")
  }
  let dir = try current.credentials()
  defer { try? FileManager.default.removeItem(at: dir) }
  precondition(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("client.key").path))
  testWire(key, dir.path, 0)
  testWire(key, dir.path, 1)
  rejected { _ = try current.forPeer("192.0.2.10") }
  if invite.host != nil {
    let address = "138.68.172.190"
    let peer = try current.forPeer(address)
    precondition(peer.server != current.server && peer.client == current.client && peer.slot == current.slot)
    let alternate = try peer.credentials()
    defer { try? FileManager.default.removeItem(at: alternate) }
    // Separate credentials let both gateways serve the same device concurrently.
    let files = FileManager.default
    try files.createDirectory(atPath: "second", withIntermediateDirectories: false)
    for (source, dest) in [("backups/\(address).pem", "server.pem"), ("outsider.key", "server.key"),
                           ("ca.pem", "ca.pem")] {
      try files.copyItem(atPath: source, toPath: "second/" + dest)
    }
    testHandoff(key, dir.path, alternate.path)
  }
}

do { try test() } catch { print("Apple integration failed", error); exit(1) }
