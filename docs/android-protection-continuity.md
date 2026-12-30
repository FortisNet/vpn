# Android VPN continuity and traffic outside the tunnel

**Stage 3.23 implemented · Stage 3.24 lab implemented, qualification open · 30 December 2026**

Fortis can recover a free session after Android kills the VPN process without
starting a new free window. The user does not need to reset the network.
**Continuous device-wide protection remains unproven.** In particular, the
Android 15 emulator sent traffic directly to Google's messaging service even
with Android blocking enabled. Keep the Android build in internal testing
until the physical-device checks below have been reviewed.

## What a user can rely on

| Situation | Expected behavior | Limit |
| --- | --- | --- |
| Screen off, process alive | Keep the virtual network interface open. Check the deadline on wake and recover transport if necessary. | A working tunnel proves the path of traffic it actually carries. |
| Network changes | Keep the route while retrying. Verify the new exit. | An existing call may break when its source address changes. |
| VPN process killed | The guard asks Android to restart the service. Recover the remainder of an eligible session. | The old interface closes. Android may delay or refuse the replacement. |
| User taps Disconnect | Withdraw the restart request and close the tunnel. | Android blocking can keep the phone offline. |
| Free window ends | Cancel recovery, remove the route and notify if allowed. | A paid replacement can supersede the old deadline. |
| Restart is impossible | Report interruption and offer reconnection. | The OS controls notification delivery. A force-stop can prevent the guard from running. |

The status **VPN connected** describes the verified tunnel. Android **Always-on
VPN** requests automatic startup. **Block connections without VPN** asks Android
to restrict traffic outside that VPN. Fortis opens the settings page and leaves
both choices to the user. Enabling blocking may keep the phone offline when
free time runs out. A user who needs uninterrupted protection should treat an
interruption warning as a reason to pause sensitive activity and check the
tunnel. Repeated Connect taps, resetting Wi-Fi and clearing app data are not
required recovery steps.

## How a connection recovers

