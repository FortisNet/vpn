import Foundation

enum SessionError: Error { case closed, probe }

@main struct ProbeTests {
  static func main() {
    let probe = ExitProbe(slot: 5)
    precondition(probe.source == [192, 0, 2, 6])
    let ip = "203.0.113.42"
    var response = probe.packet
    response.replaceSubrange(12..<20, with: probe.destination + probe.source)
    response.replaceSubrange(20..<24, with: [0, 53] + probe.port)
    response[30] = 129
    response[35] = 1
    response += [192, 12, 0, 16, 0, 3, 0, 0, 0, 0, 0, UInt8(ip.utf8.count + 1), UInt8(ip.utf8.count)]
    response += ip.utf8
    response[3] = UInt8(response.count)
    response[25] = UInt8(response.count - 20)
    precondition(probe.matches(response, expected: ip))
    precondition(!probe.matches(response, expected: "203.0.113.43"))
    for n in 0..<response.count {
      precondition(!probe.matches(Array(response.prefix(n)), expected: ip))
    }
    for i in [9,12,16,20,22,28,40] {
      var bad = response
      bad[i] ^= 1
      precondition(!probe.matches(bad, expected: ip))
    }
    print("Exit address, truncation and mismatched reply tests passed")
  }
}
