# Fortis VPN connection and recovery guide

## App version on FortisNet HTTP requests

The VPN app includes two release headers on requests to `account.fortisnet.io`
and `vpn.fortisnet.io`. For example, version 0.1.1 built with build number 10 sends

```http
X-Fortis-App: 0.1.1+10
X-Fortis-Platform: ios
```

The version identifies the release. The build distinguishes multiple uploads of
the same version. Both are client-reported metadata. Treat them as hints for
diagnostics and update notices. Never use them to authenticate a device.
Allow missing values from older apps and `unknown` from unpackaged builds.

- Flutter uses [prepareFortisRequest](../lib/Service/app_release.dart) before
  sending account, directory, statistics, exit verification and gateway pin
  requests. Flutter supplies the version and build from the package or release
  overrides. The Settings menu and Logs use the same values.
- Android uses the packaged Gradle variant in `ManagedDevice.open`, including
  when the VPN service selects an underlying network during reconnection.
- iOS and macOS use `DeviceExchange.apiRequest` with the current bundle's
  Info.plist. The packet tunnel can send the same headers for lease requests,
  renewals and nearby gateway checks while the app is closed.

Keep these headers off third-party probes and the traffic that people send
through the tunnel. Browser links and store purchases use their own clients.
To verify request headers without contacting production, run
`flutter test test/local_journey_test.dart`. Native coverage lives in
`AppReleaseTest` on Android and `appReleaseHeaders` in RunnerTests on iOS.

## Stage 3.5 coordinated products

The app has two different lists. The local profile stores one or two trusted addresses and their pinned certificates. The account reply lists the gateways that have already confirmed the credential. Keep the full trusted group for the lifetime of the credential, including when the reply names only one gateway.

Suppose you chose London B but only A has installed the proof. Start on A. Prepare B using the **same** device key and JWT. If B is still catching up, discard its failed attempt and keep A forwarding. Once B has the proof, it can become the parked standby without a new bind. When both confirm, honor a selected confirmed peer. A missing hint uses the local group. Reject malformed hints and addresses outside that group.

| Event | Decision |
| --- | --- |
| A fails while B is parked | Follow the normal standby checks and transfer packet ownership once. |
| A fails while B is preparing | Keep existing routes blocked during recovery. Attempt a fresh session on B. Never promote an unverified socket. |
| B also fails before A has recovered | Rotate between pins within the platform retry budget. A terminal access or credential failure still stops retries. |
| iOS remembers A but the reply contains only B | Validate A against the saved pins and start on B. A recovery attempt can subsequently select A. |
| The credential expires during recovery | Apply the usual expiry and renewal rules. A peer change gives no extra free time. |

A closed UDP port can fail before the silence timer runs. The Android worker reports a refused handshake before admission using a local control message. On a two-pin direct profile the first such failure gets one attempt on the other pin after one second. A pin mismatch, rejected credential or unexplained worker exit cannot request this exception. The emulator regression explicitly selects the unconfirmed address, checks that the service starts and records both loopback attempts.

See the [Stage 3.5 timeline, test procedures and limitations](../../account-page/docs/stage-3.5.md) and the platform-specific handoff checks below.

A free account reads the free availability count. A new connection cannot take the paid reserve. A reconnect on a device that already holds a place can still try its authorized peers. A directory count cannot grant access. See the [gateway failure timeline and test boundaries](../../account-page/docs/stage-3.4.md).

[From first launch to renewal](subscription-journey.md)

This guide follows a managed Flutter connection from the server list to real internet traffic. Start with the diagram, then follow the platform path you are changing. The [measurement log](gateway-handoff.md) includes earlier experiments with different timers.

**One OS tunnel has one packet owner.** The owner reads the device's outbound packets and returns decrypted traffic. A standby has an authenticated connection and a private test socket. Keeping it ready costs an extra association, but avoids starting authentication from scratch when the owner fails.

## From Connect to verified internet access