Think of the virtual interface (TUN) as the place where Android hands packets
to Fortis. The encrypted transport carries them to a gateway. A transport
failure can leave the interface in place, so Fortis can hold or drop traffic
during recovery. When the process dies, Android can close the interface itself.
The [Android VpnService reference](https://developer.android.com/reference/android/net/VpnService)
describes how underlying routing returns after the descriptor closes.

```mermaid
flowchart TD
    A[Active free session] --> B{What happened?}
    B -->|Sleep or network change| C[Keep interface and check elapsed time]
    B -->|Process died| D[Guard requests service restart]
    D --> E{Consent, profile, boot and saved window match?}
    E -->|No| F[Stay down and report interruption when appropriate]
    E -->|Yes| G{Time left?}
    C --> G
    G -->|No| H[Recheck stored profile for a replacement]
    H -->|Same expired window| I[Clear recovery request and disconnect]
    H -->|Paid or newer access| J[Use updated access and replace the timer]
    H -->|Read failed| K[Keep held route and retry]
    G -->|Yes| L{Current credential usable?}
    L -->|Yes| M[Recover transport if necessary and verify exit]
    L -->|Expired on restart| N[Restore blocking route only until planned end]
    B -->|Explicit Disconnect| I
```

The diagram covers free-session recovery. A valid paid profile follows the
paid path. A terminal admission rejection withdraws the restart request.
A failed attempt to extend a free credential does not, by itself, invalidate
the remaining time on the current credential.

### Worked example

A free window begins at 09:00 and ends at 09:15. Android kills the service at
09:08. At 09:09 the guard starts a new process. The maximum remaining time is
six minutes. If the user explicitly disconnected at 09:07, the guard cannot
resume that session. If the service returns at 09:16, recovery cannot consume
the next window.

Now consider a longer reward with an hour-long credential. The credential
expires at 10:00 but the reward window lasts until 12:00. At 10:05 a restart
can restore a blocking route only. No worker sends the expired credential.
The phone may remain offline until the user disconnects or the window ends.
This is different from a normal renewal while the original session is alive.

### Decisions and their owners

| Component | Responsibility |
| --- | --- |
| [FortisService](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt) | Own the interface, persist recovery intent before the first handshake, schedule expiry and reconcile a paid replacement. |
| [GuardService](../android/app/src/main/kotlin/io/fortisnet/vpn/GuardService.kt) and [GuardPolicy](../android/app/src/main/kotlin/io/fortisnet/vpn/GuardPolicy.kt) | Observe process death from a separate process. Back off after repeated deaths. A restart request confers no access. |
| [RecoveryStore](../android/app/src/main/kotlin/io/fortisnet/vpn/RecoveryStore.kt) | Commit the user's intent, window end, elapsed deadline and boot number together. These fields contain no VPN token. |
| [WindowRecovery](../android/app/src/main/kotlin/io/fortisnet/vpn/WindowRecovery.kt) | Require a matching window and known boot for automatic free recovery. Use the earlier saved or current deadline. |
| [ManagedDevice](../android/app/src/main/kotlin/io/fortisnet/vpn/ManagedDevice.kt) and [ProductProfile](../android/app/src/main/kotlin/io/fortisnet/vpn/ProductProfile.kt) | Read the authenticated profile, check the selected gateway and validate credentials. The gateway enforces authorization. |
| [RenewalPolicy](../android/app/src/main/kotlin/io/fortisnet/vpn/RenewalPolicy.kt) | Distinguish paid replacement, a different window, expired time and unreadable storage. |
| [Android dashboard](../lib/android_lab.dart) | Explain routing limitations, show verified status and open system settings. |

Android's [elapsedRealtime clock](https://developer.android.com/reference/android/os/SystemClock)
includes sleep. Its origin changes on reboot, so an elapsed deadline saved
before reboot cannot justify automatic free recovery. The service also checks
the timer on screen-on. A high-importance **VPN interruption** channel keeps
unexpected protection loss separate from quiet ongoing status notifications.

## What the packet evidence means

Two earlier Android 15 traces showed a direct TCP connection to a Google
messaging hostname 516 ms and 492 ms after the first tunnel packet. Each
later sent 95 bytes of encrypted TCP payload around wake. The first tunnel
packet establishes timing, not the exact moment every OS rule took effect.
Wake made the connection visible again. It did not create that socket.

Later instrumented runs correlated both addresses, both ports and the
protocol with an Android user ID shared by Google Play services and Google
Services Framework. That identifies a group of processes. The original two
captures alone did not establish the owner. A TLS hostname, port or packet
size cannot identify a particular app, prove the payload was a heartbeat,
or show that a notification was delivered. A direct connection can expose
the underlying network's public address to the destination. There was no
demonstration of a browser bypass in these tests.

[Firebase's network guidance](https://firebase.google.com/docs/cloud-messaging/network-configuration)
describes how messaging uses a VPN and when it may bypass one. In the lab,
Android reported a non-bypassable VPN. The precise routing decision remains
unknown. Closing Fortis dashboard or account reads cannot close a different
service's socket. Restricting a test to TCP 5228 would miss the cases on 443.

### Stage 3.23 observations

These are individual trials on disposable Android 15 Play Store emulators,
using a private signed gateway. Both virtual links shared a host. The test
profile forwarded DNS and public HTTPS. It could not demonstrate ordinary
messaging delivery on all dedicated push ports. No customer credentials were
used. The ordinary kill trial preceded the final expired-credential fallback.
The blocking trial and handovers used the updated debug build.

| Scenario | Functionality | Strict packet verdict |
| --- | --- | --- |
| Kill during Doze, ordinary settings | New process and interface, authenticated by the 8.7 s poll. Verified exit afterwards. Route gone 0.69 s after deadline. | **Fail** · 47 application-class packets, 28 system packets and one inbound tail. Included Google messaging and IPv6 attempts. |
| Kill during Doze, blocking enabled | New process and interface, authenticated by the 8.4 s poll. Verified exit afterwards. Route gone 0.45 s after deadline. Blocking stayed enabled. | **Fail** · 24 application-class packets and 28 system packets. Included Google messaging, private DNS connection attempts and an IPv6 validation attempt. |
| Wi-Fi to cellular and back | Exit verified on both. Maximum observed interruption 1.5 s. | **Fail** · Two TCP SYNs to port 853 and two resets carried no DNS payload. Separate system checks sent DNS queries. |
| Ordinary Doze, process alive | 23 TCP successes and one failure. Original interface survived. Exit checks passed after wake. | **Fail on replay** · 54 inbound packets from earlier traffic. No new outbound exceptions. Live coverage was initially incomplete. |
| Doze with blocking, process alive | 25/25 TCP successes. Exit checks passed. | **Pass for this interval** · 650 tunnel packets, zero exceptions. |
| IPv6 after handover | Global IPv6 test criterion met. | **Fail** · Local multicast and link-local probes, ICMP errors and private DNS attempts appeared outside. |

The process-kill test deliberately sleeps eight seconds before polling.
**8.4 s and 8.7 s are observation times.** They cannot establish exact outage
duration, guard detection time, the first usable packet or standby rebuild
time. The program checks a newly authenticated interface before it runs the
independent exit test. Do not quote these values as a guaranteed recovery time.

The earlier Android 16 comparison had three clean capture intervals. It had
no equivalent verified messaging delivery. The image, Play services version
and socket activity differed. Those trials cannot establish an Android 16 fix.

## Reproduce and interpret the tests

Start in the VPN checkout. Use the [Android lab setup](../DEVELOPMENT.md)
and [managed connection guide](connection-flow.md#test-expiry-in-seconds)
for SDK, gateway and emulator prerequisites. Keep the lifecycle scenarios
on disposable FortisLab emulators. They change radio settings, force idle
and terminate a test process. Never point them at a personal phone.

### 1. Check the policy and packet classifier

```sh
flutter analyze --no-pub
flutter test --no-pub -r expanded
sh tool/test-direct-windows.sh
(cd android && ./gradlew :app:testDebugUnitTest)
python3 -B tool/test_pcap_verdict.py
```

[WindowRecoveryTest](../android/app/src/testDebug/kotlin/io/fortisnet/vpn/WindowRecoveryTest.kt)
covers the last millisecond, exact expiry, a later wake, missing intent or
marker, reboot, an unavailable boot count, a replacement window and deadline
rounding. Unit tests cannot determine the OS route a packet used.

### 2. Check the managed profile on an emulator

```sh
python3 -B tool/free-window-lab/run.py
```

The [managed lab](../tool/free-window-lab/run.py) uses a real Android
Keystore, VPN interface and separate application probing TCP. A local
fixture refuses renewal and uses closed gateway ports. In the recorded run,
a 32-second session restored a blocking route after process death and ended
at 32.30 seconds total. A second run killed the process after a five-second
credential expired inside a 30-second window. The service restored blocking
until the planned end with no new worker attempt. Also check manual stop,
cached reconnect, paid replacement, notification denial and delayed delivery.
This lab tests blocking and expiry. It cannot establish a working encrypted exit.

### 3. Check transport and packets on the signed gateway

Run the first two commands separately on fresh emulators. The debug fixture
adds a short local deadline to a signed lab profile. It cannot authorize a
production session. The release build has no deadline file reader.

```sh
sh tool/lifecycle-android.sh free_process_death
sh tool/lifecycle-android.sh free_death_lockdown
sh tool/lifecycle-android.sh wifi_cellular ipv6_after_switch doze doze_lockdown
```

Read the scenario definitions in [lifecycle_scenarios.py](../tool/lifecycle_scenarios.py)
and the classification rules in [pcap_verdict.py](../tool/pcap_verdict.py).
Look in `build/lifecycle/run-DATE/` for `results.json` and `summary.txt`.
Keep raw captures and identifying logs private.

1. Confirm the run is valid and both capture interfaces saw the positive
   control. Without the control, a quiet capture proves nothing.
2. Record the original start and end, both interface coverage boundaries,
   tunnel traffic and whether forced deep idle was reached. If one interface
   stops producing frames, preserve the interval. Only reclassify after
   evidence covers it. Never shorten the window to turn a failure into a pass.
3. For ordinary sleep, verify the original interface survived. After process
   death require a new process and interface. Check authentication, independent
   HTTPS exit, gateway counters, DNS, IPv6 behavior and the original deadline.
4. Report the functional result, application verdict and strict verdict
   separately. The application category is a traffic classification. It does
   not establish process ownership. Preserve system traffic and inbound tails.
   An outbound SYN exposes a connection attempt even with zero payload.
5. Compare ordinary settings with blocking enabled. Do not waive a failure
   because another trial passed. Never whitelist an entire Google UID or port.

## Stage 3.24 acceptance evidence

See the [system protection lab and results](android-system-protection-lab.md)
for the automation, release decision and remaining device work. These criteria
stay open wherever evidence is missing or a capture failed.

| Work | Experiment | Evidence needed before closing |
| --- | --- | --- |
| 3.24a · System routing | Compare an already-open push connection with one created after Connect, with blocking set before launch and enabled later. | Timestamped sockets, network policy and packet direction. Mark an unknown owner or routing reason explicitly. |
| 3.24b · Recovery timing | Instrument the guard and service with monotonic timestamps. Test a single kill, repeated kills, offline wake and death of both processes. | Separate distributions for detection, TUN return, authentication, verified exit and standby return. No restart storms, new free windows or recovery after Disconnect. |
| 3.24c · DNS and IPv6 | Exercise native dual-stack Wi-Fi and cellular, IPv4-only access, private DNS, multicast and link-local destinations on controlled networks. | Distinguish local packets, validation probes, new internet flows and replies. Record payload presence separately. |
| 3.24d · Push delivery | Use a dedicated receiving app and an authorized test sender on spare phones. | Confirm receipt and route for the same test event. A silent socket or a delivery receipt alone is insufficient. |
| 3.24e · Device matrix | Test Android 14, 15 and 16 on more than one vendor, including stock Android and vendor battery management. | Record OS patch, Play services version, power mode, network type, blocking policy and repeat count. Keep unsupported combinations visible. |
| 3.24f · Regression checks | Keep policy and classifier fixtures in pull-request checks. Schedule controlled device runs separately where dual captures are available. | A known direct probe fails, a clean control passes, and missing evidence is reported as inconclusive. Store only sanitized summaries in CI. |

### Measure the recovery gap

Use a common monotonic clock on the phone. For independent capture machines,
record clock alignment uncertainty. Save these relative times per trial.

| Event | What to record |
| --- | --- |
| T0 | Test process termination or externally observed loss of the original interface |
| T1 | Guard observes owner death |
| T2 | Replacement interface established |
| T3 | Gateway authentication succeeds |
| T4 | Independent app confirms HTTPS through the expected exit |
| T5 | Standby is available again, when applicable |

Report T1 minus T0 for detection, T2 minus T0 for interface replacement and
T4 minus T0 for verified recovery. Standby can complete independently. Record
T5 separately. Measure actual exposure from outbound captures. An interval
without an interface does not establish that packets were sent. If the test
kills both processes and T1 is missing, mark it unavailable. Include failed
and timed-out trials in the report. Compare median and tail latency only
across comparable workloads and retain sample sizes.

The [guard](../android/app/src/main/kotlin/io/fortisnet/vpn/GuardPolicy.kt)
now schedules its first request after 100 ms. The next delays remain 1, 5
and 30 seconds. Faster repeated attempts may make crash loops worse. Reject a change that starts a second worker, extends
free time or weakens gateway authentication.

### Physical push test

1. Use an authorized device and a controlled sender. Record software versions
   and the selected policy. Capture the access link and VPN exit independently.
   If the cellular access link cannot be observed, mark cellular route evidence
   incomplete. Avoid a second phone VPN capture app that would displace Fortis.
2. Send a benign, unique test event before Connect. Verify receipt in the
   receiving app. Repeat after Connect, during normal idle, on wake and after
   handover. Record send, receipt and wake times without message content.
3. Repeat with Android blocking already enabled. Run the process-termination
   case separately from normal sleep. Check notification permission and
   whether the app received an event even if Android suppressed its banner.
4. Correlate socket endpoints and timestamps with the test network and exit.
   A shared encrypted push connection may carry unrelated traffic. If the
   route for a specific event cannot be established, report it as unresolved.
5. Restore the test device's original settings. Remove temporary accounts,
   test tokens and captures according to the lab's retention policy. Share
   redacted timing and counts only. No production routing change, root
   access or user network reset is part of this procedure.

### Release decision

Hold a public claim of comprehensive device protection while unexplained
direct flows remain. Require functional recovery, accurate status and explicit
review of every outside traffic class. Escalate reproducible platform behavior
with a sanitized report including the OS build, Play services version, policy,
timing and observed direction. Re-run the same controls after any proposed
fix. Keep the distinction between a passing internal build and public release
qualification in the release notes.
