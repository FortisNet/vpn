import Foundation
import Darwin

private func word(_ n: Int) -> [UInt8] { [UInt8(n >> 8),UInt8(n & 255)] }

// A CH TXT query sent as an inner IPv4 datagram, never via the Mac resolver.
struct ExitProbe {
  let source: [UInt8]
  let transaction = word(Int.random(in: 0...65535))
  let port = word(Int.random(in: 49152...65535))
  let destination: [UInt8] = [1,1,1,1]
  let question: [UInt8] = [6]+Array("whoami".utf8)+[10]+Array("cloudflare".utf8)+[0,0,16,0,3]
  init(slot:Int){ source=[192,0,2,UInt8(slot == 1 ? 1 : slot+1)] }
  var packet: [UInt8] {
    let dns = transaction + [1,0,0,1,0,0,0,0,0,0] + question
    var ip:[UInt8] = [69,0]+word(28+dns.count)+[0,0,0,0,64,17,0,0]
    ip += source+destination
    var sum=0
    for i in stride(from:0,to:20,by:2) { sum += Int(ip[i])*256+Int(ip[i+1]) }
    while sum>65535 {sum=(sum&65535)+(sum>>16)}
    ip.replaceSubrange(10...11,with:word(65535-sum))
    let udp = port + [0,53] + word(dns.count+8) + [0,0]
    return ip + udp + dns
  }
  func matches(_ p:[UInt8], expected:String) -> Bool {
    let answer=40+question.count
    guard p.count>=answer+13,p[0]==69,p[9]==17,Array(p[12..<16])==destination,
          Array(p[16..<20])==source,Array(p[20..<24])==[0,53]+port,
          Array(p[28..<30])==transaction,p[30]&128 != 0,p[31]&15==0,p[35]>0,
          Array(p[40..<answer])==question else {return false}
    var i=answer
    if p[i]==192 && p[i+1]==12 {i+=2}
    else if p[i...].starts(with:question.dropLast(4)) {i+=question.count-4}
    else {return false}
    let text=Array(expected.utf8)
    guard p.count>=i+11+text.count, Array(p[i..<i+4])==[0,16,0,3],
          Array(p[i+8..<i+10])==word(text.count+1),Int(p[i+10])==text.count else {return false}
    return p[(i+11)...].starts(with:text)
  }
}

func verifyExit(fd:Int32,slot:Int,expected:String) throws {
  for _ in 0..<4 {
    let probe=ExitProbe(slot:slot)
    let packet=probe.packet
    guard write(fd,packet,packet.count)==packet.count else {throw SessionError.closed}
    var p=pollfd(fd:fd,events:Int16(POLLIN),revents:0)
    if poll(&p,1,1800)>0 {
      var buf=[UInt8](repeating:0,count:1500)
      let n=read(fd,&buf,buf.count)
      guard n>0 else {throw SessionError.closed}
      if probe.matches(Array(buf.prefix(n)),expected:expected){return}
    }
  }
  throw SessionError.probe
}
