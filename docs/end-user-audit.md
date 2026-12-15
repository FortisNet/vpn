# FortisWire end-user performance and reliability audit

15 December 2026 · Node `e1d7d82` · Node OS `db85efc` · VPN `bf993f9`

See [implementation and remaining release checks](continuity.md) for subsequent changes.

The checked-out trees matched these merged revisions. Links assume sibling checkouts. This is a source and isolated test audit. No live gateway, host routing or release settings were changed.

**First fix the disconnect users can experience every few minutes.** The strongest evidence is a code path that deliberately closes an association on renewal. The strongest observed symptom is a separate timeout during network switching. Measure them independently. Neither the cipher benchmark nor a series of fresh HTTPS successes answers whether an ongoing call survives.

## P0 — before a public rollout

### 1. Keep traffic flowing during routine session replacement

[PointState](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_state.hpp#L35) requests refresh at 210 seconds or earlier under record pressure. With overlap disabled, the [worker](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_worker.hpp#L153) sends close, signals renewal and returns. [Managed Android](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt#L102) inherits [overlap=false](../android/app/src/main/kotlin/io/fortisnet/vpn/GatewaySession.kt#L11). [Apple](../ios/PacketTunnel/Wire.cpp#L46) passes false and [suspends its packet pump](../ios/PacketTunnel/PacketTunnelProvider.swift#L353). A TUN can remain installed throughout an application-level stall. At steady idle this creates about 17 opportunities for a gap per hour. This is a session rekey, separate from device certificate renewal.

* Start with one managed gateway and an unchanged pin. Implement a negotiated standby phase on the [shared server](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/shared_gateway.hpp#L159). Verify candidate readiness before switching either end. Preserve one packet owner per side, the TUN, the inner lease and the existing absolute expiry. Simply setting the overlap flag is insufficient.
* During a failed preparation retain the old session only while valid. Test simultaneous switch, expiry, revocation and cancellation. A changed or revoked pin must invalidate both owners. Tie UI duration and byte totals to the user session, keeping association counters separate. [Android currently resets the start time on admission](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt#L253).
* Proposed acceptance test — 24 hours with continuous sequence-numbered UDP, one persistent TCP stream, periodic DNS, upload and download. Require zero unplanned TCP resets on a stable path, zero duplicate ownership and zero direct egress. Target p99 rekey gap below 250 ms on a controlled low-latency link. Record maximum gap as well. Exercise certificate rotation separately through a real expiry boundary.

### 2. Only offer usable, authorized servers

[Mobile country selection](../lib/mobile_dashboard.dart#L123) ranks the ready directory, whereas [Android](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt#L99) and [Apple](../ios/Runner/TunnelManager.swift#L187) subsequently enforce the signed peer list. A low-CPU server outside a device’s pool can win and then be rejected. The [heartbeat](../../node-os/tools/fortiswire/discovery/main.go#L48) reports presence and optional CPU. Neither establishes that a given device has a usable slot or that traffic can exit.

* Have native code return the eligible peer IDs for the active profile. Intersect them before rendering actionable buttons or ranking. Recheck natively at admission. Keep unauthorized servers visible only as unavailable. Test a busy authorized A and idle unauthorized B in the same city.
* Gate readiness on recent gateway process, forwarding policy, resolver and independent exit checks. Report aggregate capacity separately from authorization. A [32-slot](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_lease.hpp#L7) gateway at 5% CPU can have no free reservations. Distinguish new enrollments from existing grants. Avoid publishing users, pins or paths.
* Simulate a stopped worker with a healthy heartbeat and a full gateway. Neither should advertise new capacity. A previously authorized returning device should still see its reserved slot.

### 3. Verify the exit and test what users actually run

[Android](../lib/android_lab.dart#L57) checks HTTP status on example.com. It does not compare the observed IP to the expected exit. [Single-server sessions](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt#L257) also omit the gateway from the status snapshot. [iOS](../lib/ios_vpn.dart#L228) explicitly leaves traffic unverified. [macOS](../lib/discovery_dashboard.dart#L46) already compares the observed address. A successful handshake and a reachable website do not establish the intended exit.

* Return the active peer on every managed session. Associate fresh, noncached HTTPS exit evidence with the current tunnel generation and signed expected egress. A gateway behind NAT may need a separately authorized exit address. Discard stale responses after switching. Distinguish a failed verifier, confirmed wrong exit and blocked traffic. Keep the pre-switch [DNS probe](gateway-handoff.md) as a fast check only.
* The [default gateway policy](../../node-os/tools/fortiswire/gateway_policy.py#L58) permits web TCP and restricted UDP DNS. A web check can pass while UDP conferencing, QUIC and TCP DNS fallback fail. Use explicit service profiles and test them before advertising general internet access. Retain host, metadata, private-network and cross-tenant restrictions. Verify large DNS responses, alternate resolver policy, calls and sustained transfers.
* On physical devices capture the uplink through startup, rekey, Wi-Fi to carrier transitions, outage, sleep, process death, reboot and Disconnect. Use working native IPv6 as a positive control and test IPv6-only access. Distinguish deliberately direct gateway and enrollment control traffic from user flows. Require zero unintended user egress. Verify signed builds and OS lockdown behavior before promising a kill switch.
* [Windows and Linux](../lib/main.dart#L20) still select [a simulated service](../lib/Service/preview_vpn_service.dart#L5). Keep those builds explicitly preview-only until a native tunnel and independent exit test exist.

## P1 — improve recovery, latency and resource use

| Priority | Finding and source | Change and acceptance test |
|---|---|---|
| Handover | [Android](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt#L62) tracks validated networks and [Apple](../ios/Shared/TunnelPolicy.swift#L56) defers retries. A new usable path alone does not start a replacement. [Peer liveness](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_state.hpp#L24) can wait six seconds before failure. | Detect a change of the actual underlying path, debounce duplicate callbacks and start one authenticated candidate when the active path becomes unusable. Keep routes installed. Test 100 changes per direction across two real uplinks. Measure loss and time from validated path to verified exit. Proposed p95 below two seconds where a reachable replacement is available. |
| Failover | [Android](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt#L104) and [Apple](../ios/PacketTunnel/PacketTunnelProvider.swift#L191) can return to the configured peer when ranking fails. [Missing CPU](../android/app/src/main/kotlin/io/fortisnet/vpn/GatewayDirectory.kt#L17) can exclude a healthy backup. | Separate eligibility from ranking. Prefer untried, authorized peers with fresh health over retrying a failed primary. Consider a short-lived last-known-good directory subject to signed policy, expiry and a fresh authenticated handshake. Test a dead A, healthy B, missing CPU, unavailable directory and expired permission. Never use discovery to grant access. |
| Packet size | [Apple](../ios/Shared/TunnelPolicy.swift#L39) and the [gateway](https://github.com/FortisNet/fortiswire/blob/main/vpn/src/fortiswired.cpp#L56) set a fixed MTU. [Android](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt#L124) derives a startup hint. A path change can leave the endpoints with different effective ceilings. | Test links at 1500, 1492, 1400 and 1280 bytes, both directions, with and without working path feedback. Introduce authenticated size probes and a per-path budget with conservative recovery. Account for outer headers and cipher overhead. Reject unsupported paths explicitly if IPv6 minimums cannot be met. Avoid TUN teardown for every callback. |
| Queue pressure | [C++ delivery](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_worker.hpp#L99) and [Apple packet writes](../ios/Shared/TunnelPolicy.swift#L119) discard some transient failures without counters. [Shared gateway](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/shared_gateway.hpp#L207) retires an association on transfer exceptions. | Count drops by reason, queue residence, failed writes and reconnect cause before adding buffers. Handle interrupts separately from congestion. Compare a bounded retry against current behavior under duplex load. Never replay queued traffic across an owner change. Keep the current four-packet cap pending better [mixed-load results](packet-benchmark.md). |
| Shared gateway | [One dispatch loop](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/shared_gateway.hpp#L300) checks every slot every 200 ms. At 32 slots that schedules roughly 160 [registry lookups](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/gateway_registry.hpp#L45) per second even at idle. A registry exception can escape the per-session handling. | Measure file work, loop lag and fairness at 1, 8, 16 and 32 slots. Test one damaged pin alongside healthy clients. Isolate slot-local faults, deny the affected slot promptly and keep global trust failures closed. Evaluate event notification plus periodic reconciliation only if profiling warrants it. Preserve revocation timing and test a missed notification. |
| Battery | [Control messages](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_state.hpp#L23) normally run every second per peer and accelerate on missed acknowledgements. This can dominate idle packet activity. | Measure screen-off energy, wakeups and reconnects on physical phones. Compare negotiated idle timers against the existing policy under carrier NAT and loss. Keep the current timeout until both endpoints support and pass the alternative. |

## P2 — repeatable release qualification

1. Pin the exact Node headers, Node OS image, gateway package and app revision in a compatibility manifest. The [Android build](../tool/build-android-wire.sh#L6) consumes a sibling checkout. Test current and previous supported combinations, mismatched capabilities and rollback. Add VPN CI for Flutter, Kotlin, Apple, native integration and release artifact inspection. Make skipped integration cases visible.
2. Ship a separately signed, opt-in gateway image and test a real managed boot, reboot and rollback with revocations preserved. [Installing libaegis](../../node-os/image/README.md#default-aegis-shared-library) supplies an API. It does not change the statically linked worker or start a service. The [London run](https://github.com/FortisNet/fortiswire/blob/main/docs/security/aegis-review.md) used a strict, temporary peer. Keep the existing shipping cipher policy until independent protocol review and comparable device tests pass.
3. Establish a baseline on the managed exit path before changing the kernel, cipher or queue sizes. Test equal conditions with small interactive traffic during a sustained upload, download and simultaneous transfer. Measure useful payload, CPU seconds per GiB, idle CPU, proportional memory per active slot, p95/p99 delay, packet loss and phone energy. Report cold and warm connection times separately. Collect aggregate counters without browsing destinations, device identifiers or packet contents.

## Evidence and limitations

The earlier London run had 174 successful fresh HTTPS samples over 3,609 seconds, 17 new sessions and one timeout during the separate switch to mobile data. It did not measure continuous delivery. The two simulated radios shared a public uplink. The 15-second outage test checked specific probe traffic. It cannot establish universal leak protection.

Local checks during this audit used disposable credentials and isolated networks. The Linux integration harness used an Alpine 3.23 builder because the historical named builder was unavailable. These are functional checks, not measurements on a shipping guest or a physical phone.

| Check | Result |
|---|---|
| Node host `sh vpn/tests/macos.sh` | Passed renewal, 20 DTLS combinations, worker and stream tests. Stress fixture exercised 128 sessions and 131,072 records with 4,352 deliberate drops. This is separate from the 32-slot managed gateway. |
| Node OS enrollment, device API and gateway policy | 22 tests passed. The Go discovery test command returned a cached pass. |
| VPN Flutter and Android | 70 Flutter tests passed with five skipped in the default invocation. All 16 Android debug unit tests passed. |
| VPN native and Linux route integration | Release and debug native checks, five Flutter FFI cases and signing adapter passed. The isolated Flutter link suite passed 12 cases including peer verification, encrypted DNS and teardown. Peer loss closed the lab channel and removed the lab TUN. This is separate from mobile lockdown. The native runs exercise the integration suites skipped above. |
| Shared Linux pool | 32 pinned clients completed 512 DNS exchanges and all 32 gateway adapters were removed. No simultaneous bulk throughput claim follows from this test. |
| Managed dynamic roaming | A new outer address preserved the inner lease. Unauthorized credentials were rejected and revocation was enforced. Continuing the same TCP connection was outside this test. |

Reproduce from the FortisWire checkout with [the point harness](https://github.com/FortisNet/fortiswire/blob/main/vpn/point/README.md), setting `BUILDER` to the local Linux test image. Use each command separately.

```sh
FW_SHARED_GATEWAY=yes FW_CAPACITY_TEST=1 sh vpn/point/linux-test.sh
FW_ROAM_TEST=dynamic FW_MANAGED_TEST=1 FW_SHARED_GATEWAY=yes FW_POOL_TEST=1 sh vpn/point/linux-test.sh
FW_FLUTTER_TEST=1 sh vpn/point/linux-test.sh
```
