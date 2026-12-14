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
  let attrs = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256] as CFDictionary
  guard let key = SecKeyCreateRandomKey(attrs, nil) else { throw WireError.key }
  try run(["invite"])
  let invite: Invitation = try decode("invite.json")
  let device = try Identity.point(key)
  let proof = try Identity.proof(invite, key: key)
  try JSONEncoder().encode(proof).write(to: URL(fileURLWithPath: "proof.json"))
  try run(["issue", "--gateway", "127.0.0.1", "--dual"])
  let signed: SignedProfile = try decode("profile.json")
  let profile = try signed.verified(invite, device: device)
  rejected { _ = try signed.verified(invite, device: Data()) }
  rejected { _ = try signed.verified(Invitation(challenge: Data(repeating: 0, count: 32), issuer: invite.issuer), device: device) }
  rejected { _ = try SignedProfile(body: signed.body + Data([0]), signature: signed.signature).verified(invite, device: device) }
  let dir = try profile.credentials()
  defer { try? FileManager.default.removeItem(at: dir) }
  precondition(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("client.key").path))
  testWire(key, dir.path, 0)
  testWire(key, dir.path, 1)
}

do { try test() } catch { print("Apple integration failed", error); exit(1) }
