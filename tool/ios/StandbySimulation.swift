// Compile with ios/Shared/*.swift. Virtual time only, no routes or credentials.
import Foundation

@main enum StandbySimulation {
  struct Random {
    var state: UInt64
    mutating func draw(_ bound: Int64) -> Int64 {
      state = state &* 6364136223846793005 &+ 1442695040888963407
      return Int64((state >> 32) % UInt64(bound))
    }
  }

  static func main() throws {
    let base = CommandLine.arguments.dropFirst().first.flatMap(Int.init) ?? 1101
    precondition(base > 0)
    precondition(ProductRenewal.delay(3600, spread: 0) == 3315)
    precondition(ProductRenewal.delay(3600, spread: 30) == 3345)
    precondition(ProductRenewal.retry(9, spread: 0) == 40)
    var timer = StandbySchedule()
    timer.promoted()
    precondition(timer.retry(jitter: 250, loss: 400, spread: 100) == 0.95)
    precondition(timer.retry() == 15)
    let counters = ProcessReading.fields().split(separator: " ").compactMap { UInt64($0) }
    precondition(counters.count == 2 && counters[1] > 0)
    var handoff = ExitHandoff(target: "203.0.113.42", slot: 5)
    _ = try handoff.admitted()
    func reply(_ probe: ExitProbe) -> Data {
      var p = probe.packet
      let ip = "203.0.113.42"
      p.replaceSubrange(12..<20, with: probe.destination + probe.source)
      p.replaceSubrange(20..<24, with: [0,53]+probe.port)
      p[30] = 129
      p[35] = 1
      p += [192,12,0,16,0,3,0,0,0,0,0,UInt8(ip.utf8.count+1),UInt8(ip.utf8.count)]
      p += ip.utf8
      p[3] = UInt8(p.count)
      p[25] = UInt8(p.count-20)
      return Data(p)
    }
    let initial = reply(handoff.probe!)
    precondition(handoff.accept(initial, park: true) && handoff.phase == .parked)
    _ = try handoff.promote()
    precondition(!handoff.accept(initial) && handoff.phase == .confirming)
    let proof = reply(handoff.probe!)
    precondition(handoff.accept(proof) && handoff.phase == .complete)

    var idle = StandbyPolicy()
    precondition(StandbyPolicy.nextCheck(2000, fast: false) == 750)
    precondition(idle.sample(now: 2100, active: 2100, spare: 100, online: true, fast: false) == .wait)
    precondition(idle.sample(now: 2101, active: 2101, spare: 100, online: true, fast: true) == .challenge)
    precondition(idle.sample(now: 2150, active: 0, spare: 100, online: true, fast: true) == .wait)
    precondition(idle.sample(now: 5000, active: 2850, spare: 100, online: true, fast: false) == .challenge)
    // 1,000 one-minute traces per scenario. Both gateways remain healthy.
    // Count the first false promotion decision per trace, before post-switch
    // confirmation. Every request and reply can be independently lost.
    // Mixed traces send a burst at the start and again after 30 seconds.
    // Challenges also travel as inner packets and restart the fast interval.
    let adaptive = !CommandLine.arguments.contains("--fixed")
    let mixed = CommandLine.arguments.contains("--mixed")
    for (name, loss, jitter, gap) in [
      ("stable",0,20,0), ("jitter",0,300,0), ("loss1",1,150,0),
      ("loss5",5,250,0), ("radio-gap",0,80,2300), ("uplink-burst",1,150,800), ("heavy",10,450,0)
    ] {
      var falseMoves = 0, challenges = 0, naive = 0
      for seed in base..<(base + 1000) {
        var rng = Random(state: UInt64(seed))
        var probeRng = Random(state: UInt64(seed) + 9238765)
        let phase = rng.draw(100)*10
        var policy = StandbyPolicy()
        var next: Int64 = 250, responses = [Int64]()
        var active: Int64 = 0, spare: Int64 = 0, primaryDelivery: Int64 = 0
        var spareDelivery: Int64 = 0, lastSent: Int64 = 0, pendingAck: Int64 = 0
        var previous: Int64 = -1, jitterMs = -1, lossPermille = -1
        var seen: UInt32 = 0, width = 0, previousSequence = -1, regular = 0
        var naiveTriggered = false, moved = false
        let start = 10000 + rng.draw(35000)
        func primaryUp(_ t: Int64) -> Bool { !(start..<(start + Int64(gap))).contains(t) }
        func online(_ t: Int64) -> Bool { name != "radio-gap" || primaryUp(t) }
        var fastUntil: Int64 = 8000, controlDue: Int64 = 0, acknowledged: Int64 = -1
        for t: Int64 in stride(from: 0, to: 60000, by: 10) {
          if mixed && t == 30000 {
            fastUntil = t + 8000
            controlDue = t
          }
          let fast = !mixed || t < fastUntil
          if t >= controlDue {
            if rng.draw(100) >= loss && primaryUp(t) { lastSent = t }
            controlDue = t + (fast || t - active >= 2500 ? 250 : 1000)
          }
          if t % 1000 == phase && online(t) {
            if rng.draw(100) >= loss {
              pendingAck = lastSent
              primaryDelivery = t + 40 + rng.draw(Int64(jitter))
            }
            if rng.draw(100) >= loss { spareDelivery = t + 40 + rng.draw(Int64(jitter)) }
          }
          if primaryDelivery > 0 && t >= primaryDelivery {
            if online(t) {
              let sequence = Int((t - phase) / 1000)
              let step = previousSequence < 0 ? 1 : sequence - previousSequence
              seen = (seen << step) | 1
              width = min(32, width + step)
              if width > 1 {
                lossPermille = ((width - seen.nonzeroBitCount) * 1000 + width / 2) / width
              }
              if step == 1 && previous >= 0 {
                let deviation = abs(Int(t - previous) - 1000)
                regular = deviation <= 40 ? min(5, regular + 1) : 0
                jitterMs = jitterMs < 0 ? deviation : (7 * jitterMs + deviation + 4) / 8
              } else { regular = 0 }
              previousSequence = sequence
              previous = t
            }
            if online(t) && pendingAck > acknowledged {
              acknowledged = pendingAck
              active = fast ? pendingAck : t
            }
            primaryDelivery = 0
          }
          if spareDelivery > 0 && t >= spareDelivery {
            if online(t) { spare = t }
            spareDelivery = 0
          }
          if responses.contains(where: { $0 <= t }) {
            if online(t) { policy.proved(at: t) }
            responses.removeAll { $0 <= t }
          }
          if t - active >= 1450 && t - spare <= 1200 && online(t) { naiveTriggered = true }
          if t < next || moved { continue }

          switch policy.sample(now: t, active: t-active, spare: t-spare, online: online(t), fast: fast,
                               loss: adaptive ? lossPermille : -1, jitter: adaptive ? jitterMs : -1,
                               steady: adaptive && regular == 5 && lossPermille == 0, progress: .init(control: acknowledged, received: 0)) {
          case .challenge:
            if !fast { controlDue = t + 10 }
            fastUntil = t + 8000
            challenges += 1
            next = t + Int64(policy.interval)
            if primaryUp(t) && probeRng.draw(100) >= loss && probeRng.draw(100) >= loss { responses.append(t + 45 + probeRng.draw(Int64(jitter))) }
          case .promote: moved = true
          case .wait: next = t + Int64(policy.nextSample(now: t, active: t-active, fast: fast))
          }
        }
        if naiveTriggered { naive += 1 }
        if moved { falseMoves += 1 }
      }
      print(name, "traces=1000 thresholdOnly=\(naive) challenged=\(challenges) false=\(falseMoves)")
      if loss == 0 { precondition(falseMoves == 0) }
    }
    // Sweep cut phase in a one-second heartbeat cycle. Virtual time
    // starts at the last acknowledged control. No exit proof RTT included.
    for steady in [false, true] {
      var delays = [Int64]()
      for cut: Int64 in 0..<1000 {
        var detector = StandbyPolicy()
        var now: Int64 = 250
        while now <= 2000 {
          let action = detector.sample(now: now, active: now, spare: now % 1000,
                                       online: true, loss: 0, jitter: 5, steady: steady)
          if action == .promote { delays.append(now - cut); break }
          now += Int64(action == .challenge ? detector.interval : StandbyPolicy.nextCheck(now))
        }
      }
      precondition(delays.count == 1000 && delays.max() == (steady ? 1700 : 1900))
      print("steady=\(steady) decisions=\(delays.count) min_ms=\(delays.min()!) max_ms=\(delays.max()!)")
    }
    for latency: Int64 in 0..<1000 {
      var noisy = StandbyPolicy()
      for t: Int64 in stride(from: 1400, to: 1900, by: 50) {
        precondition(noisy.sample(now: t, active: t, spare: latency, online: true, loss: 50, jitter: 100) == .challenge)
      }
      precondition(noisy.sample(now: 1900, active: 1900, spare: latency, online: true) == .promote)
      var policy = StandbyPolicy()
      for t: Int64 in stride(from: 1400, through: 1800, by: 100) {
        let expected: StandbyPolicy.Action = .challenge
        precondition(policy.sample(now: t, active: t, spare: latency, online: true) == expected)
      }
      var offline = policy
      precondition(offline.sample(now: 1900, active: 1900, spare: 1900, online: false) == .wait)
      precondition(policy.sample(now: 1900, active: 1900, spare: latency, online: true) == .promote)
    }
  }
}