```mermaid
sequenceDiagram
    actor User
    participant UI as Flutter
    participant D as VPN directory
    participant A as Account and issuer
    participant N as Native service or extension
    participant G as Gateway A
    participant B as Gateway B
    User->>UI: Browse saved locations
    UI->>D: Refresh public listings
    User->>UI: Connect to a country or node
    UI->>N: Check device identity and required OS permission
    opt No reusable direct credential
        UI->>A: Ask for a one-use challenge
        UI->>N: Sign challenge with the registered key
        UI->>A: Bind with signature and explicit free intent if applicable
        A-->>UI: Certificate, device-bound JWT and access snapshot
    end
    UI->>D: Recheck requested group
    UI->>N: Request eligible gateway A
    N->>G: Present credential inside authenticated channel
    N->>G: Authenticate and verify assignment
    N->>N: Activate OS tunnel and packet owner
    UI->>UI: Check internet reachability and observed exit
    opt Eligible two-gateway profile
        N->>D: Look up peers near A
        N->>N: Check credential and pins also cover B
        N->>B: Authenticate on isolated socket
        B-->>N: Prove expected exit through B
        N->>N: Park B and monitor A
    end
```

This is the logical flow. Pairing and activation can happen before Connect. Internet checks and standby preparation can overlap. The account and issuer are separate services grouped in the diagram. Flutter can close while native recovery continues.

### 1. Discover and select

The globe can load before the network replies. The [disk cache](../lib/Service/directory_cache.dart) stores public node IDs, locations and IPv4 addresses with a version and timestamp. It rejects files over 64 KiB, future timestamps and entries aged 24 hours or more. Restored entries start with readiness disabled. A saved location is useful for browsing and requires a live recheck before connecting.

| Event | Directory work |
| --- | --- |
| Disconnected launch, resume or disconnect | Refresh the full list at `GET /api/nodes` on vpn.fortisnet.io. The idle foreground refresh interval is five minutes. |
| Expand or choose a country | Request `/api/nodes/{code}` when the group is known. Explicit selection can refresh another country. |
| Active gateway changes or a healthy path becomes degraded | Request `/api/nodes/near/{gatewayIPv4}` for the location. The degradation trigger has a 30-second cooldown and requires a new transition. |
| Healthy connected session | Suspend periodic full-list refreshes. Native health monitoring, lease work and exit checks continue. |

[Scoped refreshes](../lib/Service/node_load.dart) replace that group and retain unrelated entries as saved. The [mobile dashboard](../lib/mobile_dashboard.dart) uses a request generation to ignore responses that arrive after the connection changes. The [Mac dashboard](../lib/discovery_dashboard.dart) schedules a separate 60-second exit check when connected.

**Country selection and failover use different boundaries.** For example, a country button can compare London and Manchester. A device enrolled for London can recover only to another address pinned for the exact signed London location. Adding a directory entry alone never authorizes a gateway.

1. Flutter filters for ready, unexpired entries. Capacity-aware entries expire after 20 seconds. Legacy Flutter entries have a 90-second lifetime. CPU values expire at 30 seconds.
2. A sole eligible entry needs no CPU comparison. With several options, country selection considers measured nodes, prefers those without sustained load, then lower cost, younger readings, IP and ID. If none has a usable measurement, select an individual eligible server. Native authorization still applies.
3. Native recovery checks readiness, signed addresses, location and freshness again. It prefers untried candidates and can reconsider the pool after exhaustion. Native recovery rejects legacy readings aged 30 seconds or more. A reserved device may still use its slot when public capacity is exhausted.

