# Independent audit of Fortis VPN mobile continuity and managed DTLS 1.3

Act as an independent mobile VPN release reviewer. Decide whether the Android and iOS candidates can ship together with the managed gateways. The original symptom was loss of statistics and Original IP after leaving the app while connected. Find any remaining way to show false protection, lose or double-count traffic, expose an address, interrupt a session or consume free time unintentionally. Challenge the implementation, tests and documentation independently.

## Establish exactly what you tested

Work in disposable copies. Keep the user's working trees and live services unchanged. Use synthetic addresses, identities, traffic and disposable local gateways. Do not read production secrets, contact users, publish artifacts, change real accounts or deploy. Run destructive lifecycle cases only on designated test devices. Redact addresses, identifiers, tokens, keys and capture contents in the report.

At handoff the sibling repositories had these revisions. Resolve and record actual SHAs, versions, dirty paths, toolchains, build flags and artifact hashes before testing. Check for later changes.

| Target | Starting point |
|---|---|
| Previous mobile release source | FortisNet/vpn at bc25e5f |
| Pushed mobile branch | vpn native-dtls13 at 21bf617, transport change 54dfc85, version 0.1.4+13 |
| Local mobile candidate | Same HEAD plus tracked edits and untracked Stage 3.20 sources and tests, version 0.1.5+14 |
| Managed transport | FortisNet/fortiswire at 55a4dd1, pinned in both mobile workflows. Paper update at 22d15c3. Earlier comparison at 2f741ab |
| Node integration | FortisNet/node-os at 3f153d8 and FortisNet/node at 4d5b5ee. Node OS package pins were left unchanged |

Run comparable cases against the pushed branch and the local candidate. Include untracked SessionOrigin implementations and tests in the latter. A clone or git diff alone will miss them. Copy only reviewed source files, excluding keys, caches and build products. If only GitHub is available, audit the pushed code and explicitly mark local fixes unverified. Do not assume a version number proves what is installed. Use the previous release with its matching transport as a control and isolate app changes from gateway changes.

Read vpn/docs/app-navigation.md, docs/continuity.md, docs/mobile-background-continuity-prompt.md and the CI workflows as claims to check. Trace one Connect from Flutter through Android MainActivity and FortisService or iOS TunnelManager and PacketTunnelProvider, then through the native wire client, gateway, exit proof, session identity, history store and rendered UI. Identify who owns each piece of state and what invalidates it.

## Reproduce the user journey

1. Start disconnected. Record a synthetic pre-tunnel IP. Connect, wait for independently verified protection, transfer known bytes both ways and record native counters, monotonic time, proof freshness and chart totals. Compare the top bar, Visible IP dialog, footer, Statistics → My Client, account views and exported logs.
2. Repeat for a guest and paid account, including free-only pricing. Exercise navigation immediately after confirming free access, registration, OS permission denied or delayed, credential request in flight, server acceptance, lost reply, active transfer, rekey, renewal, purchase near expiry and planned free expiry while asleep. Verify exactly one intended connection, no silent cancellation after acceptance, no automatic new free window on resume and an accurate recovery action before acceptance.
3. Exercise Home, lock, rapid resume, 16 seconds away, 10 minutes, a quarter-hour boundary and over two hours. Separate page dismissal, swipe-away, UI process death with a surviving tunnel, provider death, OS disconnect, force-stop, reboot, reinstall and a tunnel started outside the app. Record which component actually survived on each OS. Distinguish simulated time from elapsed device time.
4. Switch Wi-Fi and cellular, lose the network and restore it, change IPv4/IPv6 connectivity and fail over between two local gateways. Delay status, address, exit proof and directory replies until after a replacement session begins on the same gateway. A stale callback must never restore an old address or a green badge. Check missing status, unverified, protected and disconnected independently. Compare UI claims against independent traffic observations.
5. Verify planned expiry restores normal routing when OS policy allows it. Unexpected loss must preserve the configured blocking behavior. Never weaken OS Always-on or lockdown settings. Check that a newer paid credential wins over an old free timer.

## Try to disprove the privacy and accounting claims

