# Stage 3.24 · Android system protection

**Release decision — keep device-wide protection claims blocked.** Fortis
can recover its tunnel while Android or another app has already sent
traffic using a different route. A successful HTTPS exit check only proves
the route of that request. A received push only proves delivery.

Use the [continuity guide](android-protection-continuity.md) for the
session rules and earlier captures. This document covers the Android
lab, including the places where it cannot replace a phone.

## 30 December 2026 · Measurements

These are individual, forced trials on disposable ARM64 Play Store emulators
against a private gateway. No production infrastructure was changed. A
VPN-off probe was visible on both simulated links before every scored run.
The test uses a signed lab profile with a local deadline. It cannot test
account admission, live payment, real push delivery or the release APK.

| Android | API | Image patch | Play services |
| --- | --- | --- | --- |
| 14 | 34 | 2023-09-05 | 23.18.18 |
| 15 | 35 | 2024-09-05 | 24.23.35 |
| 16 | 36 | 2025-07-05 | 25.08.34 |

### First restart comparison

One fresh emulator per row, one owner kill in forced Doze per trial.
Ordinary Android settings, same 110-second deadline and single gateway.
The guard wait is the configured delay. All other times are measured
milliseconds from T0. The outbound column counts exceptions in the
whole scored interval, including traffic unrelated to the probe.

| Android | Guard wait | Interface | Authenticated | Exit verified | Outbound exceptions | Strict outcome |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| 14 | 250 | 494 | 735 | 9,981 | 94 | Fail |
| 14 | 100 | 341 | 587 | 9,468 | 46 | Fail |
| 16 | 250 | 530 | 777 | 10,568 | 11 | Fail |
| 16 | 100 | 355 | 591 | 9,432 | 24 | Fail |

The replacement interface appeared 153 ms sooner on Android 14 and
175 ms sooner on Android 16. Each exit verified and each session expired
within a second of its original deadline. Android 16 still sent traffic
on a messaging connection outside the VPN. **Do not infer a reduction
in exposure from these timings.** The packet counts moved in opposite
directions. There are too few observations for a reliable percentile.

### Recovery timeline

All times below are milliseconds relative to the shell sample before each
kill. The first Android 15 kill occurred during Doze. The next two were
awake under the same deadline. The last row is a separate session.

| Android 15 event | LOST | REQUEST | START | INTERFACE | AUTH | EXIT |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| First kill | 57 | 176 | 325 | 375 | 613 | 9,568 |
| Another kill | 90 | 1,092 | 1,246 | 1,298 | 1,537 | 3,269 |
| Third kill, gateway unavailable | 48 | 5,052 | 5,190 | 5,233 | 8,484 | 10,207 |
| Owner and guard killed, blocking enabled | unavailable | 2,216 | 2,391 | 2,451 | 2,695 | 3,641 |

All three owner-only recoveries verified the exit. During the third outage
the interface returned before authentication. The original 180-second
session ended 0.15 seconds after its deadline and stayed down during the
five-second observation. **Strict failure** across the stress interval
with 469 outbound packets outside the tunnel. This ordinary-settings
workload deliberately keeps probes active during all three gaps.

The initial simultaneous-kill run stopped polling when Android still
reported the old network without an interface. Treat it as failed evidence.
The corrected test requires a new network ID with an interface index and
an active service, then rechecks the same network. On rerun Android restored
the service and the probe verified the exit. One direct TCP SYN to port
853 and a return packet still failed the strict gate. A SYN alone does not
demonstrate a DNS question or response. This rerun followed disabling and
reenabling blocking in Settings after the DNS tests.

### Routing

| Android 15 experiment | Functional evidence | Packet decision |
| --- | --- | --- |
| Blocking enabled after Connect, forced Doze | Same interface, 24 of 24 shell TCP connections worked, exit verified | **Fail**. One 95-byte outbound TCP payload matched a Google messaging socket and the Play services UID. There were also inbound tails. |
| Policy set before guest reboot, Android started Fortis, then forced Doze | Boot in 16.7 s, same interface during sleep, 25 of 25 TCP connections worked, exit verified | **Pass for this Doze interval only**. No violations under the strict rule. The classifier still saw local housekeeping traffic. This test does not score the boot interval. |
| Direct and encrypted DNS tests, ordinary settings | Direct resolvers did not answer, DoT timed out, DoH returned 200 | Live results inconclusive. Both final captures bracketed the original intervals and passed replay. Keep the live verdicts inconclusive. |
| Strict Private DNS hostname, ordinary settings | None of the four test lookups succeeded | **Fail**. 78 outbound exceptions, including 14 TCP SYNs and 25 TCP payload frames to port 853, plus four UDP payload frames to port 53. The evidence cannot identify the contents of encrypted queries. |
| IPv6 with no IPv6 exit, ordinary settings | Global test connections did not succeed | **Fail under the strict rule**. Two outbound multicast packets and one link-local packet, plus three ICMP errors. No global outbound payload observed in this test. |

