# FortisWire gateway switching and recovery

Start with the [connection walkthrough and diagrams](connection-flow.md). The dated experiments below include earlier timing policies.

**Decision for the first release.** Use one OS tunnel with one active packet owner. Managed Android, iOS and macOS devices with exactly two gateways can keep one verified standby. Other clients open a candidate on demand. Keep the first gateway serving traffic until the second proves it can carry traffic. Restrict this to peers in the same signed location with matching slot, client identity, addresses, MTU, DNS and route policy. Keep automatic recovery for a lost gateway separate from a planned switch.

## First connection and verified exit

There are three distinct events. The peer authenticates, the OS routes
packets into the tunnel, and the app confirms the public exit address.
The order of the first two events depends on the platform.

* **macOS and iOS** · In `PacketTunnelProvider.swift`, a first connection
  waits for the worker's activation signal before applying tunnel settings.
  Normal routing can continue during that initial handshake. After the OS
  accepts the settings, the provider starts forwarding packets. An in-place
  renewal can reuse installed routes.
* **Android** · `FortisService.kt` establishes the virtual interface early.
  Traffic captured during setup waits or drops until admission. Keep the
  interface installed during recovery to avoid a direct fallback.
* **Planned gateway switch** · The old worker continues to serve while the
  candidate proves its encrypted path. The provider transfers packet
  ownership after admission. A failed candidate leaves the old path intact.

The public IP check uses the installed route. A successful handshake alone
cannot establish the public IP seen by an internet service. On macOS, the
dashboard clears previous IP evidence when the tunnel changes and waits
for the selected exit and any required account confirmation before showing
the protected shield and live node card. If the exit is unverified, keep
Disconnect available. See `test/mac_session_test.dart` for delayed and
mismatched replies. These tests simulate the worker and directory.

## Switching back immediately

Returning to the foreground can start a directory refresh just before the
user taps **Switch**. The phone and tablet dashboards join that refresh,
show **Checking…** on the selected row and suppress duplicate taps. The
app cancels the selection if it goes into the background or the current
gateway changes. A switch requires a fresh, ready listing with the same
node ID, IP and location. A saved row alone cannot authorize a switch.

On Android, a request for the gateway already undergoing standby verification
lets that verification finish. The control loop then handles the queued
request, checks the session and standby health, and transfers ownership.
The active gateway continues carrying traffic during verification. Wait for
**Switch** to appear on the former gateway before tapping it again.

To reproduce, run `flutter test test/rapid_switch_test.dart` and the Android
`StandbyPolicyTest`. On a disposable managed Android device, alternate
between two exits at the same location. Check each public IP from a separate
app, then immediately return to the dashboard and switch back. Repeat
without leaving the dashboard and check that Android retains the same VPN
network ID. Measure planned switches separately from automatic failover.

## Adaptive standby on Android, iOS and macOS

The C++ worker keeps one spare authenticated. Arming the spare starts an
eight-second fast window. Each upload or download inside the tunnel resets
the window, including a diagnostic probe. Outer control traffic does not.
When quiet, the owner sends one control per second. A new inner packet
schedules an immediate control. Active Android owners normally use 125 ms
spacing. They use 50 ms while the receive window has fewer than four
positions or measured jitter reaches 80 ms, unless loss is detected.
After five stable intervals with no observed loss, jitter at most 10 ms
and a fresh advancing acknowledgement of a request sent within 220 ms,
Android schedules its next controls 720, 800, 880 and 960 ms after
that reply. This concentrates sends before the next expected one-second
gateway sample. Without a new qualifying reply it continues at the
normal interval. A new burst of inner traffic still wakes an idle owner
immediately. Apple platforms retain 250 ms spacing.
The spare stays at its normal cadence. No new handshake is required to wake.

While idle, the controller checks every 750 ms, relaxing to a one-second
cap after 30 quiet seconds. It waits for at least 2,800 ms of
stalled progress before Android requests promotion or Apple challenges the
owner. Idle progress uses the receive time of an advancing acknowledgement.
The worker independently probes at 250 ms after 2,500 ms without progress.
That retry does not mark the session busy. The six-second expiry, fresh
spare requirement, lease and exit checks still apply. A failure during
silence can therefore take longer to detect than one during active traffic.

## Gateway quality

The Flutter traffic card and Mac tray show the current owner's inbound
heartbeat loss and network jitter. Both come from authenticated FortisWire
controls. An em dash means there is insufficient evidence. The measurements
restart on a new association and use the existing status channel.

* Loss counts sequence holes divided by the number of expected controls
  since the first observation, capped at the last 32 positions. Late
  arrivals repair holes. Duplicates cannot raise the received count.
  A silent path cannot reveal the size of a gap until another control arrives.
* Jitter measures absolute deviation of consecutive arrivals from one
  second in milliseconds. The first pair initializes the estimate, then
  each new deviation has weight 1/8. Gaps are skipped. Gateway timer
  changes and scheduler delays can contribute to this value.
* These are control-path estimates. They do not measure all IP payloads,
  upstream packet loss or application latency. No payload inspection or
  extra packets are needed for measurement.

Android times both the acknowledged request and the arrival of its reply.
Only advancing acknowledgements refresh the clocks. The first deadline
reached makes the owner eligible for replacement. Every automatic switch
still requires fresh progress on a verified spare within 1,200 ms.

| Active path | Time from acknowledged send | Time from reply |
| --- | ---: | ---: |
| Five consecutive intervals within 40 ms of one second, jitter ≤10 ms and no loss | 1,280 ms | 1,080 ms |
| Other quiet history with no loss | 1,320 ms | 1,130 ms |
| Otherwise, at least eight positions, no loss, jitter ≤35 ms and last ACK delay ≤200 ms | 1,450 ms | 1,250 ms |
| Gap-free or unknown loss with 1–3 positions or ≥40 ms jitter, after the faster rules | 1,990 ms, or 1,750 ms when the reply took over a second | 1,860 ms |
| Remaining uncertain or noisy history | 1,900 ms, or 1,750 ms for a late reply | 1,760 ms |

Quiet history requires at least four control positions with jitter ≤4 ms,
five with jitter ≤10 ms or eight with jitter ≤15 ms. This permits a brief
disturbance without treating a single good reply as evidence of stability.
Android observes the owner for at least 1,250 ms before automatic promotion
to cover one full heartbeat and two fast sends. On the first rebuild after
a switch this starts when accelerated sampling begins, after directory
lookup. Initial admission and later retries start the guard at verification.
The owner age checks run concurrently. On noisy paths the receipt clock tolerates 749 ms of
arrival variation plus 11 ms scheduling slack. If the advancing reply
arrived more than 900 ms after its request left, the earlier 1,750 ms
send deadline applies. This bounds the effect of a delayed final reply.
A fresh ACK replaces the pending deadline.
The controller can wait up to 200 ms during activity, shortening the
last wait to the deadline. An overdue
owner with a stale spare returns to regular polling.

Idle polling starts at 750 ms. Idle timeout is 2,800 ms plus a grace period.
If the receipt clock is unavailable during activity the fallback is 1,450 ms
plus that grace period. Add jitter in ms and loss in parts per thousand,
each clipped to 0–160, subtract 30 and clamp to 0–160 ms.

Apple adjusts both challenge frequency and the response window according to path quality.
Neither policy relaxes the standby freshness check.

## Android warm standby

The Android service starts with the requested exit. After 750 ms it checks the
weighted directory for another ready member of the same location and signed
two-gateway profile. The account service must approve both addresses in a
device-signed lease v2. A failed standby admission leaves the active exit
running. Retry normally takes 15 seconds. The first failed rebuild after
a promotion gets one earlier retry after 600–950 ms. Ordinary single-gateway clients continue
to use v1. The primary choice is not a command to switch whenever costs change.

The standby proves its pin, assignment and public exit through an isolated
socket. Only the active worker reads the OS tunnel. A manual switch to the
verified spare parks the active reader, promotes the spare and closes the old
worker after acknowledgement. There is no fixed wait on the old node. If
promotion fails the controller must join the failed reader before resuming
the original one. A lost gateway cannot guarantee continuity of existing
TCP flows across the change of public IP.

During the fast window, the Android owner normally sends controls every 125 ms, with the adaptive exceptions described above. The gateway still sends
about one heartbeat per second. The client tracks the monotonic send time
of the most recently acknowledged control. Hearing a heartbeat with an
unchanged acknowledgement does not prove the outbound path works. The
controller checks every 100 ms and applies the quality thresholds above
if the spare has evidence at most 1,200 ms old. These timings do
not extend the cryptographic session or lease. The original recovery path
remains necessary before admission, during renewal and when both exits fail.
Android starts rearming 250 ms after a manual or write-error switch,
650 ms after silent loss and 750 ms after initial connection. While warming there is no
two-second guarantee. A single delayed heartbeat can cause an unnecessary
switch on a high-jitter network.

### Network cost

Budget up to two live associations per eligible device, with one device
reservation. Relative to a steady one-per-second control cadence on one path,
an armed pair sends roughly five client controls per second on a steady
active Android link, nine at ordinary spacing or 21 during initial or
noisy sampling. Active Apple devices send roughly five. Both send two
while idle. Android aligns ordinary one-second sends to the next whole
second on the device monotonic clock. Admission and retry timers keep
their original deadlines. Both platforms
receive about two gateway controls per second, plus admission, retries and renewal. User traffic is
not duplicated. The Android control loop can wake ten times a second.
Measure battery, false switches, loss, gateway capacity and synchronized
reconnects before broad rollout. Profiles with more than two entries use
on-demand switching. No arbitrary third gateway can be reserved.

### London qualification on 17 December 2026

An Android API 35 emulator ran the Flutter debug app against the two
Node OS v0.10.0 gateways. A temporary expiring input rule dropped only
the enrolled device’s UDP port on its current gateway. An independent
Android UID used ordinary VPN routing to request the HTTPS trace from
1.1.1.1. The debug probe's recovery mode retries connect timeouts with
a 350 ms connect timeout. The table records elapsed host time from before
installing the rule through reading the first matching exit result. It
includes control overhead. These are individual upper bounds, not percentiles.

| From | To | First verified HTTPS exit, trial 1 | Trial 2 |
| --- | --- | ---: | ---: |
| London 01 | London 02 | 1.938 s | 1.590 s |
| London 02 | London 01 | 1.949 s | 1.543 s |

The VPN network handle stayed unchanged in samples. DNS and manual switching
also passed. Both gateways acknowledged revocation and the app blocked
traffic. The previous cold measurement used a slower DNS and HTTPS sampling
loop. The two series cannot establish a precise speedup. This test does not
establish packet-level leak protection, mobile radio performance or TCP
session survival.

### Adaptive repeat on the same London pool

| From | To | First verified HTTPS exit, trial 1 | Trial 2 |
| --- | --- | ---: | ---: |
| London 01 | London 02 | 1.903 s | 1.571 s |
| London 02 | London 01 | 1.657 s | 1.852 s |

All four trials started with traffic and a verified spare. Before the
second outbound trial the owner entered idle and resumed fast checks after
a probe. The promotion log appeared 1.255–1.397 s after the pre-rule
timestamp. The VPN handle stayed at 102, both expected public addresses
were observed and DNS probes passed. The median HTTPS upper bound was
1.755 s versus 1.764 s previously. Four trials do not establish a speedup
or a service guarantee. Both gateways acknowledged revocation, the issuer
retired the test certificate and both gateways reported 28 free slots.

## Apple warm standby

