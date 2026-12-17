# Apple standby measurements, 17 December 2026

## False promotion decisions

Run from the Flutter repository on a Mac with Xcode.

```sh
mkdir -p build
swiftc -O ios/Shared/*.swift tool/ios/StandbySimulation.swift -o build/standby-sim
build/standby-sim 1101
```

[StandbySimulation.swift](../tool/ios/StandbySimulation.swift) runs the
[Swift decision policy](../ios/Shared/TunnelPolicy.swift) on 1,000 independent
seeded one-minute traces per condition, starting at seed 1101. These seeds
are separate from the tuning set. Both gateways stay healthy. A trace
counts once if the controller requests promotion. This is a conservative
decision metric since a subsequent exit probe can still reject the move.

| Simulated condition | Traces with a false decision | Rate |
| --- | ---: | ---: |
| Stable, 0–19 ms added delay | 0 / 1,000 | 0% |
| Jitter, 0–299 ms | 0 / 1,000 | 0% |
| 1% loss, 0–149 ms | 0 / 1,000 | 0% |
| 5% loss, 0–249 ms | 0 / 1,000 | 0% |
| Shared 2.3 s radio gap, 0–79 ms | 0 / 1,000 | 0% |
| 800 ms primary uplink interruption, 1% loss, 0–149 ms | 5 / 1,000 | 0.5% |
| 10% loss, 0–449 ms | 9 / 1,000 | 0.9% |

The model advances in 10 ms ticks. Active controls leave every 250 ms.
Gateway replies have a randomized initial phase and recur every second,
with 40 ms base delivery delay plus uniform jitter. Probe replies have
45 ms base delay plus jitter. The random drops apply to active sends,
gateway replies and both probe directions. The standby uses a simplified
reply-age model. The gap tests interrupt the indicated path once per trace.
The simulation also checks rejection of replayed exit proofs and suppression
during shared outages. These traces are synthetic and do not model radio
power states, the iOS scheduler or every form of correlated loss. Zero
observations cannot establish a zero failure probability.

## Energy and CPU

```sh
FW_TEST_AEGIS=yes FW_AEGIS_FIRST=yes FW_POWER_SAMPLE=1 sh tool/test-ios-wire.sh
FW_TEST_AEGIS=yes FW_AEGIS_FIRST=yes FW_POWER_SAMPLE=1 FW_POWER_RADIO=1 sh tool/test-ios-wire.sh
```

The [native harness](../tool/ios/Loopback.cpp) uses real AEGIS-128L
connections and disposable software signing keys. Each comparison measures
four nominal 20-second idle windows in single, paired, paired, single order
with a two-second settling interval. CPU is process time. Energy is the
difference in macOS RUSAGE_INFO_V6 ri_energy_nj. These readings include
local gateways, clients and, where enabled, the loopback relay. The relay
drops every twentieth encrypted datagram per link and adds 10–80 ms delay
per forwarded datagram during sampling. It runs in the measured process.
Compare within a row pair only. No application traffic is generated during
the measured windows. Setup, actual Flutter rendering, the extension's
system packet flow, real radios and the full Swift policy are outside this
microbenchmark.

| Path | Standby | CPU time per window, ms | Process energy per window, mJ | Mean energy, mJ |
| --- | --- | ---: | ---: | ---: |
| Direct loopback | Off | 8.362, 9.368 | 1.103, 1.322 | 1.212 |
| Direct loopback | On | 25.198, 28.592 | 3.708, 3.620 | 3.664 |
| Delayed relay | Off | 10.655, 14.904 | 4.197, 2.331 | 3.264 |
| Delayed relay | On | 36.164, 41.811 | 9.488, 5.951 | 7.719 |

The relay dropped 2 of 40 datagrams in both single windows and 7 of
142 and 7 of 140 in the paired windows. Mean measured process energy
increased by 4.455 mJ per 20 seconds with the impaired relay. With only
two windows per configuration and substantial run-to-run variation, use
this as an engineering signal. The benchmark runs on an AC-powered Mac
and cannot predict phone battery percentage per hour. The simulator and
an unsigned Mac build verified packaging, including the packet extension.
No live Apple system routes were installed.

## Remaining device checks

Use a signed build on an unplugged iPhone. Repeat single and paired runs
over Wi-Fi and cellular at the same brightness, signal strength, thermal
state, payload mix and screen state. Record battery change and energy
instruments over sustained windows with multiple order reversals.
Independently verify both public exit addresses, DNS, continuity of the
VPN interface, device sleep and wake, primary-only loss, common outages
and revocation. Compare a normal connection with a standby connection
on the same device. Repeat on an unplugged Mac when routing tests are
authorized.