One passing Doze window cannot establish that the policy timing caused the
difference. Earlier captures include other failures under blocking. Do not
recommend rebooting, toggling airplane mode or resetting networks as a fix.
The app can report a verified VPN exit and separately report Android's
settings. It cannot promise every system socket follows that route.

### Automated checks

* Flutter analysis clean. Standard tests passed 592 and skipped 32.
  Direct-mode tests passed 634 and skipped six.
* Android debug unit tests passed 229. App, probe and receiver lint completed.
  The app had ten warnings and zero errors. The receiver used synthetic
  configuration and was excluded from the normal consumer build.
* Python discovery passed 57 tests. The pull-request checks include 54
  packet, recovery, routing and sender tests. These tests run without
  a device or a live sender.
* The first emulator attempt could not read the boot clock under the app
  UID. It stopped before termination. The corrected harness samples in
  the emulator shell and restricts the kill to the app UID. The first
  simultaneous-kill observation was also invalid as described above.

### Remaining release gates

Repeat the policy comparison on spare phones, including a second vendor,
actual messaging delivery, uninterrupted Wi-Fi and cellular evidence and
real IPv6 connectivity. Include a full radio outage, a two-gateway standby
trial and distribution measurements across repeated cold starts. The
automated lab has no authorized physical sender/device pairing. The
standalone receiver compiled with synthetic client configuration. Sender
construction was exercised with the Admin SDK send operation mocked. No
message was sent and no notification delivery claim is supported.

## What changes on a phone

If the encrypted connection fails while Fortis still owns the VPN interface,
keep the routes installed and recover the transport. If Android kills the
owner process, the old interface is lost. A separate guard can ask Android
to start a replacement. It cannot hold the old interface open once the
owner is gone. System blocking is a separate Android setting.

The measured delay between death detection and the first restart request
was 267–269 ms on two emulator images. The first scheduled wait in
[GuardPolicy](../android/app/src/main/kotlin/io/fortisnet/vpn/GuardPolicy.kt)
changes from 250 to 100 ms. The guard still checks that the owner is gone
and the session was not stopped deliberately. It waits 1, 5 and then 30
seconds after further rapid deaths. A minute of stable ownership resets
the sequence. A request that produces no owner uses the separate 3, 10,
30 second retry sequence. Android scheduling can stretch any of these
intervals. A dead guard cannot observe its own death.

The replacement still needs a valid local session, the original deadline
and an authenticated gateway. Closing or expiring a free session does not
request another window. Fortis never resets the phone's network or edits
Always-on or blocking. With blocking on, ordinary internet may remain
unavailable after free time ends. Only the user or device administrator
controls that setting. The Settings actions below apply to disposable
emulators only.

Android 9 also needs two API guards. Use the existing default MTU instead of
calling LinkProperties.getMtu on API 28. For the standby socket pair use the
equivalent arm64 O_NONBLOCK flag there. The API 29+ path is unchanged.
An API 28 NDK compile-time check verified flag equality. No Android 9
runtime was exercised.

## Follow one recovery

~~~text
Observer                     Event                                  Clock
emulator shell               sample uptime, then kill VPN owner     T0
guard process                Binder reports owner missing           LOST
guard process                ask Android for a replacement          REQUEST
VPN service                  accepts start                          START
VPN service                  establishes new routes                 INTERFACE
VPN worker                   gateway association accepted           AUTH
separate probe app           expected public exit via HTTPS         EXIT
second gateway, if present   standby verified                       STANDBY
~~~

The [debug markers](../android/app/src/main/kotlin/io/fortisnet/vpn/RecoveryTrace.kt)
use the phone's elapsed boot clock, which includes sleep. Only the event and
elapsed milliseconds are logged. The separate probe has its own UID.
[The reader](../tool/recovery_clock.py) subtracts T0, discards old markers
and requires a start before interface, interface before authentication and
authentication before exit or standby. A missing event stays null. The
standby can finish before the exit probe. No standby is expected with one
gateway. Missing LOST is possible when both processes die.

T0 includes roughly 10 ms clock granularity plus the time to switch to
the app UID and signal the process. A timed Doze kill intentionally waits
eight seconds before wake. EXIT also includes polling, probe launch and
HTTPS. **Do not subtract eight seconds and call the remainder downtime.**
Neither the first working packet nor the packets that escaped can be
deduced from this clock. Packet capture timestamps are calibrated separately.

## Run on an isolated Apple Silicon host

