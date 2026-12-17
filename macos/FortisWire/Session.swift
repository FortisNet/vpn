import Foundation
import CryptoKit
import Security
import Darwin

enum SessionError: Error { case keychain, enrollment, wrongGateway, handshake, probe, closed, refresh }

// The test client never installs a route. Only this datagram pair feeds FWTransfer.
struct Pair {
  let app: Int32
  let worker: Int32
  init(_ type: Int32) throws {
    var fds: [Int32] = [-1, -1]
    guard socketpair(AF_UNIX, type, 0, &fds) == 0 else { throw SessionError.handshake }
    app = fds[0]
    worker = fds[1]
    guard fcntl(worker, F_SETFL, O_NONBLOCK) == 0 else {
      close(app); close(worker); throw SessionError.handshake
    }
  }
}

func deviceKey(ephemeral: Bool) throws -> SecKey {
  let tag = Data("io.fortisnet.vpn.mac.test.v1".utf8)
  if !ephemeral {
    let query: [CFString: Any] = [kSecClass:kSecClassKey, kSecAttrKeyType:kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeyClass:kSecAttrKeyClassPrivate, kSecAttrApplicationTag:tag,kSecReturnRef:true]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let item { return item as! SecKey }
    guard status == errSecItemNotFound else { throw SessionError.keychain }
  }
  var config: [CFString:Any] = [kSecAttrKeyType:kSecAttrKeyTypeECSECPrimeRandom,kSecAttrKeySizeInBits:256]
  if !ephemeral {
    config[kSecPrivateKeyAttrs] = [kSecAttrIsPermanent:true,kSecAttrApplicationTag:tag,
                                  kSecAttrIsExtractable:false] as [CFString:Any]
  }
  guard let key = SecKeyCreateRandomKey(config as CFDictionary,nil) else {throw SessionError.keychain}
  return key
}

func enroll(_ key: SecKey, gateway: String) async throws -> Profile {
  let point = try Identity.point(key)
  let device = try P256.Signing.PublicKey(x963Representation: point).derRepresentation
  let data = try await DeviceExchange.post(JSONEncoder().encode(["device": device]), limit:1024)
  let invite = try JSONDecoder().decode(Invitation.self,from:data)
  guard invite.issuer == Data(base64Encoded:issuerPin) else {throw SessionError.enrollment}
  let installed = try await DeviceExchange.fetch(invite,key)
  let profile = try installed.signed.verified(invite,device:point)
  guard profile.gateway == gateway, !profile.dual else {throw SessionError.wrongGateway}
  if let next = try DeviceExchange.next(installed,profile,now:Date()) {
    let replacement = try await DeviceExchange.fetch(next,key)
    _ = try DeviceExchange.rotation(installed,replacement,point)
    return try replacement.signed.verified(next,device:point)
  }
  return profile
}

func emit(_ s: String) {
  FileHandle.standardOutput.write(Data((s + "\n").utf8))
}

func runSession(_ key: SecKey, _ profile: Profile, once: Bool) throws {
  let dir = try profile.credentials()
  let ctl = try Pair(SOCK_STREAM)
  let packets = try Pair(SOCK_DGRAM)
  let group = DispatchGroup()
  DispatchQueue.global().async(group:group) {
    defer {
      close(ctl.worker); close(packets.worker)
      try? FileManager.default.removeItem(at:dir)
    }
    FWTransfer(packets.worker, ctl.worker, dir.path, profile.gateway, profile.port, false, key, nil)
  }
  defer {
    var stop: UInt8 = 88
    _ = write(ctl.app,&stop,1)
    _ = group.wait(timeout: .now()+2)
    close(ctl.app); close(packets.app)
  }
  func byte(_ timeout: Int32) throws -> UInt8 {
    var p = pollfd(fd:ctl.app,events:Int16(POLLIN),revents:0)
    var b:UInt8 = 0
    guard poll(&p,1,timeout)>0, read(ctl.app,&b,1)==1 else {throw SessionError.handshake}
    if b == 78 {throw SessionError.refresh}
    return b
  }
  guard try byte(15000)==80, try byte(3000)==profile.slot else {throw SessionError.handshake}
  var grant:UInt8 = 71
  guard write(ctl.app,&grant,1)==1 else {throw SessionError.handshake}
  let cipher = try byte(5000)
  guard [65,67].contains(cipher), try byte(5000)==82 else {throw SessionError.handshake}
  emit("AUTH " + (cipher==65 ? "AES-128-GCM" : "ChaCha20-Poly1305"))
  while true {
    try verifyExit(fd:packets.app,slot:profile.slot,expected:profile.gateway)
    emit("VERIFIED " + profile.gateway)
    if once {return}
    var fds = [pollfd(fd:ctl.app,events:Int16(POLLIN),revents:0),pollfd(fd:0,events:Int16(POLLIN),revents:0)]
    let result = poll(&fds,2,15000)
    if fds[1].revents != 0 {return}
    if result<0 {throw SessionError.closed}
    if fds[0].revents != 0 { _ = try byte(1000); throw SessionError.closed }
  }
}

@main struct Client {
  static func main() async {
    signal(SIGPIPE,SIG_IGN)
    let args=CommandLine.arguments
    guard args.count==2 || (args.count==3 && args[2]=="--probe") else {exit(2)}
    let once=args.count==3
    do {
      let key=try deviceKey(ephemeral:once)
      while true {
        emit("ENROLL")
        let profile=try await enroll(key,gateway:args[1])
        do {try runSession(key,profile,once:once); return}
        catch SessionError.refresh {emit("RENEW")}
      }
    } catch let error as SessionError {emit("ERROR " + String(describing:error));exit(1)}
    catch {emit("ERROR enrollment");exit(1)}
  }
}
