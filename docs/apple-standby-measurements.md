# Apple standby measurements, 17 December 2026

## False promotion decisions

Run from the Flutter repository on a Mac with Xcode.

```sh
mkdir -p build
swiftc -O ios/Shared/*.swift tool/ios/StandbySimulation.swift -o build/standby-sim
build/standby-sim 1101 --fixed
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

## Adaptive versus fixed warm standby

Both modes kept the spare admitted. Run the following from the Flutter checkout.

```sh
FW_TEST_AEGIS=yes FW_AEGIS_FIRST=yes FW_POWER_SAMPLE=1 FW_POWER_COMPARE=1 sh tool/test-ios-wire.sh
FW_TEST_AEGIS=yes FW_AEGIS_FIRST=yes FW_POWER_SAMPLE=1 FW_POWER_COMPARE=1 FW_POWER_RADIO=1 sh tool/test-ios-wire.sh
build/standby-sim 1101 --fixed --mixed
```

The AEGIS-128L harness sampled fixed, adaptive, adaptive, fixed in that
order. It allowed ten seconds to settle before each 20-second window,
asserted the expected cadence before and after sampling and verified that
a 256-byte probe woke each idle owner. Values below are means per window.
The last two columns show reductions relative to fixed controls.

| Path | Fixed CPU ms | Adaptive CPU ms | Fixed mJ | Adaptive mJ | CPU saved | Energy saved |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Direct | 19.822 | 8.749 | 6.021 | 6.027 | 55.9% | -0.1% |
| Delayed relay | 50.922 | 27.089 | 5.681 | 3.759 | 46.8% | 33.8% |

The delayed relay counted 142 and 142 encrypted datagrams with fixed controls
and 83 and 82 with adaptive controls, a 41.9% reduction. Direct energy
was effectively unchanged. The direct run overlapped other development
work. Two observations per mode cannot isolate scheduler and power-state
noise. These are AC-powered Mac process counters including both endpoints
and the optional relay. No phone battery savings can be inferred.

In the mixed policy model, inner traffic at 0 and 30 seconds starts an
eight-second fast window. Challenges also wake the owner. Each of seven
conditions used 1,000 traces with the same seeds as the active tests.
Stable, jitter, 1% loss, 5% loss and shared radio gaps produced no false
decisions. Uplink bursts produced 1 and severe loss produced 10, compared
with 5 and 9 in the active model. The synthetic loss sequences change
with packet cadence. These counts do not establish an improvement.
In the separate hard-loss checks all 1,000 fresh spare ages allowed
promotion at 1,900 ms of active silence without a recent successful
challenge. That decision excludes scheduling and actual exit verification.

## Steady-path recovery comparison

For the December 17 follow-up we compared the policy in `f2fd018` with
the shorter steady-path window. Rebuild the simulation as above and run

```sh
for seed in 1101 2101 3101; do
  build/standby-sim "$seed" --adaptive
  build/standby-sim "$seed" --mixed
done
```

Each mode uses 3,000 seeds in seven scenarios. The counts matched the
baseline in every scenario and seed block. The 42,000 modeled minutes
include repeated seeds across modes. Simulated decisions can still be
withdrawn during final confirmation.

| Workload | Traces | False decisions before | False decisions after |
| --- | ---: | ---: | ---: |
| Active | 21,000 | 24 | 24 |
| Mixed | 21,000 | 14 | 14 |

Both policies sent 660,353 challenges across these traces. The 10 ms
simulation tick rounds a 75 ms interval up to 80 ms. The separate cut
phase sweep uses exact timer intervals. It assumes an available, fresh
spare and varies the loss instant from 0 to 999 ms after the last
acknowledged control. The decision delay ranged from 701 to 1,700 ms on
steady paths and from 901 to 1,900 ms with unconfirmed stability.
The sweep excludes OS scheduling delays, final proof and application
retries. These are modeled detector timings. Measuring end-to-end
Apple recovery still requires a real routed tunnel.

The iOS simulator ran 17 tests. The macOS debug build and provider
type checks for both platforms passed. Native loopback covered
AEGIS-128L, AES-128-GCM and ChaCha20-Poly1305, including cancellation,
overlap and cutover between two pinned exits.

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