Use the existing [Android lifecycle setup](../DEVELOPMENT.md). Supply
the sibling repositories, pinned archives, local Docker images, offline
Flutter dependencies, JDK, Android build tools 36.0.0 and the ARM64 Play
Store system images for Android 14, 15 or 16. A trusted, already verified
gateway package can be selected with FW_GATEWAY_PACKAGE. The Docker lab
checks its SHA256SUMS. A checksum alone cannot authenticate the producer.
The harness uses a local container and emulator port 5584. It generates
real internet probes. Raw captures, temporary results and logs are private.

~~~sh
# From vpn/. Use one timed scenario per fresh emulator.
export FORTIS_LAB_API=35
sh tool/lifecycle-android.sh free_recovery_stress
sh tool/lifecycle-android.sh free_death_lockdown
sh tool/lifecycle-android.sh doze doze_lockdown doze_boot_lockdown process_kill_all_lockdown
sh tool/lifecycle-android.sh dns_direct dns_encrypted dns_private_hostname ipv6_blackhole
python3 -B tool/protection_report.py build/lifecycle/RUN_DIRECTORY --expect free_recovery_stress
~~~

For emulator 37.3.10 we used FORTIS_EMULATOR_ARGS="-feature -WiFiPacketStream -memory 4096"
to keep the two QEMU capture interfaces. Check the VPN-off control on both
links for every run. A failed control invalidates all later results.

* **Repeated loss** uses one 180 second signed debug fixture. Kill the owner
  during deep idle, verify the replacement, kill the replacement and verify
  again. On the third death block the private gateway's UDP port for eight
  seconds. Check the replacement interface while the gateway is unreachable,
  remove the fault, verify the exit and check original expiry. The radios
  stay available. This isolates gateway unavailability from loss of signal.
* **Policy timing** compares ordinary Doze, enabling blocking in Android
  Settings on an existing session, and a guest reboot with policy already
  set. The boot case requires Android to start the tunnel itself. Score the
  Doze window separately from boot. A reboot is a lab condition only.
* **Kill both** signals both VPN and guard processes under blocking. The
  service then depends on Android for restart. A new process name alone
  is insufficient. The probe must verify the exit and gateway counter.
* **DNS and IPv6** separate connection attempts from payload on ports 53
  and 853. Port 443 alone cannot identify encrypted DNS. Check Private DNS
  mode, direct resolvers and IPv6 after handover. Documentation prefixes
  create IPv6 attempts in the emulator. A real native IPv6 reply still
  requires an appropriate external network.

For unattended runs use [protection-matrix.sh](../tool/protection-matrix.sh)
under a dedicated lab scheduler with the same PATH and SDK environment.
For example, the following weekly cron entry assumes the lab is at /opt/lab.
It is opt-in. No job is installed on developer computers.

~~~cron
20 3 * * 1 cd /opt/lab/vpn && FORTIS_DISPOSABLE_LAB=yes sh tool/protection-matrix.sh
~~~

The runner refuses connected adb targets, serializes runs with a directory
lock and emits counts only. Use FORTIS_LAB_APIS=35 for a smaller run.
A stopped host can leave a stale lock. Check that no worker or guest is
running before clearing it. Keep the host private and delete the run
directories after review. Never publish a pcap, socket dump, raw result,
adb log or registration token. Pull requests run synthetic tests only.

## Read the evidence

The [report](../tool/protection_report.py) replays both links over the
original half-open interval. It requires the VPN-off control, a stable host
and both captures. A packet after the interval can show that recording
continued. It cannot erase a prior failure. Live and replay results are
separate. Exit status 0 requires both to pass, 1 indicates failure and 2
means missing or inconclusive evidence. Use --expect for scheduled runs
so a partial file cannot silently omit a scenario.

The strict count includes app-classified packets, Android validation and
inbound tails. An inbound retransmission alone does not show that the
phone sent data. Read outbound counts separately. Local multicast and
link-local packets also differ from routable internet payload. Keep all
three classes visible. No category is silently subtracted from the strict
gate.

[Socket sampling](../tool/socket_evidence.py) uses adb on the disposable
guest. It matches established TCP endpoints to a nearby sample within
four seconds, including IPv4-mapped IPv6 sockets. Conflicting inodes,
unreadable tables and missing UID evidence mean unknown. A match to the
Play services UID does not identify a particular package or routing rule.
Only aggregate counts leave the sampler. Classifiers never relax the
underlying packet verdict.

## Delivery test on an authorized phone

The [receiver](../android/pushlab/) is a separate debug-only application.
Gradle includes it only for an explicit lab build. It uses the same Firebase
Messaging version as the existing consumer app. The consumer app does not
depend on this module. Normal builds need no new configuration. The receiver
has no release variant. Do not distribute a configured APK.