If the user selects a second gateway before a spare is ready, the provider
requests a standby lease for that gateway while retaining the current primary.
An in-progress verification for the selected gateway can serve the same request.
The candidate must answer a private exit check before parking and a fresh one
before promotion. Each phase sends immediately, then retries the same challenge
at 300, 720 and 1,700 ms if it is still pending. At four seconds the candidate
is discarded. Timers check the session, phase and challenge so a late callback
cannot cancel a later switch. No user packets go to the candidate during checks.

For manual qualification, confirm the selected plug-in path with
`pluginkit -m -v -i io.fortisnet.vpn.PacketTunnel`. Observe macOS VPN state
and the extension process throughout A → B → A. Verify a fresh external HTTPS
exit address at each step. The provider's `handoff` log category records proof
progress without packet contents or account identifiers. A direct connection
to each node in separate sessions does not qualify handoff.

Both Xcode targets compile [the same provider](../ios/PacketTunnel/PacketTunnelProvider.swift).
A standby requires an account-bound key, the same signed location, two
approved peers and fresh directory eligibility. The device signs the same
v2 lease as Android. The candidate has its own packet socket. It proves its
exit, then parks without reading user traffic. A user switch to a verified
spare can start immediately. A failed or expired candidate is discarded.
After promotion the client waits 250 ms for a manual switch or 650 ms for
automatic recovery before looking for a new spare. If that first lookup
or admission fails it retries once after 600–950 ms.
Further failures and loss of an established spare use 15 seconds. Admission
starts accelerated sampling on the owner. Aborting disables it again.
A change of transport or key renewal invalidates the pending handoff.

The current session owns both packet directions and the reported exit
until the final proof succeeds. The candidate consumes only probe replies
and discards unrelated packets. If the owner recovers while the automatic
confirmation is in flight, the spare can park again. A user-requested
switch still requires the fresh proof. Reconnection after a path outage
can consume an already scheduled retry immediately. Its original timer
then expires harmlessly. A path event cannot create a new retry budget.

Only the active tunnel uses accelerated control messages. The controller
schedules its next evaluation from the age of the last acknowledged send.
In the fast window at 1,400 ms it challenges the active exit inside the tunnel.
With five consecutive heartbeat intervals within 40 ms of one second,
zero measured loss and smoothed jitter at most 10 ms, it makes up to
four attempts spaced 75 ms apart and waits 300 ms in total. Otherwise
it normally makes up to five attempts spaced 100 ms apart. With incoming
heartbeat loss of at least 3% or jitter of at least 80 ms it makes up to ten
attempts spaced 50 ms apart. Fresh progress or a valid reply cancels the
suspicion. When the reply window expires (normally 500 ms) the client
may promote a spare whose progress
is at most 1,200 ms old. A valid challenge reply in the last 20 seconds
extends the reply window to 900 ms with up to nine 100 ms attempts to dampen oscillation. Both paths going
offline suppresses promotion. These are decision thresholds. Scheduling,
exit verification and application retries add time. Two seconds is a goal,
not a guaranteed bound. The six-second native expiry and ordinary
reconnection path still apply if no verified spare is available.

### Resource display

App CPU is the sum of user and system CPU time divided by elapsed monotonic
time between status samples. 100% means one logical core. Values may exceed
100%. Apple combines the app and packet extension and sums their physical
memory footprints. Android reports resident pages for the shared app and
service process. These operating system accounting methods differ. The app
reports MiB, resets on discontinuities and leaves CPU blank until the
second valid sample. Node CPU is the gateway's own reading. No additional
network telemetry is sent. The Mac menu bar uses the same chart data.

### Apple qualification, 17 December 2026

[Measurement protocol and results](apple-standby-measurements.md) cover
production policy replay, real encrypted loopback associations and energy
counters. Device battery and end-to-end Apple gateway tests remain open.

## What works today

