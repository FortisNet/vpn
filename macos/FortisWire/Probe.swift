import Foundation
import Darwin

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