The directory computes `gatewayCost` from verified observations. Lower is better. The [scoring implementation](https://github.com/FortisNet/vpn-page/blob/main/directory/quality.go) assigns up to 3,500 points for probe RTT, 1,500 for probe loss, 2,500 for CPU, 2,000 for occupied slots and 500 for gaps in readiness coverage. Network samples cover the last minute and reliability uses up to ten minutes. These probes describe the monitor's path. The connected device measures its own jitter and loss separately.

When the score is absent, [Flutter](../lib/Service/directory.dart) uses the following conservative estimate for a 32-slot profile. Unknown CPU defaults to 100 and missing free capacity to zero.

```text
cost = 5500 + 25 × CPU_percent + floor(2000 × (32 − free_slots) / 32)
```

### 2. Establish identity and access

- **Account** — [Sign in](account.md) through the browser and check the VPN entitlement. A payment restores access through the account service. Payment details stay outside the tunnel handshake.
- **Device** — The platform signs a one-use challenge. The client verifies the issuer and the binding to its own key before using the enrolled profile. See [Android ManagedDevice](../android/app/src/main/kotlin/io/fortisnet/vpn/ManagedDevice.kt) and [Apple Identity](../ios/Shared/Identity.swift). Never paste a private key, pairing code or session token into a ticket.
- **Lease** — For account-managed access the device signs a timestamp and nonce with the gateway address for v1. For v2 it binds both primary and standby, in order. The request goes to `/api/lease`. Both gateways must be authorized for the same reservation. A standby does not consume another personal device allowance.
- **Session** — The native worker authenticates the pinned gateway and checks its slot assignment. A fresh directory response cannot override a pin, revoked key, rejected lease or expired credential.

### 3. Follow a packet

On Android, [FortisService](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt) owns the VPN lifecycle and grants a worker access to the TUN interface. On Apple, the [shared packet tunnel provider](../ios/PacketTunnel/PacketTunnelProvider.swift) bridges Network Extension packetFlow to the current session's socket. The same provider is built for iOS and macOS.

The [FortisWire worker](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_worker.hpp) protects the inner IP packet and sends it over the outer transport. The gateway authenticates and decrypts the record, forwards the inner packet and applies the configured exit routing and NAT. Return traffic follows the reverse path. The Linux gateway can use the [Node OS kernel integration](../README.md#fortisnet-node-os-and-the-linux-kernel). Client status alone cannot establish which gateway data path ran.

Record four separate observations when debugging. A native ready event confirms local setup. The isolated DNS TXT probe asks `whoami.cloudflare` at `1.1.1.1` for the candidate exit. An independent HTTPS request checks the public address seen by an internet service. A separate DNS lookup checks name resolution. A successful DNS lookup alone cannot rule out DNS leaks.

## Switching without two packet readers

```mermaid
stateDiagram-v2
    [*] --> ActiveA: A admitted
    ActiveA --> PreparingB: Eligible spare
    PreparingB --> ActiveA: Admission fails
    PreparingB --> ParkedB: B proves its exit
    ParkedB --> CheckingB: Suspected A failure
    CheckingB --> ParkedB: A recovers before cutover
    CheckingB --> ActiveB: Fresh B proof and ownership transfer
    ActiveB --> PreparingA: Rebuild standby
    ActiveA --> Recovering: A lost without a usable spare
    Recovering --> ActiveA: Fresh admission on A
    Recovering --> ActiveB: Fresh admission on B
    Recovering --> Blocked: Access denied or retries exhausted
```

The diagram shows automatic recovery. A healthy owner stays in place when another gateway gets cheaper. A manual switch can start immediately. A standby is available only for an eligible two-gateway profile. A larger signed pool can supply recovery candidates without maintaining an association to every peer.

### Android

1. [StandbyAdmission](../android/app/src/main/kotlin/io/fortisnet/vpn/StandbyAdmission.kt) verifies the candidate through a separate socket. The incumbent keeps the TUN. Cancellation, renewal or loss of the incumbent can interrupt admission.
2. [StandbyPolicy](../android/app/src/main/kotlin/io/fortisnet/vpn/StandbyPolicy.kt) compares the ages of the last acknowledged send and the corresponding reply. A delayed reply can acknowledge an old send. Checking both avoids granting a full timeout for that old traffic.
3. Automatic promotion requires an available underlying network and spare progress at most 1,200 ms old and newer than the owner's progress. The service challenges the spare again and rechecks the owner before proceeding. A manual selection can reuse a verified, fresh spare without that extra automatic challenge.
4. The service asks A to park with `M`, waits for acknowledgement, then asks B to take the TUN with `T`. It publishes B after acknowledgement. If B fails to take over, the service must stop and join B before sending `U` to resume A. Uncertain ownership requires recovery. These commands are local to the adapter.
5. Initial preparation waits 750 ms. The first rebuild waits 250 ms after a manual change or terminal write failure, or 650 ms after silent loss. Its 1,250 ms owner observation window starts when accelerated sampling begins, after directory lookup. It overlaps admission. Initial and subsequent attempts start the guard at verification. The first failed rebuild gets one retry after 600–950 ms based on jitter, loss and a random offset. Further failures use 15 seconds.

### iOS and macOS

1. [ExitHandoff](../ios/Shared/TunnelPolicy.swift) moves through preparing, checking and parked for a reserve. The candidate cannot inject packets into packetFlow. The original session owns both traffic directions and the displayed gateway throughout confirmation.
2. During active traffic, 1,400 ms of stalled owner progress starts challenges. Five consecutive regular intervals, zero loss and smoothed jitter at most 10 ms qualify for a 300 ms reply window. The usual window is 500 ms. A recent successful owner challenge extends it to 900 ms. See the [exact rules](gateway-handoff.md#apple-warm-standby).
3. Promotion sends a new exit probe. A prior response cannot satisfy the new challenge. If the owner recovers during automatic confirmation, the reserve can park again. A manual request still requires the final proof.
4. On success the provider commits the session change on its serial queue and retires A. The existing packetFlow read, routes and DNS stay in place. Initial standby preparation starts after 750 ms. Rebuilding starts after 250 ms for manual switches or 650 ms for automatic switches. The same 600–950 ms early retry and 15-second backoff apply.

### Renewal, interruption and disconnect

| Event | Expected behavior |
| --- | --- |
| Scheduled session renewal | Prepare a replacement for the same peer. Device certificate replacement is a separate operation. |
| Both paths offline | Suppress automatic promotion. Keep installed routes during recovery. A restored path can consume a pending retry once. |
| No eligible spare | Use authenticated recovery. Android transport retry delays grow to 30 seconds. Apple allows four retries after authentication, normally at 1, 2, 4 and 8 seconds. |
| Credential or access rejection | Investigate entitlement, key binding and issuer trust. Repeating transport retries cannot repair rejected credentials. |
| User disconnects | Stop recovery and release the OS tunnel. The device reservation can outlive the local connection. See [account controls](account.md). |

Changing public IP can interrupt existing TCP sessions. Preserving the OS interface prevents an intentional route gap during a normal switch. Process death, device sleep, IPv6 and DNS leak behavior require independent testing.

## Diagnose a failed connection

Start with the app's Logs page and the exact time of the symptom. Redact identifiers and addresses before sharing exports. Correlate the gateway, device and directory events by timestamp.

| Symptom | First distinction to check |
| --- | --- |
| Globe shows a saved node but Connect fails | Check whether a scoped refresh succeeded, whether the entry is fresh and whether the signed profile covers the address. |
| Build reports no trusted issuer | Check the public issuer pin in the build configuration against the intended environment. Never bypass verification. |
| Account has access but admission fails | Separate device activation, certificate expiry, slot availability, lease response and pinned handshake. Record the first failing stage. |
| Connected but exit unverified | Test HTTPS and DNS independently. Compare observed IPv4 with the intended gateway. Check forwarding and NAT if the handshake succeeded. |
| Gateway lost and traffic blocked | Check the underlying network first. Determine whether a spare was parked, rebuilding or stale. Preserve the installed tunnel during recovery. |
| Second failure is slower | Measure time from promotion to the next standby verification. A second cut during admission includes the unfinished setup. |
| Calls reset after a successful switch | Compare public IPs before and after. A working replacement tunnel cannot preserve every existing remote TCP connection. |

## How to verify a change

Run from the Flutter checkout. Keep the sibling FortisWire checkout available for native builds. Use [development setup](../DEVELOPMENT.md) for platform prerequisites.

```sh
flutter test
(cd android && ./gradlew :app:testDebugUnitTest)
# On a Mac with Xcode
FW_TEST_AEGIS=yes FW_AEGIS_FIRST=yes sh tool/test-ios-wire.sh
mkdir -p build
swiftc -O ios/Shared/*.swift tool/ios/StandbySimulation.swift -o build/standby-sim
build/standby-sim 1101 --adaptive
build/standby-sim 1101 --mixed
```

| Change | Check first |
| --- | --- |
| Cache, ranking or saved rows | [Cache tests](../test/directory_cache_test.dart), [ranking tests](../test/node_load_test.dart), [mobile dashboard](../test/mobile_dashboard_test.dart) |
| Android timing or ownership | [Policy tests](../android/app/src/testDebug/kotlin/io/fortisnet/vpn/StandbyPolicyTest.kt), [service](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt), [transport gate](../android/app/src/main/kotlin/io/fortisnet/vpn/TransportGate.kt) |
| Apple confirmation or retry | [Runner tests](../ios/RunnerTests/RunnerTests.swift), [simulation](../tool/ios/StandbySimulation.swift), [measurement method](apple-standby-measurements.md) |
| Worker health or cadence | [Path quality](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/path_quality.hpp), [cadence](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/standby_cadence.hpp). Rebuild native artifacts before retesting. |

For an authorized staging run, use a disposable identity and emulator. Confirm the slot belongs exclusively to the test device. Leave the host's routes and DNS alone. Verify each direction separately, then repeat with a second interruption **before** standby verification. Include a shared outage and a renewal. Record the build, network ID, direction, initial readiness, time to verified HTTPS, DNS result and time to rebuild standby. Remove temporary faults, revoke the identity and verify lease withdrawal and capacity on both gateways.

The [London paired tests](gateway-handoff.md#consecutive-london-failures-17-december-2026) measured 12 successful recoveries with a median of 1.516 seconds. Nine completed within two seconds and the maximum was 2.217 seconds. The Apple steady-path simulation measures the decision alone. Neither result establishes a physical-device battery or recovery guarantee.

### Directory replacement

During the first 30 seconds a starting directory can return scoped
`pending` IDs to clients requesting a listing. Flutter keeps matching
previously seen rows as Saved, strips all readiness and measurements,
and retries the same view every five seconds up to six times. A partial
full response cannot replace the disk cache. Fresh IDs and addresses
win collisions. A complete empty response still removes withdrawn rows.
The native recovery path only consumes signed, currently ready entries.
A first installation with no saved locations needs a live listing.

## Direct product profile for staging

Build with `--dart-define=FORTIS_ACCOUNT=true --dart-define=FORTIS_DIRECT_PRODUCT=true`
and `--dart-define=FORTIS_GATEWAY_CA=<base64-DER-public-CA>`. Pin this public
gateway trust anchor through the build. Use a fresh test installation and
an eligible account. Approve the app link or scan the QR, check the code,
sign the registry update with a passkey and finish sign-in on the device.

On bind the app fetches the selected public certificate group from
`https://vpn.fortisnet.io/v1/pins/<ipv4>.json`. It sends that same gateway
address to the account service for a local-v1 proof. See the
[dynamic mobile connection guide](dynamic-mobile.md) for first use, changing
regions, outage handling and certificate checks.
Native storage holds the proof, public client certificate and pinned group.
A single gateway can operate without standby. The app keeps virtual slot 29
and address 192.0.2.30 while each gateway claims its own adapter. A new group
requires a fresh profile. A missing CA or invalid group blocks setup.

See the [gateway implementation and earlier London measurements](https://github.com/FortisNet/fortiswire/blob/main/docs/direct-product-access.md).

## Native direct renewal on Apple and Android

The FORTIS_DIRECT_PRODUCT build flag now also applies to iOS and macOS.
Both Apple targets share Identity.swift and PacketTunnelProvider.swift.
The app stores the direct credential in the shared device-only Keychain
after checking the Secure Enclave public key. Only the configuration ID
and selected address go into the tunnel configuration. The two pinned
servers can be used for standby and recovery when the directory is down.
An explicit cached selection can start a handshake. A directory entry
alone can never add a pin.

Renewal preserves the installed route and certificates for the servers. Android's
foreground VPN service schedules renewal independently of the Flutter
activity. On Apple a cancellable task in the running packet tunnel does
the same. The issuer accepts renewal in the last five minutes. A device
normally chooses a time with 255–285 seconds remaining and signs the current
proof ID with its device key. A tunnel started inside this window can renew
immediately. The service keeps the unexpired proof through transient errors
and backs off for 5, 10, 20, then 40 seconds, adding 0–3 seconds each time.
Restoring the network can wake a parked retry. It cannot initiate a second
concurrent request or advance the normal renewal deadline. HTTP 401/403,
a non-extending renewal or expiry stops repeated attempts. The previous
proof ID, route, approved servers and expiry constrain replacement. Subsequent handshakes read the new proof. The next signed-in
bind is required if the device was offline through expiry. The operating
system may suspend timers and a stopped tunnel does not run this task.

### Permission and the two account requests

1. A tap records the current session and selected device. Android or iOS
   may display a system permission sheet. If the sheet reports success
   before the app resumes, wait at most two seconds for the resume event.
   A frame alone does not count. Timeout or cancellation consumes no time.
   Only a fresh tap can resume a timed-out attempt.
2. The challenge response supplies a nonce and a database timestamp. The
   app starts a stopwatch on receipt. The phone signs the nonce. A different
   session, wrong local key or cancelled intent prevents binding.
3. Bind sends the proof. Only a free Connect sets `connect`. The gateway
   pins still come from the catalogue and the trust anchor comes from the
   build. Before an idle paid replacement, check the installed expiry and
   native connection status again. A running tunnel handles its own renewal.

### When the free window ends

The gateway checks the JWT. Separately, the service returns `freeUntil` (UTC seconds) and `freeRemainingMs` (time left when the API replied). Android and Apple anchor that duration when saving the credential. The tunnel measures elapsed time including sleep. Network delivery, scheduling and device suspension can delay the local stop. A late timer grants no extra gateway access.

For example, at 10:00:00 the database creates a challenge. At 10:00:03
the server returns a credential with 900 seconds left. The app receives
it five seconds after receiving the challenge. At least two of those five
seconds were spent after the credential sample. The client uses 898.05
seconds, including a 50 ms rounding and drift margin. The API already
deducted time spent reading the plan. The UI and native installation
receive the same corrected duration. This never changes the signed JWT.

If the challenge itself took two seconds to arrive, those two seconds
remain uncertain. Never subtract an assumed network round trip. Missing,
inconsistent or old clock samples leave the original duration in place.
The method assumes a stable database clock. An expired reply cannot start
a new tunnel. No device wall clock is needed for this calculation.

The tunnel checks the saved profile again at the deadline. A paid replacement cancels the stop. An unreadable profile keeps the route while the tunnel retries. The same expired free window releases the route and sends a best-effort notification if allowed. A shorter credential expiring midway through a six-hour window still blocks traffic on failure. The phone’s own Always-on and lockdown rules stay in force.

### Android process recovery during free time

[Android protection and recovery](android-protection-continuity.md) includes the decision diagram, observed failures and Stage 3.24 qualification plan.

Android can kill the process owning the VPN while the screen is off. The
system closes its tunnel descriptor. Until the replacement tunnel exists,
traffic can leave through the ordinary network. Android blocking can reduce
that exposure. A successful recovery does not prove continuous protection.

1. An explicit Connect obtains the existing managed credential. After creating
   the VPN interface, the service stores the user's intent, the window end,
   a deadline measured by elapsedRealtime and the boot count together.
2. The separate guard listens for process death. A replacement service reads
   the locally authenticated profile, checks consent and compares the saved
   window and boot. It never calls the API to start another free window.
3. With a valid credential it establishes a new tunnel and authenticates with
   the gateway. With a short credential that expired during a longer window,
   it restores a blocking route only. No expired token is sent.
4. A refused extension near expiry does not invalidate the remaining free
   time. A terminal admission failure clears the restart request. A paid
   replacement cancels the free timer once observed.
5. Disconnect, revocation and planned expiry clear the request. A reboot,
   mismatched window or missing marker cannot automatically start free time.
   The app never changes Android's Always-on or blocking settings.

Example: a user connects at 09:00 for 15 minutes. Android kills the VPN at
09:08. If the guard can restart it at 09:09, at most six minutes remain.
A wake at 09:16 cannot request another window. If the user disconnected at
09:07, a late guard request cannot restore the old connection.

The normal connection notification stays quiet. An interruption uses its own
high-importance Android channel. Delivery depends on notification permission
and user settings. If Android stops the entire app, the guard may also be
unavailable. Avoid claiming that a notification or restart is guaranteed.

On Apple the app restores a saved on-demand preference on a connected status check after the extension installs paid credentials. If the app is closed this can wait until it reopens. Test expiry during sleep, with the UI closed, with notifications denied and with system blocking both enabled and disabled on isolated phones.

### Test process death on a disposable Android emulator

Run each command separately. The two lifecycle tests use a signed gateway
fixture with a debug-only deadline and kill the VPN process in forced Doze.
They require a new process, a different tunnel, a working HTTPS exit and the
original stop time. The capture verdict also covers the gap while Android
replaces the interface. Recovery can succeed while the packet test fails.

```sh
sh tool/lifecycle-android.sh free_process_death
sh tool/lifecycle-android.sh free_death_lockdown
sh tool/lifecycle-android.sh wifi_cellular ipv6_after_switch doze doze_lockdown
```

The managed test below uses the real Android Keystore and a local credential
fixture. It refuses renewal and uses closed gateway ports to exercise the
blocking path. It checks process death before and after credential expiry.
This complements the signed-gateway test. Neither delivers a real notification
via Google. For release testing use a physical phone, an authorized push test
app and a gateway allowing messaging ports. Confirm delivery before, during
and after sleep. Compare packet times on the access network and the gateway
exit. Check both Wi-Fi and cellular with IPv6, with and without blocking.
An idle socket alone cannot demonstrate that a notification used the tunnel.

### Test expiry in seconds

Run these commands from the VPN checkout. They leave the normal 60-minute introduction, 15-minute allowance and 180-minute interval unchanged.

| Command | What it checks |
|---|---|
| `python3 -B tool/free-window-lab/run.py` | Real Android VPN interface, independent app traffic and the native expiry timer. |
| `sh tool/test-ios-isolated.sh` | The iOS simulator compiles the extension and runs the shared deadline logic with a 250 ms fixture. |
| `(cd ../account-page && FORTIS_FLUTTER_LOCAL=1 npm test)` | The account tests move disposable PostgreSQL timestamps across expiry, cooldown and three more windows. They also test concurrent starts, signed credentials, linking, purchases and rewards. |

**Android setup.** Use an Apple Silicon development Mac with the API 35 ARM64 Google Play image, SDK command-line tools, OpenSSL, the offline Flutter and Gradle caches and a free emulator port 5584. Run `sh tool/build-android-wire.sh` first to build the JNI libraries. The test builds a disposable debug app, creates a fresh FortisLab emulator, grants test VPN permission there and removes the emulator afterward. The lab activities under `tool/free-window-lab` never ship in the app.

**What happens on Android.** The lab generates a temporary certificate for an Android Keystore key. It uses an unreachable loopback gateway, a synthetic credential and a simulated renewal denial. The activity exits after each command. A separate app connects to a TCP listener on the Mac's loopback address through the emulator's special host address. When the VPN holds the route, that connection must fail. When the route is released, the same connection must succeed.

| Accelerated case | Expected behaviour |
|---|---|
| Four-second credential in a 12-second window | At five seconds the failed tunnel still blocks traffic. At 12 seconds the service removes the interface and posts an expiry notice. |
| Eight seconds, screen off and notifications denied | On wake the interface is gone and ordinary TCP works again. |
| Ten seconds, disconnect and reconnect halfway | The second connection has about five seconds left. |
| Sixteen seconds, delay bind by 0, 2 or 10 seconds | The lab calls the production Dart timing function before installing the native fixture. Measure route removal and the first successful independent TCP probe separately. |
| Nine seconds, replace with a paid profile | The old deadline leaves the interface intact. Manual Disconnect releases it. |

Screen-off testing cannot guarantee deep sleep. These checks do not establish a successful gateway handshake, measure protected packets, test a real payment or run a routed iPhone VPN. Use isolated physical phones and a private gateway for those release checks.

## Hybrid enrollment and adaptive renewal

Start with the direct product staging configuration above. Rebuild the native FortisWire worker from the matching source. After cleaning build outputs, run `sh tool/build-hybrid.sh android`, `ios` or `macos` for the desired target, with FortisAuth checked out next to this repository. The helper targets Android arm64, iOS arm64 including simulator, and universal macOS. The native build scripts invoke this helper automatically. A build with a configured gateway CA selects direct enrollment by default. SQIsign-V enrollment and adaptive renewal are both enabled. Use `--dart-define=FORTIS_HYBRID_IDENTITY=false` or `--dart-define=FORTIS_ADAPTIVE_SESSION=false` only for controlled compatibility tests.

During pairing, [the identity helper](../lib/hybrid_identity.dart) runs the native signer in a Dart isolate. The software SQIsign-V secret passes through process memory and is stored in OS-backed secure storage. It lacks the hardware isolation of a non-exportable signing key. Only the public binding leaves the app. Keep its exact bytes across sign-ins because another signature may differ. A missing signer or mismatched stored identity blocks pairing.

For replacement, revoke the old device in the account portal first. Confirm withdrawal, sign out, choose **Replace local SQIsign identity**, then approve a fresh pairing with the owner passkey. Deleting local data alone cannot revoke a remote credential. The device limit still applies. Never paste vault contents into diagnostics.

The hybrid identity option leaves UDP key exchange unchanged. Test a revoked device, a replaced key, app restarts and both gateway directions before enabling strict enforcement.
## Selecting a regional gateway · Stage 3.26

The server directory answers where a customer can try to connect. A signed pin group determines which peers a credential may use. A server appearing on the globe cannot grant itself access.

1. Load the fresh directory. City-centre coordinates may come from operator inventory even when a city is absent from the built-in preview list. The optional disk cache keeps public browsing information only.
2. Resolve an exact selection or rank ready candidates within the requested country. Quick selection uses available load and directory quality information. A reported probe is from a network monitor, not a measurement from the phone.
3. A regional peer outside the installed group requires a new binding. While connected, disconnect before changing groups. A stale cached listing cannot initiate an authorized tunnel.
4. Fetch `/v1/pins/IP.json` or the default group when there is no selection. Reject the wrong group before a free window can start. Verify the signature, expiry and stored revision floor. Never trust a CA supplied by an ordinary directory reply.
5. Send the selected IP in `gateway` on the device-authorized bind request. The server derives pool membership and checks the applicable paid or free headroom. Renewal follows the original proof's group.
6. Install only a verified profile. Refresh native peer state before continuing. If a standby acknowledged first, the connection can still use the selected group's other authorized peer.

For example, a customer with a Warsaw profile can browse Singapore. When disconnected, selecting Singapore requires a fresh profile even if the Warsaw credential is still valid. If Singapore has no free places, the Warsaw credential cannot be reused to bypass that limit. An old cached city is useful for display only. Adding a city after this app version ships requires a new signed catalogue, with no city-specific application release.

Run `flutter test test/regional_gateway_test.dart`, the standard Flutter suite and `sh tool/test-direct-windows.sh`. Use a staging phone for the final check of native profile replacement, including a standby failure and an expired free window.