- Trace lib/Service/session_origin.dart, lib/ip_details.dart, Android SessionOrigin.kt and iOS provider messaging. Original IP may come only from a valid pre-connect observation bound to the same live session. A missing value must remain unavailable. Check cold launch into an existing tunnel, declined permission followed by a network change, malformed IDs, IPv6, account changes, sign-out, delayed privacy settings and toggling Hide IP during a reply. Check caches, logs, clipboard previews and saved UI state. Never bypass the tunnel to recover the address.
- Drop the first native write and first read separately. Distinguish an empty acknowledgement from a timeout. Deliver a reply after three seconds and after a new session starts. Verify bounded retries at 1, 2 and 4 seconds, foreground reset, cancellation and erasure. Include Android API 28 and iOS provider message 6 when supported. Session counter identifiers must confer no authority.
- Feed one byte counter 10 → 110 → background → 910 → 910 → 920. Expect 110 observed bytes plus 800 recovered once, 910 total. No fabricated instantaneous rate, chart spike, CPU, latency, jitter or loss during a gap. Repeat independently for upload and download, process recreation before and after checkpoint, decreasing counters, stale ticks, clock jumps and counter reset on failover.
- Test two gaps within one quarter-hour, a query starting between them and 17 gaps triggering consolidation. Verify transfer history bounds, seven-day usage, RAM-only two-hour CPU and memory samples, cache migration, interrupted writes, low storage, eviction and disabling history mid-write. Explain which gaps cannot be reconstructed.
- Review tool/pcap_verdict.py independently. Preserve strict packet counts alongside the application verdict. Use synthetic fixtures for DNS-over-TLS teardown, retransmissions, unmatched resets, new outbound connections and payload. Verify capture start/end coverage and direction. Missing evidence cannot establish zero leakage.

## Audit the latest transport and release path

- Verify actual Android, iOS device and simulator build inputs, native libraries and the gateway executable. Check clean and warm-cache builds, workflow pins, release stripping, device identity registration and the protocol negotiated at runtime. Verify whether the Node OS package and installed binary actually support the candidate before recommending rollout.
- Exercise managed IPv4 and dual-stack DTLS 1.3 with matching peers. Verify rejection of legacy-only managed peers, wrong profile, wrong certificate and expired credentials. Confirm ordinary certificate, device, entitlement and exit checks still apply. Test overlapping connection attempts, listener fairness, lost handshake packets, address changes and recovery after a gateway restart. Check whether old clients or mixed gateway versions cause downtime and give a safe rollout and rollback sequence.
- Sustain bidirectional traffic through several replacements at the directional record limit. Report interruptions, lost bytes, reconnect time, CPU and counter continuity. Check the compiled replay width. Distinguish the default 64-record setting from the experimental 8,192-record build. Separate the local DTLS benchmark from end-to-end VPN performance.
- Cross-check FortisWire.pdf page 28, Tables 18–19 and Figure 8 against the pinned source and raw CSVs in docs/benchmarks/native-dtls13. Recompute medians, maxima and counts. Check whether the comparison supports any stability or phone-speed claims. Verify no runtime dependency on the temporary reference library.

## Execute and report

Inspect scripts first. Use isolated test configuration and matching sibling checkouts. Run the applicable suites and add independent failing-first cases in the disposable copy. Record failures caused by missing tools separately.

```sh
# From vpn, after resolving dependencies in the disposable workspace
flutter analyze --no-pub
flutter test --no-pub -r expanded
sh tool/test-direct-windows.sh
(cd android && ./gradlew :app:testDebugUnitTest)
sh tool/test-ios-isolated.sh
sh tool/test-native.sh
python3 -B tool/test_pcap_verdict.py
# Apple Silicon after building the managed macOS wire libraries
FW_MANAGED_PREFIX="$PWD/build/macos-wire/arm64" sh tool/test-platform-key.sh
# From the FortisWire checkout
(cd ../fortiswire && python3 -B papers/verify.py)
```

Use FortisWire's gateway workflow for check-native with the pinned dependencies. Run the mobile lifecycle labs only against isolated fixtures. Prefer dedicated physical phones for tunnel, sleep, process death and route tests. Label emulation, fake providers, code inspection and real hardware separately.

Return a short executive verdict first, then

1. **Go, conditional go or no-go** separately for the pushed app, local candidate, Android, iOS and coordinated gateway rollout. State the strongest evidence and any release blockers.
2. A matrix of scenario, revision, platform, expected behavior, actual behavior and evidence. Include a timeline for a surviving tunnel and a replacement tunnel.
3. Findings ranked by severity with file and line, reproducible steps, user impact, smallest safe fix and a regression assertion. Identify pre-existing issues, new regressions and working-tree-only fixes. Report contradictory evidence.
4. Exact commands, test counts, skipped cases, device and OS versions, sanitized evidence and what remains unknown. Explain what would change each verdict. Do not treat passing tests or a successful native link as proof of a working physical VPN.