The development app now exposes **Switch** while connected to a gateway with a second ready node in the same city. The native service checks the selected IP against the signed profile. Discovery alone cannot authorize a switch. A device with a single authorized server requires re-enrollment in a pool. Legacy enrollment requires matching client slots across the pair. The [local-v1 profile](connection-flow.md#direct-product-profile-for-staging) uses independent local adapters. Each gateway has a different server key. Manual handoff does not renew credentials. An overdue renewal must run first.

On [Apple](../ios/PacketTunnel/PacketTunnelProvider.swift), the incumbent continues forwarding through admission and both exit probes. After the final proof, the provider changes the packet owner on its serial queue while keeping the existing packetFlow read, routes and DNS. Failure leaves the incumbent in place if still available. Admission is bounded by 20 seconds. The initial probe has four seconds. A verified standby may stay parked until renewal or a path change. Promotion requires a fresh proof within four seconds.

On [Android](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt), a standby uses a separate datagram socket. [Standby admission](../android/app/src/main/kotlin/io/fortisnet/vpn/StandbyAdmission.kt) observes the active control channel for loss or renewal while verifying the candidate. The controller waits for the old worker to acknowledge M (park), then sends T (take the TUN) to the new worker. If promotion fails, U can resume the old worker only after the candidate exits and the old lease remains valid. Uncertain ownership enters bounded recovery. A successful switch closes the original lease. H parks the old owner during same-gateway renewal after the replacement has authenticated and offered the expected slot. These are local control commands, with no wire format change. Rebuild the native Android library together with the Kotlin app and the matching Node headers.

Both platforms send a randomized DNS TXT probe for whoami.cloudflare to 1.1.1.1 inside the candidate tunnel. The exact observed public IPv4 address must equal the candidate IP. The test is unsuitable for a gateway with a different NAT address or a resolver that blocks this query. A DNS reply is not an independently authenticated HTTPS receipt. macOS checks the observed address through the directory after switching. Android rechecks HTTPS availability. Use two independent test gateways before treating these transitions as release-qualified.

Run `sh tool/test-ios-wire.sh` on macOS. The [test](../tool/ios/Loopback.cpp) uses two loopback UDP endpoints with different server keys, a common renewed device identity and independent packet channels. It cancels one admitted candidate to simulate a rejected health check. It then checks A while a new B waits for admission, checks both directions on each endpoint at 64, 1280, 1360 and 1420 bytes, selects B, retires A and checks B again. Both AES-128-GCM and ChaCha20-Poly1305 passed on the development Mac.

The test selects a packet channel in the harness. It does not change OS routes, exercise a real outage, measure loss during continuous traffic, or test a public IP transition. Packet sizes are functional cases, not speed measurements.

## Target release behavior

1. **Request.** Show Switch on a different authorized server. Refresh directory readiness. Pass the target to the native owner, which verifies membership and the server pin independently. Serialize switches with automatic recovery and certificate renewal. If renewal would retire A's credential, finish renewal first.
2. **Prepare.** Create one candidate with a unique attempt ID, separate socket, control channel and packet queues. Keep A on the current routes and DNS. Use the existing authenticated slot and readiness sequence. Keep candidate traffic out of the user packet stream.
3. **Verify.** Send a fresh DNS query and an authenticated request for the observed exit IP solely through B. Check the expected exit, reply freshness and supported packet size. A normal app HTTPS request still goes through A, so it cannot certify B. Use a candidate-only probe path with a bounded deadline. Reject an incorrect response, timeout or expired grant, close B and keep A.
4. **Commit.** Swap the active packet owner on a serialized native queue. No two workers may read the OS adapter. Drop late inbound packets from A and never replay packets already sent. Check the new path again, then close A. Roll back only while A remains healthy and authorized. If both fail, suspend forwarding and enter bounded recovery.
5. **Cancel.** Explicit Disconnect invalidates both attempts, cancels recovery, stops workers and restores OS networking. Revocation disables all affected associations. Discard late callbacks by attempt ID. If A dies during preparation, keep traffic blocked until a candidate passes verification.

## User-visible behavior

* **Connect** keeps the UI in Connecting until authentication and routing succeed. Show protection as verified only after checking the exit. Offer a separate strict policy for blocking direct traffic during startup where the OS supports it.
* **Switch** shows the current exit and pending destination. On failure say “Still connected to London A” only if A remains healthy. Never silently switch countries.
* **Disconnect** is explicit permission to resume direct networking. Keep it available during preparation. Show Disconnected once the OS confirms teardown.
* **Existing flows** may reset when the public IP changes. Optional flow draining can keep existing flows on A for a short period while new ones use B, but it prolongs use of A. Do not drain after explicit disconnect, revocation or a request to leave an exit immediately. Preserving the same public IP through gateway loss would require a shared egress design.

## Efficiency and traffic health

* [Packet benchmark](packet-benchmark.md) covers 240 timed samples. Four remains the production cap. The Apple packet reader now reuses a serial-queue scratch buffer and copies accepted packets before handing them to the OS.
* Android managed sessions on API 29 and later use the local non-VPN link MTU at startup where available. The client reserves 80 bytes and clamps the inner value to 1280–1420. Unknown links keep 1420. This is a local hint only. Full path probing, black-hole recovery and authenticated size negotiation remain open.
* Native status events trigger reconciliation. The Android managed dashboard reconciles once a minute when disconnected. Chart updates run every two seconds during traffic or detected degradation and every ten seconds on a quiet tunnel. The instrumented lab keeps 500 ms. Mac status normally reconciles every 30 seconds disconnected and five seconds connected. The foreground directory refreshes every five minutes while disconnected. Connected clients recheck only relevant groups on demand.
* The directory flags sustained CPU pressure after three consecutive signed readings of 85% or higher. Two at 70% or lower clear it. A missing reading or a gap of at least 30 seconds resets history. Selection favors unflagged peers with fresh CPU samples. Healthy tunnels stay in place. Available slots and monitor measurements contribute to the ranking below. Client-specific RTT and loss remain separate measurements.

## Weighted selection

The directory computes a cost from 0 to 10,000 for each verified gateway.
Lower wins among eligible peers. A score cannot authorize an endpoint,
substitute a certificate or trigger a move away from a healthy tunnel.

| Signal | Maximum cost | Measurement |
| --- | ---: | --- |
| Round-trip time | 3,500 | Mean monitor DNS delay, capped at 250 ms |
| CPU | 2,500 | Latest reported utilization |
| Occupancy | 2,000 | Fraction of slots unavailable, including reserved slots |
| Probe loss | 1,500 | Fraction of three DNS requests per sample without a valid response |
| Health gaps | 500 | Fraction of the last ten minutes without fresh health evidence |

Network samples cover the last minute. Repeating a timestamp adds no
sample. The delay measures the monitor path through the exit and can differ
from the user's latency. Missing network measurements incur the full
network cost. A new directory process starts with no history and charges
the full health penalty for the first minute. The legacy 32-slot fallback
uses CPU and available slots and charges all other penalties.

For qualification, enroll a test device with both endpoints in its signed
profile. Confirm each exit independently over HTTPS, interrupt only the
emulator's active path and check for a change to the other authorized IP.
Check DNS and IPv6 while traffic is blocked and after recovery. Restore the
path and verify the healthy session stays in place.

## Open architecture work

Flow draining would require flow-level ownership, bounded lifetimes and immediate termination on revocation. The current single-owner switch deliberately closes A. Maintaining the same public address across hosts additionally requires an operator-controlled shared exit, compatible routing and NAT state continuity. A shared address alone cannot preserve established TCP sessions. No such deployment is configured.

## Release evidence

Use two independently provisioned gateways and physical devices. Test Wi-Fi, cellular, network changes, idle, small interactive packets, sustained upload, download and mixed duplex. Repeat with each cipher on supported hardware. Record time from request to verified B separately from the longest gap between delivered sequence-numbered packets. Count loss, duplicates, reorder, DNS failures, unexpected direct egress, active-flow resets, CPU, memory and energy. Include cancellation at every stage, a wrong pin, an authenticated gateway with broken internet, A failing first, both failing, renewal and revocation. Require zero unintended direct egress, no simultaneous TUN readers and no stale callbacks reclaiming the tunnel before enabling switching by default.

## Quality-aware repeat on 17 December 2026

The Android emulator ran the Flutter app with both London exits and an
isolated temporary account. The emulator clock was corrected before
testing because the directory rejected timestamps roughly ten seconds
ahead of the client. The directory freshness policy was unchanged.

| Direction | HTTPS trial 1 | HTTPS trial 2 |
| --- | ---: | ---: |
| London 01 to 02 | 1.820 s | 1.527 s |
| London 02 to 01 | 1.594 s | 1.555 s |

The same host-side timing method as above includes fault injection,
request retries and exit verification. The device recorded promotion
1.232–1.439 seconds after the pre-rule timestamp. DNS checks succeeded,
the VPN handle stayed at 102 and both gateways acknowledged revocation.
The emulator displayed nonzero loss and jitter as well as zero loss.
The failures were primary-only drops with a verified spare. The timing
goal does not cover an offline device, a stale spare or every network.

### Simulated false decisions

Each cell counts one-minute traces with at least one false promotion
decision out of 1,000. The two policies in each row used matching seeds
8101–9100. The Android replay assumes a fresh spare, 100 ms polls and
a 40–339 ms delivery delay with no packet loss. Its model differs from
the Apple model. Compare across columns within each row only.

| Controller and condition | Previous | Adaptive |
| --- | ---: | ---: |
| Android, jitter | 422 | 213 |
| Apple, active, 10% loss and 0–449 ms added delay | 14 | 8 |
| Apple, mixed, same severe loss | 13 | 8 |
| Apple, active, 800 ms uplink burst | 2 | 2 |
| Apple, mixed, same burst | 2 | 2 |

The other five Apple conditions yielded zero in each run. In the severe
active run, verification requests increased from 46,339 to 71,511 across
the traces. This trade-off needs device energy testing. Android still
makes frequent false decisions in the high-jitter replay. The Apple
hard-loss model allowed a decision at 1,900 ms for all 1,000 tested
fresh spare ages on a noisy path without a recent successful challenge.
That result excludes actual network I/O and exit verification.

Run the Android tests and build the Swift simulator as described in
[Apple standby measurements](apple-standby-measurements.md), then run
these comparisons from the Flutter checkout.

```sh
(cd android && ./gradlew :app:testDebugUnitTest)
build/standby-sim 8101 --fixed
build/standby-sim 8101
build/standby-sim 8101 --fixed --mixed
build/standby-sim 8101 --mixed
```

## Android acknowledgement timing follow-up

Run `(cd android && ./gradlew :app:testDebugUnitTest)` and inspect the
[policy replay](../android/app/src/testDebug/kotlin/io/fortisnet/vpn/StandbyPolicyTest.kt).
Each cell counts traces with at least one false decision per 1,000
one-minute traces. The gateway stays healthy, with no dropped packets.
Only reply delivery delay varies. The spare's acknowledgement age is
500 ms. Each row replays identical inputs for the previous adaptive
policy and the new policy. Independent polls randomize the 100 ms timer
offset relative to the 250 ms client send cycle.

| Delay | First seed | Poll offset | Previous | New |
| --- | ---: | --- | ---: | ---: |
| 40–339 ms | 8101 | Fixed | 213 | 0 |
| 40–339 ms | 21101 | Fixed | 246 | 0 |
| 40–339 ms | 41101 | Independent | 196 | 1 |
| 40–489 ms | 31101 | Fixed | 700 | 473 |
| 40–489 ms | 51101 | Independent | 647 | 461 |

The 40–489 ms scenario still has frequent false decisions. The upper
bound on waiting for delayed replies trades tolerance for recovery speed.
In 6,100 simulated hard cuts with a healthy spare, varying the poll phase
and delaying the last reply by 0–600 ms gave a worst decision time of
1,709 ms. This excludes application retries, scheduling stalls and exit
verification.

### London repeat with real HTTPS

The first revision used the receipt check on all active paths. One of
four host-side HTTPS measurements reached 2.027 s. The final revision
added the shorter stable-path wait and repeated the same experiment.

| Direction | First revision, seconds | Final revision, seconds |
| --- | --- | --- |
| London 01 to 02 | 2.027, 1.852 | 1.989, 1.840 |
| London 02 to 01 | 1.914, 1.893 | 1.868, 1.632 |

In the final Android emulator run the promotion log appeared 1.262–1.466 s
after the device timestamp recorded before injecting each outage. DNS
checks passed and the VPN handle remained 103. Real London trials used
primary-only outages with a verified spare. The high jitter was simulated
separately. Four successful HTTPS recoveries with an 11 ms minimum margin
do not establish a two-second guarantee on physical devices.

## Android extreme jitter and London retest, 17 December 2026

The final controller evaluates the two deadlines above. It uses the active
association's existing heartbeat window. Measuring its size requires no
additional gateway traffic. The previous policy is frozen in the Android
unit test for paired comparisons. Run from the Flutter checkout with
`(cd android && ./gradlew :app:testDebugUnitTest)`. The XML report for
`StandbyPolicyTest` contains the per-seed results.

Each trace covers one simulated minute with a healthy primary and a
verified spare whose acknowledgement age is 500 ms. The model sends
controls every 250 ms and gateways reply once per second. It adds uniform
delay to each reply. A trace counts once if a decision to promote occurs.
The previous controller polls every 100 ms. The revised controller can
shorten the final poll. These are deterministic regression tests, including
traces used for tuning. They do not model all radio or scheduler behavior.

| Delivery delay | First seed in each set of 1,000 | Previous | Revised |
| --- | --- | ---: | ---: |
| 40–339 ms | 8101, 21101, 41101, 81101, 101101 | 3 / 5,000 | 4 / 5,000 |
| 40–489 ms | 31101, 51101, 71101, 91101 | 1,881 / 4,000 | 1 / 4,000 |
| 40–589 ms | 61101 | 865 / 1,000 | 751 / 1,000 |

Seeds starting at 41101 and above randomize the poll offset. In the
last two additional sets, 91101 gave 479 versus 1 and 101101 gave 1
versus 1. A 450 ms allowance covers the middle range by construction.
The widest range still often exceeds it. Increasing timeouts further
would leave less time for application recovery. The hard-cut simulation
varied the final reply delay from 0 to 600 ms and poll offsets from 0
to 99 ms. Maximum decision times were 1,340 ms for stable paths and
1,750 ms for uncertain paths, assuming an available spare.

### Live Android emulator

Earlier development trials included two HTTPS recovery measurements
above two seconds (2.247 and 2.206 s). After revising the quiet-path
criteria and removing temporary timing diagnostics, the final debug
build completed six consecutive primary-only outages. The temporary
rule affected only the test account's assigned UDP port. Times are
host-side upper bounds from before installing the drop rule to reading
a successful HTTPS result with the expected new public IP.

| Direction | First | Second | Third |
| --- | ---: | ---: | ---: |
| London 01 to London 02 | 1.550 s | 1.528 s | 1.498 s |
| London 02 to London 01 | 1.506 s | 1.573 s | 1.897 s |

Median verified recovery was 1.539 s. The promotion log appeared
1.099–1.343 s after the device timestamp before each outage. DNS checks
passed, network handle 107 stayed active and both gateways acknowledged
revocation. These London trials used natural network conditions. Extreme
jitter was simulated separately. The slowest trial left 103 ms of margin.
The results do not guarantee a particular recovery time on a physical
phone, during a shared outage or with a stale standby.

## Android 40–589 ms follow-up, 17 December 2026

The previous Android policy (VPN commit `17c00a0`) sent one control every
250 ms during active standby. In a healthy one-second gateway cycle, replies
delayed by 40–589 ms can arrive up to 1,549 ms apart. The older 1,450 ms
receipt deadline could therefore expire before the next reply. The gateway
could also acknowledge a request that was already 249 ms old at the time
of its previous reply. The next reply could arrive 1,838 ms after that
request, exceeding the independent 1,750 ms send deadline.

The Android owner now sends every 125 ms while armed and active. With
integer millisecond timing, no loss and no uplink delay, the corresponding
worst send age is 1,000 + 124 + 589 = 1,713 ms. Adding 25 ms of uplink
delay raises this to 1,738 ms. The 1,750 ms send limit stays in place.
The uncertain-path receipt deadline is now 1,560 ms. These bounds explain
the modeled result only. Scheduling stalls, late uplink delivery, other
policy branches and loss can invalidate them. The worker retains 64 send
timestamps to cover the six-second timeout. The cost is four additional
small controls per second on the active Android owner. Idle and spare
cadences are unchanged. Physical battery impact has not been measured.

### Paired simulations

Run `(cd android && ./gradlew :app:testDebugUnitTest)` from the Flutter
checkout. The [Android test](../android/app/src/testDebug/kotlin/io/fortisnet/vpn/StandbyPolicyTest.kt)
freezes the preceding active policy and replays identical arrivals with
separate send and poll schedules. Each cell counts one-minute traces
with at least one false decision. The spare's age is 500 ms. The model
has no drops or common outages. Only the specified row adds uplink delay.

| Reply delay | First seeds | Previous | Revised |
| --- | --- | ---: | ---: |
| 40–339 ms | 8101, 21101, 41101, 81101, 101101 | 4 / 5,000 | 3 / 5,000 |
| 40–489 ms | 31101, 51101, 71101, 91101 | 1 / 4,000 | 2 / 4,000 |
| 40–589 ms, original | 61101 | 751 / 1,000 | 0 / 1,000 |
| 40–589 ms, additional | 111101, 121101 | 1,474 / 2,000 | 0 / 2,000 |
| 40–589 ms, 25 ms uplink | 131101 | 798 / 1,000 | 0 / 1,000 |
| 40–689 ms | 141101 | 987 / 1,000 | 645 / 1,000 |

The wider range still exceeds the model's timing budget. Zero observations
in the target range cannot establish a zero failure rate. In separate
hard-cut tests the maximum modeled decision times with an already armed
fresh spare were 1,280 ms on stable and 1,750 ms on uncertain paths.

### London primary-only outages

An early build switched without an injected outage 861 ms after standby
admission. The final policy gives each newly admitted spare a 1,250 ms
settling period and allows additional timing margin on quiet paths. The
final Android emulator log showed exactly six promotions for six induced
outages and a verified spare again after the last switch.

| Direction | Trial 1 | Trial 2 | Trial 3 |
| --- | ---: | ---: | ---: |
| London 01 to London 02 | 1.490 s | 1.846 s | 1.645 s |
| London 02 to London 01 | 1.528 s | 1.572 s | 1.500 s |

The median host-side upper bound to the expected HTTPS exit was 1.550 s.
Promotion timestamps were 1.135–1.278 s after the pre-rule timestamps.
Network handle 103 persisted, DNS succeeded and both gateways confirmed
revocation. London used natural network conditions. The synthetic jitter
was tested independently. These six observations do not establish a
two-second end-to-end bound under injected jitter or on a physical phone.

## Android 40–689 ms retest, 17 December 2026

Only Android's uncertain-path timing changed. The previous build
(`064c5d6`) already sent active controls every 125 ms. The revised
controller keeps that cadence, the quiet-path deadlines, the rearm
interval and the spare freshness check.

With one gateway reply per second and uniform 40–689 ms delivery delays,
two healthy arrivals can be 1,000 + 689 − 40 = 1,649 ms apart. The earlier
1,560 ms receipt deadline could expire first. Now it is 1,660 ms. With
25 ms of uplink delay and up to 124 ms between the latest delivered
request and the gateway's cycle, the age of the acknowledged request
just before the next reply can reach 1,000 + 689 + 25 + 124 = 1,838 ms.
The send deadline is 1,840 ms for such replies. The request-to-reply
time itself can reach 838 ms in this model. Above 840 ms we retain the
shorter 1,750 ms deadline to limit stalls after an uplink outage.

### Paired simulations

Run `(cd android && ./gradlew :app:testDebugUnitTest)` from the Flutter
checkout. [StandbyPolicyTest](../android/app/src/testDebug/kotlin/io/fortisnet/vpn/StandbyPolicyTest.kt)
compares the previous and current controllers against identical arrivals.
Each cell counts simulated one-minute traces with at least one false
decision. All use a healthy spare with 500 ms ACK age, no drops and zero
uplink delay unless specified. The delivery delay varies per reply.

| Reply delay | First seeds | Previous | Revised |
| --- | --- | ---: | ---: |
| 40–339 ms | 8101, 21101, 41101, 81101, 101101 | 3 / 5,000 | 3 / 5,000 |
| 40–489 ms | 31101, 51101, 71101, 91101 | 2 / 4,000 | 2 / 4,000 |
| 40–589 ms, including one set with 25 ms uplink | 61101, 111101, 121101, 131101 | 0 / 4,000 | 0 / 4,000 |
| 40–689 ms, original | 141101 | 645 / 1,000 | 0 / 1,000 |
| 40–689 ms, additional | 151101, 161101 | 1,329 / 2,000 | 1 / 2,000 |
| 40–689 ms, 25 ms uplink | 171101 | 783 / 1,000 | 0 / 1,000 |
| 40–689 ms, 50 ms uplink | 181101 | 916 / 1,000 | 100 / 1,000 |
| 40–789 ms | 191101 | 1,000 / 1,000 | 627 / 1,000 |

The wider delay and longer uplink tests expose the limits of these
deadlines. In separate hard-cut simulations, 100 polling phases and 101
final-reply delays produced maximum decision times of 1,280 ms for
stable paths and 1,840 ms for uncertain paths. The latter leaves only
160 ms for scheduling and application recovery within two seconds.

### London HTTPS recovery

The Flutter Android debug app ran on the disposable emulator. Each
primary-only outage affected the temporary account's UDP port. As in
earlier trials, the host timed from before installing the rule until
reading an independent HTTPS result with the expected public IP.

| Direction | Trial 1 | Trial 2 | Trial 3 |
| --- | ---: | ---: | ---: |
| London 01 to 02 | 1.495 s | 1.623 s | 1.532 s |
| London 02 to 01 | 1.581 s | 1.621 s | 1.530 s |

Median verified recovery was 1.557 s rounded to milliseconds. Promotion
log entries appeared 1.152–1.242 s after the device timestamps taken
before the cuts. Network handle 102 persisted, DNS passed and all six
promotions corresponded to induced outages. The standby rearmed after
the final switch. Both gateways acknowledged revocation. London used
natural network conditions. These measurements do not establish a
two-second HTTPS bound under simulated jitter or on a physical phone.

### Android 40–789 ms reply delay with a 50 ms uplink, 17 December 2026

A gateway replies once a second. With 125 ms request spacing, the age of
the last acknowledged request just before the next healthy reply can
reach 1,000 + 124 + 50 + 789 = 1,963 ms. With 50 ms spacing that becomes
1,888 ms, leaving 12 ms before the noisy-path deadline. This calculation
assumes integer milliseconds, regular sends and no packet loss. The
timestamp ring now retains 128 sends to cover six seconds at 20 Hz.
Physical-device energy cost remains unmeasured.

StandbyPolicyTest compares c7db4f8 with the revised policy under identical
seeded reply sequences. Each trial models a healthy minute with uniform
independent delays, zero loss and a verified spare aged 500 ms. A trial
counts once if the controller would promote unnecessarily. The sender
uses only quality estimates already available at transmission time.

| Reply delay | Uplink | Trials | Previous | Revised |
| --- | ---: | ---: | ---: | ---: |
| 40–339 ms | 0 ms | 5,000 | 3 | 4 |
| 40–489 ms | 0 ms | 4,000 | 2 | 3 |
| 40–589 ms | 0 or 25 ms | 4,000 | 0 | 1 |
| 40–689 ms | 0 or 25 ms | 4,000 | 1 | 1 |
| 40–689 ms | 50 ms | 1,000 | 100 | 0 |
| 40–789 ms | 0 ms | 1,000 | 627 | 0 |
| 40–789 ms | 50 ms | 3,000 | 2,770 | 12 |
| 40–789 ms | 75 ms | 1,000 | 989 | 122 |
| 40–889 ms | 50 ms | 1,000 | 999 | 983 |

The combined target used seed groups 201101, 211101 and 221101 with
2, 6 and 4 affected trials respectively. The observed reduction was
99.57%. Several milder cases gained one false switch each. Performance
deteriorates sharply outside the tested delay budget. The delayed final
reply sweep covered 100 polling offsets and 101 final delays. Worst
modeled promotion times were 1,280 ms with stable history and 1,900 ms
with uncertain history. The latter leaves only 100 ms for scheduling
and application recovery to meet a two-second end-to-end goal.

The first London run recorded 1.555, 2.224 and 1.629 s from London 01
to 02 and 1.573, 1.577 and 1.552 s in reverse. The slowest promotion
appeared after 1.854 s. This motivated the intermediate deadline for
moderate variation with a short round trip. These timings alone cannot
identify the exact cause of the outlier.

Final Flutter Android emulator run, using natural London network conditions
and a verified spare. Each temporary UDP drop affected only the test
device on its active gateway. Times are conservative upper bounds from
just before inserting the rule until the host saw a separate Android
app confirm the expected public IP over HTTPS, including retries and ADB.

| Direction | Trial 1 | Trial 2 | Trial 3 |
| --- | ---: | ---: | ---: |
| London 01 to 02 | 1.505 s | 1.507 s | 1.520 s |
| London 02 to 01 | 1.582 s | 1.509 s | 1.548 s |

Median verified recovery was 1.515 s rounded to milliseconds. Promotion
logs appeared 1.072–1.252 s after the pre-cut device timestamps. Network
handle 103 persisted. DNS passed, the standby rearmed and both gateways
acknowledged revocation. The six final cuts did not inject the simulated
delays. Physical mobile performance under those delays remains unverified.

## Location-scoped directory and exit verification, 17 December 2026

The [shared Flutter cache](../lib/Service/directory_cache.dart) stores
a gateway ID, location and public gateway IPv4 for up to 24 hours in
the application cache directory. The OS may evict the file. The list
is bounded to 256 entries and 64 KiB. Cached rows have no live load,
availability, client IP or access grant. Connect rechecks a saved row
against the live directory and native device profile. A successful
empty global response replaces the saved list.

| Event | Network work |
| --- | --- |
| Cold start while disconnected | Show saved hints and request the current list |
| Disconnected in foreground | Refresh every five minutes and on resume |
| Healthy connected session | No periodic global listing. Verify public IP independently via GET /api/ip |
| First report of ≥5% control loss or ≥80 ms jitter | Refresh the active location, with a 30-second cooldown and no repeats while continuously degraded |
| Country expansion or selection | Recheck that country. Other groups remain saved |
| Preparing a replacement or recovering without a spare | Native Android and Apple clients look up the configured primary location via /api/nodes/near/{ipv4} |
| Promoting a verified spare | No directory fetch required to promote |
| Disconnect completes | Refresh the whole list. macOS allows a transient DNS retry |

The signed profile still constrains automatic recovery to the same
location, which can be narrower than a country. A Warsaw user can
browse Germany explicitly. A healthy Warsaw tunnel never needs a
periodic German listing. No geography was fabricated for these tests.
Only London was available for live failover. Other groups were covered
by automated fixtures.

The directory recomputes eligibility on every request. A background
pass also reconciles every 20 seconds. London monitors already collect
health more frequently. Conditional responses include current server
time and source IP. The in-memory validators cover each listing
including signed heartbeat times. A 304 saves the response body only
while the representation stays unchanged. In a live sample the
two-entry directory body was 437 bytes, one health record was 256
bytes, the IP response was 64 bytes and the 304 body was empty.
These sizes exclude HTTP, TLS and packet overhead.

### London regression test

The Android Flutter debug APK used an enrolled temporary device, a
verified standby and the updated directory. The fault injector dropped
only the test slot's UDP traffic on the active gateway. Before each cut
the second app checked HTTPS exit and DNS. The clock starts before rule
installation and ends when the host reads the independent HTTPS result
containing the new public IPv4. This includes Android launch, retries,
TLS and instrumentation overhead. The final exit and DNS were checked
again after the sixth cut.

| Direction | Trial 1 | Trial 2 | Trial 3 |
| --- | ---: | ---: | ---: |
| 138.68.172.190 → 157.245.44.97 | 1.577 s | 1.817 s | 1.586 s |
| 157.245.44.97 → 138.68.172.190 | 1.548 s | 1.612 s | 1.542 s |

The median was 1.582 s versus 1.515 s in the earlier six-cut run.
The maximum rose from 1.582 s to 1.817 s. All six trials finished
below two seconds. Promotion log timestamps fell 1.140–1.253 s after
the corresponding pre-cut device timestamps. The VPN network handle
remained 103 and the standby rearmed. Six natural-network trials cannot
establish a tail latency guarantee or attribute the difference to caching.

### Android resource comparison

The previous APK came from ac15913. Both builds used the same ARM64
Flutter debug emulator, service identity, London 01 owner, London 02
standby and updated API. Each foreground window began a few seconds
after standby verification. We left the connected dashboard open,
without a user download or forced outage. Android still transmitted
tunnel controls and performed exit checks. This measures connected
overhead, not maximum tunnel throughput.

Read process user and system ticks from /proc/PID/stat at 100 Hz.
Divide CPU seconds by elapsed seconds for average use of one core.
Force a netstats poll at both boundaries and subtract the VPN UID's
foreground tag-zero receive plus transmit bytes. Keep the Wi-Fi and
virtual VPN accounting separate because they overlap. Android's
attribution may include forwarded system traffic. Two short pairs
cannot isolate the effect of caching from scheduling, retries and
other network variation.

The independent probe retained foreground focus after the final cut.
We excluded that subsequent background window from the comparison.
Android activity logs confirmed the focus change. Both measured pairs
use the original build first and a fresh launch of the new build second.
The extra overlapping samples used to align standby start times are
not independent observations.

| Foreground run | Seconds | Wi-Fi bytes | VPN interface bytes | Process CPU seconds | BatteryStats UID delta (modelled mAh) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Previous 1 | 125 | 103,294 | 35,445 | 3.59 | 0.00102 |
| Scoped 1 | 125 | 88,025 | 25,451 | 3.06 | 0.00153 |
| Previous 2 | 125 | 94,992 | 35,143 | 4.32 | 0.02136 |
| Scoped 2 | 125 | 72,124 | 25,235 | 3.47 | 0.00680 |

Across 250 seconds per build, Wi-Fi traffic fell from 198,286 to
160,149 bytes (19.2%). VPN interface traffic fell from 70,588 to
50,686 bytes (28.2%). Process CPU time fell from 7.91 to 6.53 seconds
(17.4%), or 3.16% to 2.61% of a single core.

Battery savings remain unknown. The first pair's modelled value rose
and the second pair's fell. The emulator assigns zero current to Wi-Fi
transmit and receive. Its screen attribution advanced by 0.0199 mAh
during one 125-second window and zero during another. The simulated
charge counter provides no physical discharge measurement. Repeat on an
unplugged handset with a fixed screen brightness, controlled traffic,
alternating build order and longer windows before making a battery claim.

An offline Android cold launch with no default network showed both
London addresses and marked CPU unavailable. Both gateways acknowledged
the temporary credential revocation. No test firewall rules remained.

## Android radio scheduling experiment, 17 December 2026

The Android worker uses a common monotonic deadline for idle controls
and a short series of probes ahead of a stable gateway's next sample.
Only a fresh, authenticated, advancing ACK can start the pause. It
must refer to a timestamped fast control. A missing ACK cannot start
a new pause. No user packet, lease check or failover decision waits
for the next control. The Android controller still polls separately.

### Timing checks

The test sweeps 151 round-trip times from 0 through 150 ms and 81
gateway offsets from −40 through +40 ms. An earlier schedule starting
at 600 ms and spacing controls 125 ms apart failed the deadline check.
At 720 ms plus three 80 ms gaps the final eligible request is at most
229 ms old in the sweep. Adding a subsequent 1,040 ms reply interval
stays below 1,280 ms. This calculation assumes integer milliseconds,
regular scheduling and no packet loss. It does not bound OS scheduling
delays or the independent HTTPS request.

During qualification, 50 ms uplink + 44 ms reply + 124 ms phase can
reach 218 ms even on a quiet link. A 200 ms qualification threshold
could keep the worker at its old rate for a full minute. The revised
220 ms threshold concerns scheduling alone. In 2,000 simulated healthy
minutes with 40–44 ms replies and either 0 or 50 ms uplink delay, the
maximum was 313 owner controls including warm-up, with zero false
promotions. The 40–789 ms reply and 50 ms uplink replay still recorded
12 affected trials in 3,000. These are simulations, separate from the
London experiments.

### Measuring traffic and wakeup opportunities

Capture only a disposable test emulator during an enrolled session.
Filter offline to the two approved gateway addresses and the temporary
slot's UDP port. Keep timestamps, direction and UDP lengths only.
Run the [summary helper](../tool/radio_bursts.py) on the filtered
metadata. An example for the dedicated test slot is shown below.

```sh
tcpdump -tt -nn -r capture.pcap 'udp port 41202 and (host 138.68.172.190 or host 157.245.44.97)' |
  python3 tool/radio_bursts.py 138.68.172.190 157.245.44.97
```

A burst begins after a gap of at least the chosen threshold. The
first packet starts a burst. For the separate activity estimate, take
the union of intervals starting at each packet and ending one threshold
later. Overlapping intervals count once. Neither quantity measures
physical radio state, CPU wake locks or battery discharge. A long lull
can both reduce covered time and create another burst.

### London verification

The comparison used the previous Android build at VPN commit
`739dc89` with FortisWire `7d9fc25` and the new build with
FortisWire `a9a5108`. Both used the same isolated ARM64 Android
emulator, device slot and two real London gateways. Neither gateway
was updated. The temporary fault rule blocked only that device slot
on the active gateway. The time below runs from just before applying
the rule to reading an independent app's HTTPS result with the
expected public exit address. It includes launch, retries and ADB.

| Direction | Trial 1 | Trial 2 | Trial 3 |
| --- | ---: | ---: | ---: |
| London 01 to 02 | 1.493 s | 1.246 s | 1.234 s |
| London 02 to 01 | 1.546 s | 1.548 s | 1.189 s |

Median verified recovery was 1.370 s, compared with 1.582 s in the
previous directory experiment. Promotion logs appeared 0.800–1.273 s
after the pre-rule device timestamps. Network handle 104 persisted,
all DNS checks passed, six cuts produced six promotions and the
standby rearmed. The observed maximum was 1.548 s. Gateway phase and
network timing vary between runs. Six observations cannot establish
a universal two-second bound or a causal improvement in latency.

### Repeated HTTPS workload

Each build ran two sets of twelve independent HTTPS exit checks with
a three-second pause after each check. Both builds verified 24/24
expected public IPs. Each build accumulated 87 seconds at one-second
measurement resolution. An attempted ICMP workload was denied by
Android and excluded. The first baseline set overlapped standby renewal.
Response sizes and unrelated traffic varied. The Wi-Fi counters below
cover the VPN UID, while the packet timing analysis includes all
datagrams observed on that device's two gateway ports.

| Metric, both sets combined | Previous | Revised |
| --- | ---: | ---: |
| Outbound gateway datagrams | 1,107 | 693 |
| Outbound 29-byte UDP payloads, consistent with controls | 776 | 433 |
| Wi-Fi bytes attributed to VPN UID | 90,701 | 62,607 |
| VPN process CPU seconds | 1.93 | 2.26 |
| Bidirectional bursts at 20 ms | 970 | 644 |
| Bidirectional bursts at 50 ms | 679 | 413 |
| Bidirectional bursts at 100 ms | 472 | 132 |
| Bidirectional bursts at 200 ms | 2 | 124 |
| Bidirectional bursts at 500 ms | 2 | 38 |
| Covered time at 100 ms | 73.916 s | 43.713 s |
| Covered time at 200 ms | 85.912 s | 56.376 s |

The new schedule left longer quiet gaps. At 100 ms it produced 72.0%
fewer bursts. At 200 ms, the previous stream was nearly continuous
and the new one repeatedly crossed the threshold. A modem sleeping
after that gap might wake more often while spending less time active.
The 0.33 additional process CPU seconds correspond to about 0.38
percentage points of one core. No physical battery conclusion follows
from these observations.

### Foreground dashboard comparison

Two 125-second windows per build began about 13 seconds after standby
verification with the VPN dashboard visible. Automatic exit checks
and normal Android background traffic remained enabled. Both builds
used London 01 with London 02 as standby. Process CPU time sums user
and system ticks at 100 Hz. Wi-Fi totals use the VPN UID's foreground
receive and transmit bytes after forcing a network stats poll. The
last window straddled two Android accounting buckets, contributing
54,093 and 17,957 bytes respectively. Virtual interface counters overlap
the physical interface and are excluded from these Wi-Fi totals.

| Run | Wi-Fi bytes | CPU seconds | Outbound gateway packets | 50 ms bursts, both directions |
| --- | ---: | ---: | ---: | ---: |
| Previous 1 | 95,887 | 2.92 | 873 | 752 |
| Revised 1 | 71,301 | 3.28 | 504 | 325 |
| Revised with background transfer | 618,851 | 3.59 | 3,874 | 439 |
| Previous 2 | 85,643 | 3.23 | 759 | 721 |
| Revised replacement | 72,050 | 3.14 | 413 | 356 |

The additional revised run included 10,237,325 bytes of gateway UDP
payload, including 6,802 inbound 1,447-byte datagrams. It was excluded
from the light-traffic comparison after observing the transfer. The
replacement followed the second baseline. This was an exploratory test
with variable background traffic, not a randomised experiment.

| Matched light-traffic windows, 250 s each | Previous | Revised |
| --- | ---: | ---: |
| Wi-Fi bytes | 181,530 | 143,351 |
| Process CPU seconds | 6.15 | 6.42 |
| Outbound gateway packets | 1,632 | 917 |
| Outbound 29-byte UDP payloads | 1,451 | 813 |
| Bidirectional bursts at 20 ms | 1,765 | 872 |
| Bidirectional bursts at 50 ms | 1,473 | 681 |
| Bidirectional bursts at 100 ms | 1,119 | 380 |
| Bidirectional bursts at 200 ms | 226 | 325 |
| Bidirectional bursts at 500 ms | 106 | 240 |
| Covered time at 100 ms | 150.881 s | 71.006 s |
| Covered time at 200 ms | 195.662 s | 105.513 s |

Wi-Fi bytes fell 21.0%. CPU time rose 4.4% overall, from 2.46% to
2.57% of one core, with the direction changing between pairs. There
is no evidence of CPU savings. Physical radio wakeups and battery
consumption remain unmeasured. The emulator reports zero current for
Wi-Fi transmit, receive and idle. Use a physical phone with modem
state counters and independent energy measurements to qualify these
trade-offs on Wi-Fi and cellular.

Both gateways acknowledged temporary device revocation. The issuer
retired its certificate, both locations reported their original 28
free slots, and the temporary fault rules and packet captures were removed.

## Android event-driven dashboard (17 December 2026)

The managed dashboard reads a snapshot on launch, resume, profile changes
and VPN state transitions, including promotion between active gateways.
Repeated notifications during an outstanding read share a follow-up read.
The foreground fallback is 60 seconds when down or denied, five seconds
for transitional or blocked states and two seconds on a read error.
Suspension cancels the timer. Lab instrumentation still uses 500 ms.

The chart normally samples every two seconds. Unchanged byte counters
on the same healthy association allow a ten-second interval. This fits
the chart's 15-second limit between samples. Once two snapshots agree,
the Android controller reuses an existing owner sample to signal the
first increase in either direction. It ignores older samples and other
associations. No new timer, packet or thread is required. If a spare is
unavailable, the ten-second chart fallback still applies. Observed loss
of at least 5% or jitter of at least 80 ms keeps the two-second interval.

The dashboard caps its next wait at the remaining exit-proof lifetime
(60 seconds on success, ten on failure). A changed gateway or association
invalidates the previous proof. Verify the public exit independently of
tunnel readiness. A quiet chart does not slow failure detection. The
controller reads spare counters through JNI only when the existing
deadline permits promotion, then rechecks freshness before cutover.

### Test method

Compare Android debug builds on the same ARM64 emulator with FortisWire
`a9a5108`. Alternate VPN `b70276e` and this revision. Start each
125-second foreground observation about 13 seconds after London 02 is
ready as standby for London 01. Keep automatic exit checks and ordinary
background traffic enabled. Sum process user and system ticks (100 Hz)
and take deltas of the VPN UID's foreground Wi-Fi RX and TX counters.
Exclude virtual interface counters. Count encrypted gateway packets
and group bidirectional packets at a 50 ms gap using `tool/radio_bursts.py`.

| Build and run | Elapsed (s) | CPU (s) | Wi-Fi bytes | Outbound packets | 50 ms bursts |
| --- | ---: | ---: | ---: | ---: | ---: |
| Previous 1 | 125 | 2.73 | 72,845 | 486 | 519 |
| Event-driven 1 | 126 | 1.41 | 72,939 | 512 | 542 |
| Previous 2 | 125 | 3.17 | 69,978 | 461 | 372 |
| Event-driven 2 | 125 | 1.36 | 62,961 | 392 | 308 |

Over 250 and 251 measured seconds respectively (whole-second clock),
process CPU time fell from 5.90 to 2.77 seconds, down 53.1%. That
corresponds to 2.36% and 1.10% of one core. Wi-Fi bytes fell from
142,823 to 135,900 (4.8%). Bursts fell from 891 to 850. Both network
measures increased slightly in the first pair. Traffic varied and
two pairs cannot establish consistent bandwidth or radio savings.

In the second pair, mean process RSS rose from 433.0 to 471.8 MiB
(four samples at 30-second intervals). The first revised run averaged
418.2 MiB. There was no matching first baseline RSS capture. RSS
includes shared mappings and debug runtime memory. Repeat with a
release build and a physical phone before drawing memory or battery
conclusions. No physical power or modem wakeups were measured.

### Active London failover

The same enrolled emulator used London 01 (`138.68.172.190`) and
London 02 (`157.245.44.97`). After verifying the spare, check DNS and
the current exit in an independent Android app. Drop only the test
slot's UDP traffic on its owner. Measure from before rule installation
through reading the expected new public IP over HTTPS, including ADB
and retries. Remove the rule and wait for standby verification before
reversing direction.

| Direction | Trial 1 | Trial 2 | Trial 3 |
| --- | ---: | ---: | ---: |
| London 01 to 02 | 1.240 s | 1.508 s | 1.634 s |
| London 02 to 01 | 1.172 s | 0.891 s | 1.214 s |

All six cuts promoted the spare, kept Android network 105 and reached
the expected public exit. DNS passed before each cut and after the last.
The standby rearmed after the sixth promotion. Median verified recovery
was 1.227 s and the maximum was 1.634 s, compared with 1.370 s and
1.548 s in the earlier radio tests. The native promotion log followed
the pre-rule device timestamp by 0.504–1.318 s. Six active trials do
not establish a worst-case bound for mobile networks or idle sessions.

Both gateways acknowledged revocation, the issuer retired the test
certificate and both directory entries returned to 28 free slots.
The temporary firewall rules and raw packet captures were removed.

## Flutter dashboard rendering (17 December 2026)

Android now publishes counters to a panel-local listener. Route, proof and
degraded-link transitions still reach the directory. The shared mobile
theme is reused. The globe has its own repaint boundary. Rotation, size,
loaded geography or a changed marker layout invalidate the map. Pin
selection and hit testing remain separate. The traffic plot caches a
single normalised series until the next accepted observation or reset.
An identical timestamp and byte counters no longer erase the CPU reading.

Widget tests check that the directory widget survives counter updates,
that degraded and recovered links propagate, that rotating the globe
repaints it and that a changed or reset series replaces the plot.

### Four foreground measurements

Repeat the previous method with VPN `0488f30` as the baseline. Alternate
the two ARM64 debug APKs on one FortisLab emulator. Each window lasted
125 seconds. Average four process RSS readings at 30, 60, 90 and 120
seconds. Keep all windows, including the disrupted fourth run.

| Run | CPU seconds | Mean RSS (MiB) | Mean anonymous RSS (MiB) | Wi-Fi bytes | Outbound UDP packets | 50 ms bursts |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Previous 1 | 1.63 | 288.1 | 173.4 | 84,111 | 538 | 486 |
| Revised 1 | 1.56 | 432.8 | 229.5 | 72,160 | 500 | 389 |
| Previous 2 | 1.38 | 448.7 | 233.9 | 62,760 | 389 | 443 |
| Revised 2 | 3.21 | 445.6 | 232.4 | 112,705 | 569 | 390 |

The fourth window contained an unplanned promotion. In the capture,
the longest gaps between incoming gateway datagrams were 5.52 s
(London 01) and 9.96 s (London 02). The worker logged a heartbeat or
lease failure and then restored standby. These observations do not
identify the cause. The first controlled outage followed this window.

### Additional matched restarts

Both builds later experienced unplanned promotions. The emulator lost
validated Wi-Fi, even with the VPN disconnected. We restarted the
emulator separately before each build for a third pair. A baseline
promotion and standby recovery occurred during warm-up, before its
measurement window. There were no promotions inside either window.

| First app after boot | CPU seconds | Mean RSS (MiB) | Mean anonymous RSS (MiB) | Wi-Fi bytes | Outbound UDP packets | 50 ms bursts |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Previous 3 | 1.67 | 280.5 | 153.8 | 84,000 | 500 | 513 |
| Revised 3 | 1.70 | 243.5 | 148.0 | 81,946 | 613 | 399 |

The restart pair showed 13.2% lower RSS and 1.8% more CPU time.
Across **all three** windows per build, CPU time rose from 4.68 to
6.47 seconds and Wi-Fi bytes rose from 230,871 to 266,811. Average
RSS rose from 339.1 to 374.0 MiB. The baseline ran first after boot
twice, the revision once. Background traffic, gateway interruptions
and startup order prevent attributing these differences to rendering.

In a separate 60-second interval immediately following each restart
window, the Dart VM reported main-isolate heap use of 125.4 to 131.2 MB
(previous) and 135.2 to 128.1 MB (revised). The VM reported identical
current and accumulated object counts at each final snapshot. Garbage
collection can reduce these counts. They cannot establish an allocation
rate. The tests demonstrate less rebuilding and repeated geometry work.
Total CPU, memory and battery savings remain unproven. Measure frame
timings and allocation rates on physical hardware with identical replay
traffic before making release claims.

### London active recovery

Both series used the revised build. The first followed the interrupted
window. The repeat followed an emulator restart and automatic session
renewal. Each fault affected only the temporary device slot. Times include
ADB, probe startup, retries and independent HTTPS exit verification.
The VPN dashboard was in the background while the probe ran.

| Direction | First series (s) | Repeat (s) |
| --- | --- | --- |
| London 01 → 02 | 2.312, 1.601, 1.139 | 1.264, 1.179, 1.162 |
| London 02 → 01 | 0.951, 1.207, 1.939 | 1.520, 1.400, 1.238 |

All twelve controlled outages reached the expected exit. DNS checks
passed and the Android VPN network stayed the same within each series.
The combined median was 1.251 s. Eleven of twelve verified exits met
the two-second target. In the slowest case the native promotion was
logged 1.849 s after the pre-rule timestamp. The repeat peaked at
1.520 s. The previous six-trial result was 1.227 s median and 1.634 s
maximum. The detector and its safety margins were unchanged. Investigate
correlated underlay stalls and delayed promotion on impaired networks
before treating two seconds as a service guarantee.

Both gateways acknowledged the temporary device revocation and returned
to 28 free slots. The issuer retired the certificate. All temporary
fault rules, profile forwards and raw packet captures were removed.

## Android shared outage recovery (17 December 2026)

The transport gate holds one retry authorised by the existing policy.
If all previously validated networks disappear, a later validation can
run that pending attempt immediately. Repeated callbacks, an obsolete
timer or disconnect cannot launch it again. Explicit access rejection
and credential failures still stop retries. Network restoration does
not reset the backoff budget. The service keeps the TUN during recovery.

A recent standby heartbeat alone did not prevent an unproductive switch
when both gateways lost traffic. Automatic promotion now requires newer
standby progress than the owner, an available underlying network and a
fresh exit check on the standby's isolated adapter. The client uses the
existing DNS probe inside the authenticated tunnel. It checks the expected
gateway IP, DNS transaction and ports. A single attempt allows 300 ms
and at most 32 packets. Unrelated packets do not restart its timer.
After confirmation the controller checks owner progress again. If the
resolver is unreachable, automatic promotion can be delayed even when
a gateway is healthy. The normal authenticated reconnection path remains.

For a loss-free path with at least eight controls, a delayed echoed send
can use the existing 1,450 ms send / 1,250 ms receive deadlines if five
intervals are steady and jitter is at most 35 ms. A 12-control history
with jitter at most 25 ms also qualifies. This handles older sends across
an idle-to-active transition. A separate recovery window permits the same
deadlines for historical loss up to 63 per thousand after eight consecutive
960–1,040 ms intervals on one active owner with short round trips. The
new classifier is local to Android. It does not alter packet formats.

### London test method and development findings

Use the isolated ARM64 Android emulator, one temporary device and both
London gateways. The measured time includes rule installation, the
independent app launch, TLS, exit-IP verification and reading the result.
A test-only rule drops UDP for the allocated slot. Both directions
require an active lease, verified spare and matching exit before a cut.

During development, one series peaked at 2.251 s. The first challenge
implementation timed out twice because it stopped at the first unmatched
packet. Bounded draining fixed this failure. Two subsequent six-cut
series peaked at 2.200 and 2.224 s. In the instrumented series proof
took 20–24 ms. The longest wait included an owner send age of 1,901 ms,
a reply age of 1,613 ms, no observed loss and 23 ms jitter. Those findings
motivated the longer-history rule. The results below use the final APK.

### Final build results

| Direction | Before shared outages (s) | After shared outages (s) |
| --- | --- | --- |
| London 01 → 02 | 1.489, 1.080, 1.306 | 0.847, 1.498, 1.559 |
| London 02 → 01 | 1.534, 1.606, 1.941 | 1.551, 0.854, 0.876 |

All 12 verified exits took less than two seconds. The median was
1.494 s and the maximum 1.941 s. Compared with the preceding dashboard
experiment (1.251 s median, 2.312 s maximum), the observed maximum
fell and the median rose. The fresh checks took 19–31 ms. DNS passed
and Android retained network 110. These are small samples with variable
network conditions. Every cut began with a verified standby. After the
shared outages some subsequent standby admissions took about ten seconds.
The final rearm was unconfirmed when the temporary identity was revoked.
Back-to-back failures before readiness have no two-second guarantee.

We dropped both gateways' UDP traffic for the test slot for 12 seconds
twice, first during admission and then with the standby verified.
Neither outage promoted an unreachable standby. The TUN stayed installed
and the app re-established both paths automatically. Standby verification
was logged about seven to eight seconds after each block expired. With
emulator Wi-Fi and mobile data disabled for 12 seconds, the TUN also
remained installed. Standby verification followed radio restoration by
about 4.8 seconds. The independent app verified the London 02 IP and
DNS after recovery. TUN persistence alone cannot establish leak freedom.

The synthetic timing tests exercise detector decisions, excluding the
network challenge. Four 1,000-trace sets at 40–789 ms delay with a
50 ms uplink yielded 2, 6, 4 and 6 traces with a false promotion decision.
The 75 ms uplink stress case yielded 122/1,000. The 40–889 ms case
with 50 ms uplink yielded 983/1,000. These extremes remain outside
the qualified range. Physical device and impaired-network testing
remain necessary before release.

Both gateways acknowledged revocation and returned to 28 free slots.
The issuer retired the certificate and the temporary firewall tables
were removed.

## Faster Android standby admission and extreme jitter (17 December 2026)

The earlier Android build waited 750 ms instead of 3.5 seconds after promotion before
trying to admit an eligible spare. That version retried the first failure
after 3.5 seconds. Later failures and loss of an established spare use
15 seconds. Sampling owner heartbeats begins during candidate admission.
A failed admission disables acceleration again. The spare must still
pass authentication, exit verification, the 1,250 ms warm-up and a fresh
challenge before automatic promotion. Rebuilding standby is separate
from restoring the user's internet access.

### London measurements

Use the same two gateways and isolated Android ARM64 emulator as above.
An intermediate build with a one-second rearm delay had one 2.236 s
recovery in twelve cuts. A broader shortcut for old acknowledgements
added three false decisions in replay and was discarded. The final build
started owner sampling earlier and retained the existing quiet-path limits.

| Direction | Before shared outage (s) | After shared outage (s) |
| --- | --- | --- |
| London 01 → 02 | 1.639, 1.800, 1.129 | 0.755, 1.575, 1.574 |
| London 02 → 01 | 1.167, 1.553, 1.551 | 1.485, 1.470, 1.534 |
All 12 independent HTTPS checks verified the expected public IP.
DNS checks passed. Median recovery was 1.543 s and maximum 1.800 s,
compared with 1.494 s and 1.941 s in the preceding experiment. Small
samples cannot establish a latency guarantee. From promotion to the
next standby verification, the median was 1.919 s (1.410–2.231 s).
Verification precedes the warm-up guard. Each cut started with a
verified spare. When both gateways blocked the device slot for 12
seconds, network 103 persisted and there was no promotion during
the block. Standby verification returned about six seconds after expiry.

Both gateways acknowledged revocation and returned to 28 free slots.
The issuer retired the certificate and temporary firewall rules were removed.

### Noisy-link trade-off

The Android detector allows up to 1,990 ms since the acknowledged send
and 1,860 ms since its reply when loss is zero or unknown and the window
is learning (one to three controls) or smoothed jitter reaches 40 ms.
An echo lag over 1,000 ms still limits the send budget to 1,750 ms.
At a 50 ms control interval the integer-millisecond envelope is
1,000 + 49 + 50 + 889 = 1,988 ms. This bound assumes regular sampling.
The sender also uses other intervals. The test sweeps the 50 ms case
and separately replays the adaptive cadence. A real cut on such a noisy
path may exceed two seconds including proof and HTTPS.

The table counts healthy one-minute traces with at least one false
decision under identical seeds, comparing VPN commit `4770395` with
this change. It measures detector decisions before the fresh challenge.

| Reply delay | Uplink | Previous | Revised |
| --- | ---: | ---: | ---: |
| 40–789 ms | 50 ms | 18/4,000 | 2/4,000 |
| 40–789 ms | 75 ms | 122/1,000 | 1/1,000 |
| 40–889 ms | 50 ms | 983/1,000 | 8/1,000 |

Additional independent seeds 710001 and 720001 produced 9/1,000 each
at 40–889 ms and 50 ms uplink. Seed 730001 produced 0/1,000 at 40–789 ms
and 75 ms uplink. Run `./gradlew :app:testDebugUnitTest` from `android/`
and inspect the StandbyPolicyTest XML. The printed “previous” field in
that test is an older frozen policy, so use separate runs of both commits
and compare their “revised” fields to reproduce this table.

### Apple standby simulations, 19 December 2026

Each cell counts healthy one-minute traces with a first false promotion
decision out of 3,000. Both gateways remained available. Mixed traffic has
two bursts 30 seconds apart. The fixed reference omits measured loss,
jitter and steady-link hints. Both variants use the same challenge logic.

| Scenario | Active fixed | Active adaptive | Mixed fixed | Mixed adaptive |
|---|---:|---:|---:|---:|
| Stable | 0 | 0 | 0 | 0 |
| Jitter | 0 | 0 | 0 | 0 |
| 1% loss | 0 | 0 | 0 | 0 |
| 5% loss | 3 | 3 | 2 | 2 |
| Radio gap | 0 | 0 | 0 | 0 |
| Uplink burst | 12 | 11 | 3 | 3 |
| Heavy impairment | 7 | 5 | 7 | 5 |
| Total per 21,000 | 22 | 19 | 12 | 10 |

The five-decision difference is small. These synthetic workloads reuse
seeds across conditions and do not estimate a field failure rate. The
separate deterministic outage sweep reports 701–1,700 ms on steady paths
and 901–1,900 ms otherwise. That ends at the decision. It excludes packet
owner transfer, exit verification and time to restored internet traffic.

Reproduce from the VPN repository with Swift on macOS.

```sh
mkdir -p build/qualification
swiftc -O ios/Shared/*.swift tool/ios/StandbySimulation.swift -o build/qualification/sim
for seed in 50001 60001 70001; do
  for mode in active mixed; do
    build/qualification/sim "$seed" "--$mode" > "build/qualification/$seed-$mode.log" || exit 1
    build/qualification/sim "$seed" "--$mode" --fixed > "build/qualification/$seed-fixed-$mode.log" || exit 1
  done
done
```

### Physical energy qualification still open

Use the [Android idle measurement guide](energy-qualification.md) for
the first workload. The separate debug probe rejects known emulators.

The emulator cannot measure radio power. Earlier owner sampling and
an extra admission attempt can cost energy. Compare the same physical
Android phone unplugged on both builds, with matched brightness, signal
and thermal conditions. Alternate builds for at least three repetitions
per workload. Run screen-off idle, fixed-rate traffic and repeated handoffs
on Wi-Fi and cellular separately. Record external energy or charge-counter
deltas, elapsed time, bytes delivered, failed admissions and exit timings.
Report energy per hour and per delivered GiB alongside latency. Exclude
charging intervals and document unsupported counters.


## Consecutive London failures, 17 December 2026

A separate Android application checked the expected public IPv4 address
over HTTPS. Each elapsed time starts immediately before applying a
temporary UDP drop to the disposable device slot and ends when the host
reads the result. These upper bounds include probe startup, network
retries and result polling. We removed the first drop, then blocked the
new owner before the original exit had rejoined as standby. Other slots
remained available. Each row shows one pair of cuts.

| Build | Starting exit | First recovery (s) | Return recovery (s) |
| --- | --- | ---: | ---: |
| f2fd018 | London 01 | 0.783 | 3.985 |
| f2fd018 | London 02 | 1.451 | 2.927 |
| Updated | London 01 | 1.511 | 1.510 |
| Updated | London 01 | 0.813 | 1.521 |
| Updated | London 01 | 2.151 | 2.217 |
| Updated | London 02 | 1.110 | 1.802 |
| Updated | London 02 | 1.456 | 1.498 |
| Updated | London 02 | 1.840 | 2.178 |

The updated build starts rebuilding 500 ms earlier and overlaps the
owner observation window with the first admission. No directory lookup
time counts toward that window. The new spare still needs authentication,
a valid lease, recent progress and fresh exit confirmation. Neither the
jitter thresholds nor the retry backoff changed.

All six updated pairs kept Android VPN network 103. The second failure
started 690–1,016 ms after the first promotion. The 12 HTTPS checks
returned the expected exit, with median 1.516 s and maximum 2.217 s.
Nine finished within two seconds. The median for second failures was
1.662 s. Both baseline returns exceeded 2.9 s. The samples are small and
unpaired, with varying heartbeat phase and admission time. They do not
establish a service bound.

### Stability checks

Before changing Android, a 12-minute session on London 01 sampled
HTTPS and DNS every 15 seconds. All 49 exit checks and 49 DNS checks
passed, with median elapsed times of 226 ms and 89 ms. Network 102 and
the app PID persisted. Standby verification repeated three times at
roughly 210-second intervals with no unplanned promotion. The debug
app and service used 2.28% of one emulated CPU on average and median
RSS was 276.5 MiB. These process measurements include Flutter. Periodic
requests can miss short interruptions and cannot measure phone battery.

After the paired cuts, the updated build stayed on London 02 for four
minutes on network 103. All 17 HTTPS and 17 DNS checks passed. Median
elapsed times were 234 ms and 88 ms. Standby verification repeated at
21:44:04 UTC with no unplanned promotion. Mean CPU was 2.38% of one
emulated core. RSS fell from 395.1 to 302.3 MiB with a median of
382.8 MiB. This run followed repeated switches and used a different
exit and duration. It cannot isolate the memory cost of the change.
Compare identical runs with repeated switches and heap snapshots before
drawing conclusions about retention.

For each run, CPU is the change in process user plus system ticks divided
by 100 ticks per second and wall seconds, expressed as a percentage.
RSS uses 4,096-byte resident pages sampled every 15 seconds.

## Direct paired allocation rerun on 18 December 2026

Android ARM64 release emulator, two London kernel gateways, seven-second
per-path UDP drops. The emulator HTTPS proxy denied access to the account
and directory hosts before VPN permission. During the faults, forwarding
rules denied the two web addresses on the test tunnel only. The signed
withdrawal feed continued. A second app measured the HTTPS public exit.

| Round | London 01 to 02 | London 02 to 01 |
| --- | ---: | ---: |
| 1 | 1,793 ms | First probe timed out, later exit confirmed |
| 2 | 1,184 ms | 3,528 ms |
| 3 | 1,450 ms | 1,570 ms |

Times are upper bounds from fault injection through HTTPS verification,
including probe startup and 650 ms of intentional wait. Round 1's return
probe timed out in TLS and ended 5,553 ms after injection. A follow-up
after the drop confirmed London 01. There was no logged warm promotion
for that return. In round 2 the reverse promotion occurred about 1.27 s
after the spare was verified. Do not discard the slow or failed trial.

In round 3 both standbys were verified before the fault. Emulator log
timestamps put promotion about 751 ms and 559 ms after host fault
injection respectively, subject to host/emulator clock alignment.
This includes detection and path confirmation. Detector time alone
was not instrumented in the release build. Replacement standby admission
initially failed while the old path was blocked. Standby verification
followed promotion by 11.002 s and 10.995 s. These runs do not establish
a sub-two-second guarantee during a second failure or a full service outage.

For the same run the account API was at eb6293c. The initial entitlement
was four minutes and was extended before the foreground service retried.
The renewed proof was issued to the same device and slot while the app
was backgrounded. The independent exit check succeeded three seconds
after the first proof expired. Revoking the session retired both test
paths with 696 seconds remaining on the replacement. No live Apple routing
was performed. Apple builds and software-key loopback checks are separate
evidence and cannot qualify Secure Enclave operation on a physical device.

### Android terminal write failure and standby takeover

A silent gateway leaves the packet worker running. Its replacement still
requires the loss detector, a fresh exit challenge and the incumbent's
`M` pause acknowledgement. A terminal DTLS packet or control write error
is different. The native worker sends a local `E` event **after** its
transfer loop unwinds. It cannot read the TUN again. This byte travels on
the private worker socket and is never accepted from the network.

On `E`, the controller can skip the pause only for a verified standby
with recent progress, an online underlay and no conflicting control
request. It challenges the standby through its isolated adapter, checks
the session generation and health again and waits for the `T` takeover
acknowledgement before publishing the new gateway. It never resumes a
dead worker. EOF, credential errors and renewal notifications cannot
authorize this shortcut. If another fault arrives during standby rebuild,
an already verified session can start fresh admission after 250 ms on the
first terminal write failure. Later failures follow the usual backoff.
The VPN route stays in place while admission is pending.

On 19 December 2026 the final Android emulator build restored verified
HTTPS in 438–619 ms across 12 terminal write trials and 1,022–1,195 ms
across six silent-loss trials. A second hard failure during rebuild took
959 ms. Backup readiness took up to 4,336 ms after a hard-error promotion.
One unplanned promotion during the hourly JWT test remains unexplained.
See the [London renewal measurements](https://github.com/FortisNet/fortiswire/blob/main/docs/adaptive-renewal.md#android-hourly-renewal-and-terminal-write-errors-19-december-2026)
for the test conditions and limitations.

## Standby reconstruction and false failover tests

### What a switch means

The app keeps a single owner and at most one authenticated reserve.
A standby is ready only after proving its own exit. A terminal Android
write error bypasses the silence timer only when recovery is allowed
and the standby is fresh. Silence alone starts a check. Android compares
the acknowledged send instant, ACK receipt instant, received byte count
and activity mode before and after the spare challenge. A new ACK can
advance even if its *age* is greater at the second observation. Comparing
only ages missed this case. New inbound traffic or owner progress, a
pending manual switch or loss of the underlying network cancels the
automatic decision.

A missed heartbeat on its own can look like an outage. During active use,
[OwnerCheck](../android/app/src/main/kotlin/io/fortisnet/vpn/OwnerCheck.kt)
can send the same small DNS question as the exit check. It requires a
VPN network with the expected interface address, binds the socket to
that network and address, and sends to the configured 1.1.1.1 resolver.
It does not query the catalogue or contact the account service. The
question carries no account, device or subscription identifier. Sending
a question is not evidence of recovery. Inbound traffic accepted by
the encrypted worker can defer a switch for up to 1,500 ms from the
check. A failed send leaves the original detector in place.

The check requires at least 1,050 ms without an advancing ACK, 750 ms
without an observed inbound payload and no more than 900 ms left on
the normal timer. Limit it to once per five seconds per owner. A sent
check gets at least 155 ms. A low-loss estimate alone cannot accelerate
the decision. Require zero measured loss, jitter ≤50 ms, an echo delay
≤200 ms and five control positions. The alternative for a newly promoted
gateway requires a successful exit proof in ≤120 ms within eight seconds,
two control positions and recent inbound data. For this recently verified path, an earlier idle send can add to
the echo delay. Its limit is 800 ms at jitter ≤10 ms, 400 ms at 11–35 ms
and 200 ms above that. The worker snapshots received bytes at standby
verification so the first sample can distinguish a new response from
old traffic. The faster timer uses 1,320 ms from ACK receipt and a 225 ms
owner probe budget. The corresponding ordinary values are 1,450 and
350 ms. Neither bypasses the warm-up or standby challenge.

During the first 4–7 control positions Android may cap the reply deadline
at 1,340 ms. This requires active traffic, inbound payload observed during
the current observation window and within two seconds, no reported loss,
jitter ≤25 ms and acknowledgement delay ≤200 ms. The 1,250 ms warm-up
still applies. When time permits, the spare proof and a 45–150 ms
confirmation interval overlap. The extra wait ends by an owner age of
1,650 ms. Proof itself must always succeed. Apple checks acknowledged
send and inbound byte progress during both challenge and confirmation.

One early retry waits 600 ms plus up to 150 ms for measured jitter, up
to 100 ms based on loss per thousand, and a uniform 0–100 ms offset.
Later retries use 15 seconds. A second failure before reconstruction
falls back to normal reconnection. Sleep-mode sampling reduces timer
work. It does not extend any credential or cryptographic lifetime.

### London, 19 December 2026

Flutter Android arm64 release build on a disposable emulator. London 01
is 138.68.172.190 and London 02 is 157.245.44.97. Each row covers six
trials with the same installed app and a verified spare. Times are ranges
in milliseconds. The independent probe checks the Android VPN transport,
default route and DNS, then verifies the public address over HTTPS.
Timing begins before installing the emulator-only fault. Recovery includes
launching the other app, connection retries, TLS and reading the result.
Rebuild is measured separately from promotion to the next verified standby.

| Direction | Fault | Promotion | Verified HTTPS | Rebuild |
| --- | --- | ---: | ---: | ---: |
| 01 → 02 | Outgoing UDP blocked | 36–102 | 365–559 | 1,229–1,498 |
| 02 → 01 | Outgoing UDP blocked | 29–98 | 436–582 | 1,249–1,532 |
| 01 → 02 | Incoming UDP blocked | 1,061–1,779 | 1,396–2,146 | 1,310–1,929 |
| 02 → 01 | Incoming UDP blocked | 931–1,230 | 1,355–1,461 | 1,302–1,929 |

All 24 promotions and subsequent standby rebuilds finished within two
seconds each. HTTPS was verified within two seconds in 23 of 24 trials.
Median HTTPS recovery was 500 and 550 ms on write failure, and 1,424.5
and 1,438 ms on silent loss, in forward and reverse order respectively.
In an additional back-to-back test the second write failure occurred
826 ms after promotion while rebuilding. HTTPS returned via London 01
1,102 ms after the second fault began. Earlier development builds also
had slow silent-loss trials (2,119–2,278 ms). These short samples cannot
establish a worst-case bound or a population percentile.

An earlier build switched after a single missed heartbeat. The updated
client stayed on London 01 in four separate trials that each dropped one
57-byte control packet, started an owner check and verified a fresh
HTTPS connection through the original exit. Existing TCP connections
may need to reopen after a public IP change.

To repeat a pair of faults, start a disposable rooted Android emulator,
install the release client and the independent debug probe from
[android/probe](../android/probe), authorize a temporary test identity,
connect London 01 and wait for the standby. Pause other probe scripts.
Run `ANDROID_SERIAL=emulator-5584 sh tool/test-london-standby.sh` with
the actual emulator serial. Pass `heartbeat` as the argument to drop
exactly one 57-byte London control packet. That mode checks the filter
counter, the owner-check event, unchanged interface, original HTTPS
exit and absence of a promotion or worker failure. The default helper checks the active exit before
every fault, applies one temporary filter for that gateway and UDP port
41230, removes it on exit and records the promotion reason and elapsed
times. Verify the emulator rules are clear and revoke the test identity
when finished. Do not use a personal device or a production account.

### False decisions under simulated impairment

The Android policy replay assumes a zero-RTT spare challenge, a
response 100 ms after each control and loss of every additional owner
probe. It starts without a recent promotion proof. Separate unit tests
cover the short-lived post-promotion rules.
At 40–789 ms delivery delay plus 50 ms uplink delay, four batches of
1,000 one-minute traces produced 0, 1, 1 and 2 false decisions. At
40–889 ms and 50 ms uplink the three batches produced 9, 9 and 7.
These are policy decisions under generated timing, before a real spare
must prove a new exit.

For Apple use `build/standby-sim 1101` and repeat with `--mixed` after
compiling the simulator as described above. Each scenario has 1,000
one-minute traces. Both modes produced zero false decisions in the
stable, jitter, 1% loss, 5% loss and radio-gap cases. Uplink bursts
produced 4 false decisions in active mode and 1 in mixed mode. Heavy
impairment produced 6 in each. The modeled steady active cut took
701–1,700 ms to reach a decision, excluding exit verification. These
tests do not measure battery life or a physical Apple tunnel.

### Live jitter and monitoring cost

The Android emulator redirected only London 01's incoming UDP/41230
traffic to an isolated netem queue for three minutes per row. The added
one-way delays were uniformly distributed, on top of the actual network
latency. Both gateways remained healthy. HTTPS probes ran roughly every
27–31 seconds. The app alternated between active and idle traffic.

| Added delay | Packets through queue | Owner checks | HTTPS exit matched | Unwanted switches |
| --- | ---: | ---: | ---: | ---: |
| 40–380 ms | 318 | 11 | 7/7 | 0 |
| 40–590 ms | 316 | 17 | 7/7 | 0 |
| 40–790 ms | 364 | 22 | 6/6 | 0 |

This run used 50 extra DNS questions in nine minutes. The longest
successful HTTPS check under delay took 4,335 ms. Application latency
under impairment is different from recovery time after a gateway failure.
These timings cannot establish battery savings on physical devices.
Remove the redirect first, let the queue drain and check the backlog
before deleting it. A previous trial removed the queue with a 71-byte
packet pending and saw an unexpected switch shortly afterwards.

### Hourly renewal, repeat and revocation

The original proof ran from 14:35:55.954 to 15:35:55.954 UTC. Development
builds reused that enrollment. The final build's uninterrupted probe log
covers 15:15:27–15:36:27 UTC. All 71 HTTPS probes, including the 20
jitter probes above, reported London 01. The account service issued one
successor at 15:31:11.390 with 284.564 seconds left. The parent and
successor referred to the same device. The new proof expired at the
temporary grant boundary of 16:05:50.519 UTC.

After the original expiry, fresh switches and standby admissions still
worked. HTTPS verification took 389 and 486 ms for terminal write errors
and 1,400 and 1,761 ms for silent loss, first outbound from London 01
then returning from London 02. See the [individual observations](london-standby-2026-12-19.csv).
Across all 28 trials, 28 promotions and 28 rebuilds finished within two
seconds each. HTTPS met that target 27 times.

Both gateways acknowledged revocation. The account had zero live devices,
sessions, credentials or eligible grants. The app reported “Reconnecting ·
Traffic blocked” and the independent HTTPS probe timed out. This checks
one failure path. It does not substitute for DNS, IPv6 and physical
device leak tests.

### Follow-up on the slow silent-loss trial

The earlier 2,146 ms recovery included 1,779 ms before promotion. The
old trace showed 639 ms between starting the owner check and switching.
It lacked the reply age and sampling history needed to identify the exact
cause. New logs include those values and the spare proof time. The new
version also records the byte baseline at verification and distinguishes
moderate jitter after a recent verified switch. The
[policy tests](../android/app/src/testDebug/kotlin/io/fortisnet/vpn/StandbyPolicyTest.kt)
sweep 5,000 combinations of jitter and echo delay in the changed band,
including warm-up and progress during confirmation.

On a new disposable emulator with a fresh temporary identity, the
[follow-up run](london-standby-followup-2026-12-19.csv) exercised ten
rounds of both faults in both directions. The independent HTTPS check
reported the expected exit in all 40 cases. Times are milliseconds.

| London direction | Fault | Median HTTPS | Max HTTPS | Max promotion | Max rebuild |
| --- | --- | ---: | ---: | ---: | ---: |
| 01 → 02 | Write error | 441.5 | 777 | 266 | 1,499 |
| 02 → 01 | Write error | 418 | 467 | 203 | 1,297 |
| 01 → 02 | Silent loss | 1,500 | 1,869 | 1,495 | 1,735 |
| 02 → 01 | Silent loss | 1,486 | 1,874 | 1,330 | 1,923 |

A separate second fault landed before the reserve had been rebuilt.
The probe verified the original exit after 884 ms. The two builds were
tested at different times. Network conditions, sampling phase and the
small number of trials limit comparisons between their maxima.

### Background resource samples on the follow-up build

The release app stayed in the background on a disposable ARM64 Android
emulator. A separate UID initiated another HTTPS connection roughly
12 seconds after each result. Sampling checked the VPN process ID and
TUN interface index throughout. Each delayed run added 40–790 ms on
inbound UDP for 300 seconds, then drained the emulator queue. The last
probe and sleep can extend the CPU measurement past the impairment.

| Active gateway | Added delay | HTTPS matches | Extra owner questions | CPU, one core | Mean RSS |
| --- | --- | ---: | ---: | ---: | ---: |
| London 01 | None | 10/10 | — | 0.585% | 191.6 MiB |
| London 01 | 40–790 ms | 21/21 | 38 | 0.684% | 192.6 MiB |
| London 02 | 40–790 ms | 21/21 | 35 | 0.691% | 192.3 MiB |

No spontaneous gateway changes occurred. The deliberate write failures
between runs and at the end restored verified HTTPS in 440 and 369 ms.
CPU is the change in user and system process ticks divided by ticks per
second and elapsed guest uptime, multiplied by 100. The three samples
recorded 74, 206 and 215 ticks at 100 Hz over 126.50, 301.13 and 311.06
seconds. RSS averages the resident page counts using 4,096-byte pages.
These process measurements exclude the independent probe, kernel and
host emulator overhead. RSS includes shared mappings. This is light
intermittent traffic and does not measure sustained throughput, incremental
battery cost or a physical radio.

### Interpreting the single-heartbeat check

Three of six initial checks failed without indicating which assertion was
responsible. No promotion appeared in those intervals. They are recorded
as inconclusive. The helper now reports packet drops, owner checks and
unexpected promotions or worker stops separately. The `heartbeat` mode
still requires exactly one owner check. The `retention` mode also accepts
a recovered path that needed no extra check. Both modes require one
observed packet drop, an unchanged interface and verified HTTPS via the
original exit. All six instrumented repetitions recorded one drop, one
owner check and no switch or worker stop.

A final four-fault check after the jitter tests verified HTTPS in 364 and
425 ms for write failures and 1,468 and 1,363 ms for silent loss. The
temporary identity was revoked, both gateways acknowledged withdrawal,
and the client blocked traffic. The independent probe timed out.