1. Use a spare phone and an authorized, isolated Firebase project. Register
   Android package io.fortisnet.pushlab. Keep its client configuration outside
   the checkout. Give the host's sender a narrowly scoped identity through
   Application Default Credentials. Never put a service account key on a
   phone. Do not use production tokens.
2. Start both captures before opening Fortis. Record time alignment between
   the capture hosts, sender and phone. Make a VPN-off control first. Use
   a dedicated exit or isolate the phone's traffic before NAT. A shared
   public exit IP cannot distinguish customers. Do not collect bystander
   traffic.
3. Build and install the lab receiver. Explicitly select the authorized
   device for every command. In the following commands SERIAL, CLIENT_JSON
   and PROJECT are operator-supplied shell variables.

~~~sh
(cd android && ./gradlew -PfortisPushLab=true \
  -PfortisPushConfig="$CLIENT_JSON" :pushlab:assembleDebug)
adb -s "$SERIAL" install -r build/pushlab/outputs/apk/debug/pushlab-debug.apk
adb -s "$SERIAL" shell am start -n io.fortisnet.pushlab/.Register
~~~

4. Wait for registration. From a private host environment with firebase-admin
   installed, choose a phase. The sender reads registration through run-as,
   checks the project, arms one random nonce and makes a single normal
   priority data send. Never pass a registration token on the command line.
   This example sends a real message only when run explicitly.

~~~sh
umask 077
python3 -B tool/push_trial.py --device "$SERIAL" --project "$PROJECT" \
  --phase connected --timeout 120 --send-one > "$PRIVATE_DIR/trial.json"
~~~

5. Test baseline, connected, idle, wake, handover and recovery separately.
   The phase labels describe the experiment. They never change phone
   settings. Doze can delay a normal priority event. A timeout does not
   distinguish delivery delay from loss. Record wake separately. A positive
   result requires the same nonce and a plausible elapsed device time.
   The receiver checks data delivery, not notification permission or banner
   display. The measured delay includes sender initialization and enqueue.
   The exported route stays unverified.
6. Use untruncated classic pcap or supported pcapng files with aligned
   epoch times. Supply all relevant addresses seen on each link by repeating
   the source flags, including temporary IPv6 addresses. Run once per access
   link. Keep these commands out of shell history on shared machines.

~~~sh
python3 -B tool/route_evidence.py --trial "$PRIVATE_DIR/trial.json" \
  --connected "$CONNECT_EPOCH" \
  --access "$PRIVATE_DIR/access.pcap" --access-source "$PHONE_ON_LINK" \
  --exit "$PRIVATE_DIR/exit.pcap" --exit-source "$PHONE_AT_EXIT"
~~~

The [analyzer](../tool/route_evidence.py) follows outbound TCP tuples after
a recognizable messaging ClientHello. It covers mtalk and numbered alternate
hosts on TCP 443 and 5228–5230. It separates a socket opened before the
reference point from one opened afterwards. The emulator replay uses the
first outbound gateway datagram as that reference. It can precede the
verified connection. Payload counts include TLS handshakes and retransmits.
A fragmented hello, encrypted name, different host, missing source, unobserved
radio or an already open connection can defeat attribution. A silent capture
is insufficient. Never infer that one encrypted payload contains the
particular test event.

| Evidence | Interpretation |
| --- | --- |
| direct_messaging_observed · 1 | A matching outbound payload appeared on the access link. Expected for a VPN-off control. Investigate any protected interval. |
| inconclusive · 2 | Insufficient evidence to correlate delivery and exit, including silent, malformed or incomplete traces. |
| exit_messaging_observed · 0 | Delivery and matching exit traffic coincided. This alone cannot prove the path of the event or whole-device coverage. |

Restore the original policies manually and uninstall only the lab receiver.
Discard the test credentials and private captures after analysis. Repeat
on stock Android and another vendor with battery management, on native
IPv4-only and dual-stack Wi-Fi and cellular access. If a radio cannot be
captured, record that row as unresolved. No network reset is required.

### References

* [Android VpnService](https://developer.android.com/reference/android/net/VpnService)
  describes the interface lifecycle and Android-managed policy.
* [Android SystemClock](https://developer.android.com/reference/android/os/SystemClock)
  distinguishes elapsed time including sleep from uptime used for scheduling.
* [Firebase network configuration](https://firebase.google.com/docs/cloud-messaging/network-configuration)
  describes messaging connections and VPN behavior.
* [Receiving Android messages](https://firebase.google.com/docs/cloud-messaging/android/receive)
  and [sending with the Admin SDK](https://firebase.google.com/docs/cloud-messaging/send/admin-sdk)
  describe the lab receiver and sender interfaces.
