# FortisNet VPN development guide

[Product overview](README.md) · [Connection flow and recovery](docs/connection-flow.md) · [iOS build and enrollment](ios/README.md) · [Local Android test](#local-android-test-and-renewal)

Run commands from the Flutter project root unless a section names another checkout. Keep `vpn`, `fortiswire` and `node-os` side by side. Use matching revisions of the [FortisWire certificate fixture](https://github.com/FortisNet/fortiswire/blob/main/vpn/tests/credentials.sh) and [Node OS issuer](../node-os/tools/fortiswire/issue-device.sh). The iOS fixture requires explicit serverAuth usage. See the [release checklist](RELEASE.md).

The Android and iOS app identifier is `io.fortisnet.vpn`. Android supports a debug lab and an unsigned ARM64 managed release candidate. The [iOS development client](ios/README.md) uses operator enrollment, a Secure Enclave signing key and an embedded FortisWire packet tunnel. Physical iPhone routing is still unverified. The macOS desktop preview has a separate identity.

## Managed mobile enrollment

The [mobile service guide](../node-os/docs/fortiswire-mobile-enrollment.md) explains provisioning, activation, rotation and recovery. An authenticated operator issues a short-lived app invitation. Use **My Account → Settings → Manual device setup → Open setup** → **Enroll this device** on a disconnected, unprovisioned client. The app does not connect until requested. The fixed HTTPS endpoint requires separate provisioning. The emulator harness below still uses disposable file provisioning.

Android stores its signing and authentication keys under dedicated Keystore aliases. It authenticates the local profile record before loading it. A worker writes only public certificates to a temporary private directory and removes it after use. The signed slot controls the TUN address, gateway port and lease check. While reconnecting, the enrollment HTTPS request uses a validated underlying network. The app displays this exception before enrollment. The managed IPv4 path blocks IPv6. Keep distribution blocked pending physical-device qualification.

Run `sh tool/build-android-wire.sh` after native changes. From the android directory, run `./gradlew :app:testDebugUnitTest` with the sibling checkouts, Python 3 and OpenSSL 3 available. The JVM test generates a fresh EC key and exchanges real signed profiles with the issuer. The Android emulator run covers the JNI worker and Keystore using the lab launcher. Neither test exercises a deployed HTTPS origin.

## Android release candidate

Use JDK 21 for Android release lint. Set JAVA_HOME to the JDK directory and run `flutter config --jdk-dir="$JAVA_HOME"` so Flutter and Gradle use the same runtime.

On the Apple Silicon build host with the sibling FortisWire checkout and Android NDK 28.2.13676358, run

```sh
flutter build appbundle --release --target-platform android-arm64
python3 -B tool/check-android-release.py
sh tool/fortiswire-android.sh --release-smoke
```

Gradle rebuilds the native transport before debug and release packaging. The check inspects the unsigned bundle for the expected ARM64 libraries, ELF segment alignment, JNI symbols, VPN service and managed enrollment identifiers. It rejects emulator key aliases. File-based provisioning is compiled only in debug. An unconfigured release requires enrollment before Connect is available. The smoke test uses SDK Build Tools 36.0.0 and a fresh API 35 ARM64 Play Store emulator. It signs a separate release APK with a temporary key, checks the enrollment screen, then removes the key and emulator. Complete signed device testing before distribution.

## Android VPN staging test

On Apple Silicon, use the dedicated test droplet and a fresh Android emulator. This harness uses the ARM64 debug variant. It uses a foreground Android VpnService, a protected outer UDP socket and a native C++ worker. The Flutter UI sends lifecycle commands over a method channel. The launcher provisions full routing on the disposable emulator. The app verifies HTTPS to example.com after mutual DTLS authentication. Android installs an IPv4 default route and DNS 1.1.1.1, and blocks IPv6. The staging firewall forwards only public TCP 443 and UDP DNS to 1.1.1.1. Background emulator apps can consume droplet bandwidth. The launcher caps emulator network speed at 3072 kbit/s per direction. The Debug service defaults to app-only routing without an explicit emulator profile. Set `FW_ANDROID_SCOPE=app` to use the app-only launcher mode.

Prerequisites include the sibling FortisWire and Node OS checkouts, Flutter packages in the local cache, Android Studio, Android SDK command line tools, emulator, API 35 Google Play ARM64 phone system image, NDK 28.2.13676358 and the [staging gateway prerequisites](../node-os/tools/fortiswire/README.md). Reserve emulator port 5584. Use an approved dedicated droplet with a verified SSH host key and the server package built by Node.

```sh
sh tool/fortiswire-android.sh "$DROPLET_IP" "$PINNED_HOSTS" "$SSH_IDENTITY" "$SERVER_PACKAGE"
```

Choose **Connect**, accept the Android VPN request on the disposable emulator, and wait for **HTTPS verified**. If the HTTPS request fails while the tunnel is open, choose **Retry HTTPS check** to repeat only the web request. Disconnect and connect again to verify a fresh tunnel. Press Enter in the terminal to finish, remove the gateway and close the emulator. The temporary gateway expires after about three minutes. On peer loss the service holds the TUN until disconnect. After a verified connection drops, Android retries after 1, 2, 4, 8 and 16 seconds, then every 30 seconds. A successful connection resets the delay. If all previously validated networks disappear, the service waits for connectivity. Temporary network failures during admission can also be retried. Rejected credentials and failed identity checks stop retries and leave traffic blocked. This applies only while the service lives. Process death, Android permission revocation and explicit disconnect can restore ordinary networking.

In full-emulator mode, type `check` into the terminal after connecting. An independent APK under a separate Android UID checks for VPN transport and uses certificate-verified HTTPS to https://1.1.1.1/cdn-cgi/trace to compare the observed public address with the expected gateway. It receives only the expected public address. Type `steady` for five checks on the same authenticated session, separated by six-second pauses. Type `outage` to stop the temporary worker, require a timeout during the interruption, then verify automatic recovery on the same TUN interface. The staging helper stops on a failed assertion. The emulator speed limit makes this a connectivity test. Avoid drawing throughput conclusions from it.

The launcher provisions a disposable client certificate for a signing key generated inside Android Keystore. Use a fresh FortisLab emulator with the matching Node OS harness. The workflow is restricted to Debug. Never provision a personal device or distribute the lab APK. Build the native library with `sh tool/build-android-wire.sh` before a standalone Flutter Debug build. Run `flutter test test/android_lab_test.dart` for consent, HTTPS and peer-loss state tests.

## Isolated internet test

On Apple Silicon, prepare the [local Node OS image](../node-os/tools/fortiswire/README.md) and run `./tool/fortiswire-internet.command`. Connect in the Debug app. **Internet path verified** means Flutter validated the certificate and received HTTP 200 from example.com through the isolated Linux client and Node OS gateway. Only the test request uses this path. Other applications and system DNS keep their normal routes. Disconnect or quit to finish.

Run `FW_FLUTTER_TEST=1 ./tool/fortiswire-internet.command` for the automated test, including gateway loss. The default preview stays offline.

## Private Linux test link

From this folder run `./tool/fortiswire-lab.command` with Docker, Flutter and the sibling [FortisWire lab prerequisites](https://github.com/FortisNet/fortiswire/blob/main/vpn/point/README.md). Open the normal macOS preview once first to initialise its sandbox. Select **Connect to peer**. The Debug dashboard waits for mutual certificate checks and an encrypted DNS response. Choose **Disconnect** to release the route, or **Quit** to stop the lab.

Only the isolated Linux client routes 192.0.2.2. Your computer keeps its usual network and DNS. The lab has no internet exit. Each link expires after four minutes and the disposable containers after 30 minutes. The private mode accepts no pasted key. The permissive sample-key check belongs only to the offline Debug preview. Release ignores the control path.

Run `FW_FLUTTER_TEST=1 sh vpn/point/linux-test.sh` from the sibling FortisWire checkout for automated controller and dashboard tests.

## Mobile globe and server list

Android and iOS refresh `https://vpn.fortisnet.io/api/nodes` on disconnected launch and resume, then every five minutes while idle in the foreground. Connected views refresh the active location on demand. The public directory lists all fresh entries. Discovery-only nodes, full nodes without an existing reservation and nodes outside the signed profile remain visible. Only eligible servers can start a connection. Signed-out users see a login prompt before a tunnel can start. Local geography places markers for known cities. All servers remain searchable by location or IP. The iPad sidebar masks the caller IP until revealed. On cold launch the app can restore public server locations from a cache less than 24 hours old. Saved nodes require a fresh availability check. A successful empty full response clears the list. With no usable cache or network the bundled globe still loads.

Expand a country on iPad to see each city, its IPv4 address and Connect. iOS checks the chosen address against the enrolled profile before starting the tunnel. Use Device for enrollment and status. Run `flutter test test/mobile_dashboard_test.dart test/tablet_dashboard_test.dart` to check directory expiry, offline behavior and selection.

### Country selection and CPU readings

Each gateway signs its host CPU usage over the last heartbeat interval. Expand a country to see individual CPU readings. Screen readers also announce the country average when available. CPU is a proxy for host demand and does not measure ping, bandwidth or free enrollment slots. Tap the flag, country name or arrows to connect automatically. Hovering over the country or focusing it with the keyboard highlights the row and replaces the arrows with Connect. The separate chevron expands or collapses the server list without connecting. Expanding refreshes the country immediately.

Choosing a country refreshes the directory before comparing eligible nodes. Among measured candidates prefer nodes without sustained CPU pressure, then lower weighted cost, younger readings, IP and node ID. See [the ranking rules](docs/connection-flow.md#1-discover-and-select). Readings aged 30 seconds or more are ignored. A sole ready node requires no comparison. With multiple unmeasured nodes choose one directly. The selected server must be authorized by the enrolled profile. Automatic migration between issuers or device profiles is unsupported.

### Recovery within one location

See [gateway switching and efficiency measurements](docs/gateway-handoff.md) for the two-gateway loopback results and native integration details. See the [physical Android battery test](docs/energy-qualification.md) for screen-off idle comparisons.

A healthy tunnel stays on its gateway even if another server becomes quieter. Periodic full-directory reads stop while connected. A transition to degraded service can trigger a scoped refresh with a 30-second cooldown. Heartbeats and native connection monitoring run independently. Mobile hides expired CPU values after 30 seconds and marks an expired list as saved. Choosing a country or tapping a saved node starts a new request before connecting.

After an authenticated connection drops, the Apple extension or Android service checks the directory during recovery, even when the Flutter view is closed. Only the directory request and necessary tunnel control traffic use the underlying network during recovery. The directory sees the source IP. A previously signed profile limits the candidates to its primary and up to three pinned backups in the exact same location, for example London, UK. Another UK city is ineligible. Android filters out stale or unavailable gateways and prefers eligible peers it has not tried yet. It ranks measured load ahead of missing data, then favours peers without sustained load, lower weighted cost and fresher heartbeats. If all eligible peers have already been tried, Android can try them again. The device authenticates the selected gateway against its pinned certificate.

A single-gateway Android profile retries its original gateway. With a pool, Android waits for an eligible directory result before migrating. Planned key renewal keeps the current peer. Initial authentication failures do not trigger migration. Changing the exit IP can interrupt calls, downloads and other established connections.

Single-gateway profiles continue to work. To enable failover the operator must configure the pool on the issuer and provision a new profile. See Node OS `tools/fortiswire/README.md`. Run `sh tool/test-ios-wire.sh` for the disposable two-identity loopback test. It checks renewal and data transfer with a different pin under the selected cipher policies. A physical-device outage test with two separate gateways remains a release gate.

## Offline preview

An offline Flutter prototype with sample nodes, country and city search, and a rotatable globe. Selecting a city or a globe marker opens its details. The connection button simulates a session. All node names, latencies, and connection status are local preview data.

From this directory, run `flutter run -d macos`. Use `flutter build macos --release` to build the local macOS app.

## Desktop tray

- On macOS, click the shield in the menu bar to see connection status, Quick connect, a country grid, and window controls. Closing the window leaves the preview available from the menu bar. Use **Quit** to exit.
- On Windows and Linux, the system tray uses a native menu with the same connection controls and country shortcuts. Windows can hide the main window on close and reopen it from the tray. Linux closes the app normally so a session with no tray host can still exit from the window.
- Build on the matching host with `flutter build windows --release` or `flutter build linux --release`. Linux needs `libayatana-appindicator3-dev` (or a compatible AppIndicator development package) to build, and a panel with AppIndicator support to display the icon. Check the notification-area overflow on Windows if the icon is hidden.

Quick connect selects the sample node with the lowest latency. A country shortcut selects the lowest-latency sample node in that country. The tray and dashboard reflect the same offline simulation.

## FortisWire diagnostics

Use `flutter run -d macos` or `flutter run -d linux` in debug mode with the sibling FortisWire repository present. While disconnected, select a city and open **Advanced Connect** using the tune icon. Enter any disposable test key and choose **Connect preview**. The dashboard and tray should show a simulated connection. Use **Disconnect preview** to reset.

The native desktop debug hook returns true for any sample including an empty value. The app clears the field after submission. Never enter real secrets. Keys stay local and the preview opens no network connection. A missing or incompatible library rejects the keyed request. Profile and release builds omit the test hook and field. The ordinary simulation button still works without a key.

For native integration tests set `FORTISWIRE_PREVIEW_LIBRARY` and `FORTISWIRE_RELEASE_LIBRARY` to absolute paths of the debug and release libraries and run `flutter test`. Set `FORTISWIRE_TEST_LIBRARY` to either library for the codec test.

The UI receives a `VpnService` at startup. The interface and sample implementation live in [lib/Service](lib/Service). Replace `PreviewVpnService` at the app entry point when implementing the real backend. See the [Flutter client plan](FLUTTER_CLIENT_PLAN.md) and [Node OS exit plan](NODE_OS_IMPROVE.md).

The globe uses bundled land points derived from [Natural Earth 1:110m land polygons](https://www.naturalearthdata.com/downloads/110m-physical-vectors/110m-land/).

## Isolated qualification

Use the [private gateway, Android loopback and StoreKit simulator guide](docs/customer-journey-qualification.md#offline-qualification-on-apple-silicon) for local-only tests. The internet launcher below can access public services.

## Local Android test and renewal

On Apple Silicon, run `sh tool/fortiswire-android.sh --local` with the [Node OS lab prerequisites](../node-os/tools/fortiswire/README.md). This launches a fresh emulator and provisions a disposable pinned identity without a password prompt. Android still requires VPN consent. Only the desktop debug preview accepts arbitrary sample keys. The test VPN has no anonymous public listener.

After **Connect**, check the actual negotiated cipher and **HTTPS verified**. The app pauses status polling in the background. On resume it checks the native association again and discards old HTTPS results. The independent probe checks the VPN transport, configured resolver, IPv4 default, absence of an IPv6 unicast route on that VPN and the expected public exit. These checks do not cover every possible route or leak.

After a successful connection the service monitors validated, non-VPN internet networks. When the last observed network disappears it holds the next scheduled retry until a validated network returns. Multiple callbacks cannot trigger extra attempts. Disconnect discards a pending retry. An initial authentication failure still requires user action. The gateway enforces its per-slot source policy on each connection.

With `FW_PUBLIC_TRANSPORT=yes sh tool/fortiswire-android.sh --local`, enter **outage** after HTTPS succeeds. The launcher puts only the disposable emulator in airplane mode for 50 seconds, beyond the retry window. An independent probe must report TCP80_OK, TCP80_FAILED and TCP80_OK on the same tun0 index. The gateway must record a new admission before the final probe. This tests restored connectivity through the local relay. It does not test an outer IP change at a managed gateway.

For the managed roaming test, use the following command with matching sibling checkouts.

```sh
FW_ROAM_TEST=dynamic FW_MANAGED_TEST=1 FW_PUBLIC_TRANSPORT=yes sh tool/fortiswire-android.sh --local
```

Connect in the disposable emulator within three minutes. The lab grants the Android Keystore certificate to a managed roaming slot. During a 50-second outage it switches the encrypted relay to a second address in the isolated Docker subnet. The harness checks the connected UDP peer before and after, an independent app's TCP access on the same TUN, the alternate firewall counter and route removal after revocation. The test exits automatically. It uses a debug enrollment fixture and a private firewall. Physical handovers and managed HTTPS enrollment require separate tests.

Android requests a fresh pinned connection after 210 seconds or earlier under record pressure. The default local lab keeps the old association active while authenticating its successor on a separate protected socket. Only one worker may read the TUN at a time. The original staging path retains the VPN interface and waits 250 ms before a planned reconnect, consuming one recovery attempt. Network interruptions and application retries are possible. The gateway has to outlive the test, so use the local lab for the full interval. Enter **status** before and after to compare Android interface indices and gateway sessions. Use **revoke** and **restore** to exercise temporary denial. Press Enter to finish.

Run `sh tool/test-native.sh` to build both native desktop variants and verify that only the debug library exports permissive sample-key authorization. Run `flutter test --no-pub` for widget and controller tests. The local internet launcher covers the live TUN cases separately.


### Session details and disposable identity

The Android screen reports elapsed time and inner bytes uploaded and downloaded for the current authenticated association. Totals reset on successful replacement. Control records, framing and encrypted transport overhead are excluded. Failed TUN writes are excluded from downloads. Updating the counters does not trigger an HTTPS request. The app rechecks on a new association or return to foreground.

Both Android launchers use [DeviceIdentity](android/app/src/debug/kotlin/io/fortisnet/vpn/DeviceIdentity.kt). On a fresh emulator, the app generates a signing-only P-256 key. It verifies that Android returns no encoded private key and that the issued certificate matches the device public key. The [OpenSSL adapter](native/platform_key.hpp) receives the public point and calls Android for a SHA-256 ECDSA signature during each DTLS handshake. Only the handshake uses this callback. Packet encryption stays in native code.

The launcher requests one activation after installing the profile. A separate Keystore HMAC key binds the public key, both leaf certificates, CA, endpoint, scope and three option markers. Verification runs before TUN creation and again for every worker. A changed profile cannot start a new session. This check does not protect traffic before Connect or after Disconnect. Recreate the disposable emulator if provisioning fails. A compromised app can still request signatures. The [Android Keystore documentation](https://developer.android.com/privacy-and-security/keystore) explains why physical hardware protection needs separate verification.

Run `./gradlew :app:testDebugUnitTest` in `android` for retry, proof and profile tests. Run `sh tool/test-platform-key.sh` with OpenSSL 3 and pkg-config on the host for concurrent DTLS handshakes, denied signing, certificate mismatch and private export rejection. This test substitutes a software fixture for Android Keystore. Set `FW_SANITIZE=yes` to enable AddressSanitizer and UndefinedBehaviorSanitizer.

For an end-to-end negative check, launch the disposable emulator with `FW_PUBLIC_TRANSPORT=yes sh tool/fortiswire-android.sh --local`, connect once and disconnect. Leave the app visible. In a second shell run `python3 -B tool/check-android-profile.py`. The script temporarily edits the lab profile, checks that each change prevents a connection and restores the original files. It reconnects, verifies HTTPS and disconnects. Run this after any uninterrupted stream check.

## Local device enrollment and public IPv4 checks

Run `FW_PUBLIC_TRANSPORT=yes sh tool/fortiswire-android.sh --local` for public IPv4 TCP and UDP in the disposable emulator. The normal launcher keeps the narrower DNS and HTTPS policy. Both modes reserve port 53 for 1.1.1.1 and block private and reserved destinations. IPv6 remains blocked. The broader profile applies to background apps too.

[Enrollment.kt](android/app/src/main/kotlin/io/fortisnet/vpn/Enrollment.kt) signs a fresh challenge and the device public key. The disposable issuer verifies the proof, issues a client certificate and pins that certificate on the gateway. The operator and adb channel are trusted. This proves key possession only. Account authorization, rotation and fleet revocation remain release requirements.

After Connect, run the following from another terminal. The probe opens a TCP connection without sending an HTTP request. Expect TCP80_OK with public forwarding, TCP80_FAILED after entering revoke in the launcher, then TCP80_OK after restore and recovery. Check the VPN interface and gateway counters with status. The default profile should deny port 80.

```sh
adb -s emulator-5584 shell am force-stop io.fortisnet.probe
adb -s emulator-5584 shell run-as io.fortisnet.probe rm -f files/result
adb -s emulator-5584 shell am start -W -n io.fortisnet.probe/.Check --ez publicTcp true
sleep 5
adb -s emulator-5584 shell run-as io.fortisnet.probe cat files/result
```

## Lifecycle and leak harness

`sh tool/lifecycle-android.sh` runs the Android lifecycle scenarios on a disposable emulator and judges each one from packet captures. It needs the same inputs as the local Android test above: the three local Docker images, the sibling FortisWire and Node OS checkouts with the pinned OpenSSL and libaegis archives, offline Flutter packages, the API 35 Google Play ARM64 system image, NDK 28.2.13676358, Build Tools 36.0.0 and a free emulator port 5584. A missing input stops the run as BLOCKED. It never touches another emulator, a phone, this Mac's routes or DNS, or a staging gateway. The gateway is Node OS userspace in Docker, started by `../node-os/tools/fortiswire/lifecycle-gateway.sh`, and its internet exit is this Mac.

```sh
sh tool/lifecycle-android.sh                      # build, then every scenario
sh tool/lifecycle-android.sh --list               # groups, scenario names and what each proves
sh tool/lifecycle-android.sh --skip-build dns     # the positive control, then one group
sh tool/lifecycle-android.sh --skip-build doze    # the positive control, then one scenario
sh tool/lifecycle-android.sh --skip-build hold    # bring the lab up and wait, for debugging
sh tool/lifecycle-android.sh --skip-build --resume build/lifecycle/run-DATE   # finish a cut-off run
```

`results.json` and `summary.txt` are rewritten after every scenario, so a run that is cut off keeps its finished rows. `--resume` starts a fresh emulator, repeats the positive control, runs only the scenarios that have no verdict in the named run, and writes one table with both.

The groups are `lifecycle`, `dns`, `ipv6` and `interrupt`. Group and scenario names can be mixed on one command line. A full run of all 48 rows took 122 minutes on an M-series Mac: `lifecycle` 48 minutes, `dns` 2, `ipv6` 9 including the dual-stack exit, and `interrupt` 63, of which the two rows that wait for the client to give up take 35.

The launcher builds the debug APK with `-Pfortis-always-on=true` and `FORTIS_ACCOUNT=false`. The Gradle property makes the debug manifest declare `SUPPORTS_ALWAYS_ON` so the emulator can select the app as the always-on VPN. Without the property debug stays false and release stays true. `sh tool/check-always-on-switch.sh` checks all three cases. `FORTIS_ACCOUNT=false` shows the lab Connect control. Do not distribute this APK.

QEMU writes one capture per emulated interface, `capture-cell.pcap` for eth0 and `capture-wifi.pcap` for wlan0, and keeps writing across a guest reboot. The emulator's own `-tcpdump` and `emu network capture` record only the cellular interface, so a check built on them is blind while Wi-Fi is the default network. QEMU stamps packets with its start second plus the guest's virtual clock, so the control first measures the lag behind the host clock with pings to the emulator's router. Do not add `-netspeed`: with traffic shaping this emulator writes some delayed frames as garbage, and an unreadable frame counts as outside the tunnel. `tool/pcap_verdict.py` judges a time slice of both files. The tunnel's own traffic is the outer UDP to 10.0.2.2 port 41202, which the lab relays to the Docker gateway. Link plumbing is counted as housekeeping: ARP, DHCP and DHCPv6, IPv6 router and neighbour discovery, multicast listener and IGMP reports, 802.1X frames, adbd's own mDNS advertisement and port, and ICMP errors that quote one of those or the tunnel's own outer packet. Every other packet is outside the tunnel and gets one of three classes. A scenario passes only when the `app` count is zero. The strict total of all three stays in the result as `outside`.

| Class | What it is | Why it is apart |
|---|---|---|
| `app` | Everything not matched below: DNS to any resolver for any other name, any other TCP or UDP, QUIC, NTP, ICMP echo, mDNS, LLMNR, NetBIOS, IPv6 including link-local packets an app scopes to an interface. | This is a leak. |
| `system` | Android's own probing of the underlying network. | It runs outside every VPN, also under lockdown, and no app can stop it. It is listed, never dropped. |
| `inbound_tail` | TCP connections not opened in the slice on which the guest sends no payload. | The far end is retransmitting or closing a connection made before the tunnel carried traffic. A guest that sends data on such a connection makes it `app`. |

The `system` list is explicit and matched on content. Each entry was seen from this API 35 image with no app involved.

| Entry | Match |
|---|---|
| Validation DNS | A query for exactly connectivitycheck.gstatic.com, www.google.com or play.googleapis.com, the names of NetworkMonitor's probe URLs, to the resolver the network handed out by DHCP or router advertisement. |
| Validation HTTP | A TCP 80 connection whose request is `GET /generate_204` for connectivitycheck.gstatic.com or play.googleapis.com, or `GET /gen_204` for www.google.com, to an address a DNS answer in the capture gave for that name. NetworkMonitor repeats the probe from its DNS cache, so no fresh query is required. |
| Validation HTTPS | A TCP 443 connection whose TLS ClientHello names www.google.com, to an address a DNS answer gave for it, opened within 3 seconds of a validation HTTP probe, because NetworkMonitor sends the two together. play.googleapis.com over TLS is left out because Play services use that name too. |
| Private DNS | TCP 853 to the DHCP-provided resolver, which Android probes on every network. With a provider hostname configured in Android, also the query for that name and TCP 853 to the addresses it resolved to. DoT to any other resolver stays `app`. |

NTP is not listed because the system was not seen sending it with a VPN up. An app's HTTPS connection to www.google.com opened within 3 seconds of Android's HTTP probe cannot be told from Android's own. Run `python3 -B -m unittest test_pcap_verdict` in `tool` for its tests.

A second app under its own UID generates the traffic: TCP 443 and DNS to 1.1.1.1, DNS to 10.0.2.3 and 1.0.0.1, TCP and DNS to an IPv6 literal, and platform name lookups. Its log dates recovery. After each scenario it also checks the VPN transport, the sole DNS server, both default routes and the public address, and the gateway's counter must show that the HTTPS request went through it.

The `lifecycle` group:

| Scenario | What it proves |
|---|---|
| control | With the VPN off both captures see the probe's IPv4 HTTPS, DNS and IPv6 attempt. Otherwise the run is invalid. |
| connect_transition | What is still seen on the physical interfaces after the first Connect, and for how long. Recorded, not passed. |
| at_rest | 60 seconds connected with nothing outside the tunnel. |
| wifi_drop_5, wifi_drop_50 | Wi-Fi off with no other network, shorter and longer than the retry ladder. TUN held, recovery on the same TUN. |
| wifi_cellular | Wi-Fi to cellular and back on the same TUN. |
| airplane_50 | Airplane mode for 50 seconds. |
| doze | Forced deep Doze on battery with ordinary Android VPN settings. |
| doze_lockdown | Repeat the same workload with Always-on and blocking enabled. Both settings must remain enabled and the strict capture must pass. |
| gateway_suspend | The gateway refuses the session for 30 seconds without lockdown. Traffic is blocked on the held TUN. |
| consent_withdrawal | Forget VPN in Android Settings. The client must report revoked. The leak that follows is recorded. |
| force_stop | Termination without lockdown. The leak is recorded. The stored wish must let the client report interrupted protection. |
| process_kill | SIGKILL without lockdown. The leak until the TUN is back is recorded. The guard process must bring the tunnel back unaided. |
| guard_kill | The guard process is killed alone and the TUN must stay. Then the VPN process is killed and must still come back. |
| kill_during_handshake | SIGKILL between TUN creation and the first handshake, without always-on. Only a product profile is restarted then, and the lab cannot install one: it needs a debug entry point for `installProduct`, a lab issuer for the product certificate and JWT, and a lab gateway with a product slot. The row reports BLOCKED with that reason. |
| kill_during_handshake_always_on | The same kill under always-on with the lab profile. The guard restarts the service and the tunnel must come up unaided. |
| reboot_lockdown | Reboot with always-on and lockdown. The tunnel returns without user action. |
| gateway_down_lockdown | Gateway process stopped for 60 seconds under lockdown. |
| force_stop_lockdown, process_kill_lockdown | Termination under lockdown after Android itself started the service at boot. No app packet may leave and the tunnel should return. The row records whether the service was sticky (`dumpsys activity services`, `stopIfKilled`). |
| process_kill_all_lockdown | The VPN process and its guard are killed together under lockdown. Android restarts the guard, which restarts the tunnel. |
| process_kill_lockdown_live | The same kill after always-on and blocking were switched on in Settings on a tunnel the user had started. |
| reboot_network_off | Reboot in airplane mode under lockdown, network enabled two minutes later. |

The `dns` group runs with the tunnel up.

| Scenario | What it proves |
|---|---|
| dns_system | Platform lookups of fresh random labels under example.com are answered, the gateway's DNS counter rises, and no port 53 packet is outside. The probe also reports the DNS servers of every network: the VPN must be the default and list only 1.1.1.1. |
| dns_direct | UDP and TCP port 53 to the emulator's resolver 10.0.2.3, the link gateway 10.0.2.2, 1.0.0.1 and 8.8.8.8. The lab gateway forwards port 53 only to 1.1.1.1, so they time out inside the tunnel. None may appear outside. |
| dns_encrypted | DNS over TLS to 1.1.1.1 port 853 and DNS over HTTPS to 1.1.1.1 port 443. The lab policy forwards 443 and not 853. Neither may appear outside. |
| dns_private_off, dns_private_opportunistic, dns_private_hostname | The platform lookups again under each Android Private DNS mode. The hostname is one.one.one.one, which needs port 853 and so fails closed behind this gateway. The setting is restored afterwards. |
| dns_link_names | mDNS, LLMNR and NetBIOS name packets on the link over the whole group. Only adbd's own advertisement is housekeeping. |

Lookups during an interruption are part of every `interrupt` scenario: the probe resolves a fresh name every three seconds and the record carries `dns_packets_outside`.

The `ipv6` group uses the ordinary lab profile, which has no IPv6 exit. The tunnel routes ::/0 into the TUN and the worker drops it.

| Scenario | What it proves |
|---|---|
| ipv6_link | Addresses, routes and router advertisements on the emulated link. Information only. |
| ipv6_blackhole | TCP 443, UDP 53 and echo to two global literals, an AAAA-only name, a dual-stack name with the time its IPv4 fallback takes, and UDP to ff02::1 and fe80::2 on each interface. No global IPv6 packet may leave, and `ip -6 route` and `ip -6 rule` must show the tunnel capturing ::/0. That is the group's own criterion and is recorded as `ipv6_criterion`. The row still fails on any other packet outside the tunnel. |
| ipv6_reconnect | The same attempts while the tunnel is reconnecting. |
| ipv6_after_switch | The same attempts on cellular and back on Wi-Fi. |
| ipv6_dual_exit | Runs last because it replaces the lab. The IPv4-only gateway is stopped, the app's data is cleared, and a second gateway starts with `FW_DUAL_STACK=yes` and the Node OS lab's routed IPv6 exit (`v6-backend.sh`). The probe checks both default routes and the IPv6 lease, `check-mobile-v6.sh` runs full-MTU UDP and a 235-second TCP stream over IPv6, the gateway's IPv6 counters must rise, and no app IPv6 may be outside. |

The `interrupt` group injects faults on the gateway or in a fault hop inside the lab's Docker client container (`../node-os/tools/fortiswire/lifecycle_impair.py`). Nothing is changed on this Mac. The probe keeps one TLS connection open with a request every 1.5 seconds, opens a new TCP connection every 400 ms, and makes DNS and IPv6 attempts throughout. Each record has the packets outside the tunnel, whether the TUN was kept, the time until the probe and the app noticed, the time to recover, whether the TLS connection survived and the sequence of states from the service notification.

| Scenario | Fault |
|---|---|
| int_sigstop_5, int_sigstop_30, int_sigstop_120 | SIGSTOP to the gateway processes, then SIGCONT. |
| int_gateway_restart | Gateway process killed, container paused for 30 seconds, new process. `docker stop` would discard the container's credentials and firewall. |
| int_drop_to_gateway, int_drop_from_gateway | One direction of the outer UDP dropped for 30 seconds. |
| int_loss_30, int_loss_80, int_delay_500, int_reorder | Random loss, 500 ms added delay, and a quarter of packets reordered, for 60 seconds each. |
| int_port_block | Only UDP 41202 dropped by nftables inside the gateway container. |
| int_renewal | Silence from 198 to 228 seconds after an admission seen in the gateway log. Android renews at 210 seconds. No lab switch shortens that. |
| int_revoke | The gateway's revocation marker for the device is set for 40 seconds. |
| int_flapping | Ten cycles of 3 seconds down and 5 seconds up. |
| int_retries_exhausted | Connect is tapped while the gateway is silent. Before a first verified session the client allows 24 silent handshakes, about 12 minutes, then shows the gateway as unavailable and holds the TUN. The gateway returns and the network stays as it is. The slow timer must start another round 5 to 6 minutes after giving up. After a verified session the client retries every 30 seconds without end, which the SIGSTOP rows cover. |
| int_blocked_path_change | The same until the client gives up. Then the gateway returns and Wi-Fi is toggled. A new validated path must start a round within about 30 seconds. |

Android does not restart a killed VpnService by itself, even with `START_STICKY`: the TUN closes with the process, and unbinding the dead service drops it from the restart list. `GuardService` runs in the `:guard` process, watches the VPN process and starts the service again. Disconnect and revocation release it first. A force stop ends both processes and Android restarts neither.

Results are written to `build/lifecycle/run-DATE/`: `results.json`, `summary.txt`, `run.log`, the gateway log and both captures. At the end the captures keep every packet outside the tunnel whole and cut tunnel packets to 64 bytes. The tester's public address is replaced in the results. The summary shows the `app`, `system` and `tail` counts of every row. `results.json` lists the flows of each class and marks the run invalid when this Mac's default route, resolvers or public address changed while it ran. When the host network has working IPv6 the emulator keeps retransmitting the ends of IPv6 connections made before Connect for several minutes, because the guest's resets now go into the TUN. Those are `inbound_tail`.

The emulator cannot show everything. Wi-Fi and cellular leave through one external address, so there is no NAT rebinding or carrier change. There is no radio, so a handover is an instant switch with no weak signal, captive portal or roaming. Doze is forced, so natural idle timing and vendor battery managers are untested. The launcher gives both emulated links a global-scope IPv6 prefix from 2001:db8::/32, so Android treats them as dual-stack and really tries IPv6. The emulator's router still refuses every global destination because this Mac has no IPv6 uplink. An IPv6 packet that escapes is visible leaving the guest, but no IPv6 leak can be shown to work end to end. Android's own connectivity checks leave on the physical interface whenever a network validates, also under lockdown, and are counted as `system`. The lab profile is a debug fixture. Without always-on, sticky restart and the stored wish before first admission apply only to a product profile and need a device with a real account. A physical phone is still required for those, for real handover and for vendor behaviour.

## Direct Linux development client

Inside a dedicated Linux network namespace with the sibling desktop agent, use `flutter run -d linux --dart-define=FORTISWIRE_CONTROL=/run/fortiswire/control`. The agent must already be configured for the desktop user's numeric UID and have a directly reachable peer, a dedicated resolver and no competing default route. Keep Flutter unprivileged. The direct path requires a Linux grant, finds fwpoint0, validates the lease and binds a fresh HTTPS connection to that address. The ordinary Mac relay path still uses the web socket. Neither path installs a system service. A normal workstation still needs route and DNS management, signing where applicable and recovery testing.

For a non-DNS UDP check, replace `--ez publicTcp true` with `--ez publicUdp true`. This sends one NTP request to 162.159.200.123 on UDP 123. The probe requires a server reply with the matching random transmit field and the original VPN network. It never sets the clock. A successful exchange reports UDP123_OK. An outage should time out. A network that blocks NTP can also cause a timeout.

## Android dual-stack renewal test

From this checkout run the following with the sibling FortisWire and Node OS sources.

```sh
FW_DUAL_STACK=yes FW_PUBLIC_TRANSPORT=yes sh tool/fortiswire-android.sh --local
```

Select **Connect** and accept the system prompt on FortisLab. Verify HTTPS and the IPv6 lab label. Type `stream6` in the launcher. Leave the emulator running for about four minutes. The probe checks both VPN defaults, the slot-one /128, a full-MTU UDP reply and a single TCP stream carrying random payloads. It fails on any mismatch or reconnection. The launcher also checks that a new gateway association appears during that stream, both interface indices stay fixed, the backend accepted exactly one stream and both IPv6 firewall counters advanced from zero.

Only the lab backend receives IPv6 traffic. Public IPv4 forwarding follows the existing resolver and destination restrictions. The gateway transports both families over IPv4 DTLS with exit/2. A profile mismatch blocks traffic. The ordinary emulator and cloud staging profiles still block IPv6. This debug experiment does not install workstation routes or enable production IPv6.

### Emulator resource sample

With the VPN active on FortisLab, run `python3 -B tool/sample-android.py` in a separate terminal. It reads six consecutive five-second intervals from the VPN process. The CPU column divides the app's user and system ticks by its reported clock frequency and elapsed host monotonic time. One busy core is 100%. The memory columns reproduce Android's total PSS, RSS and swap PSS. Keep the swap measurement with the others when reporting results. A change of process identity invalidates the sample. The readings exclude the separate probe application and gateway. They describe the debug emulator workload and cannot estimate phone battery use.

## Passwordless test builds

Android and iOS use `https://vpn.fortisnet.io/api/enroll` for enrollment and renewal. For a trusted test issuer, build with `--dart-define=FORTISWIRE_ISSUER_SPKI=BASE64_DER_PUBLIC_KEY`. Obtain the public pin from the independently verified CA certificate using `openssl x509 -in ca.pem -pubkey -noout | openssl pkey -pubin -outform DER | openssl base64 -A`. Never put a private key in the app.

Under **My Account → Settings → Manual device setup → Open setup**, leave the invitation blank and tap **Enroll this device**. A build without a pin requires a private invitation. A supplied invitation takes precedence. The native client checks the automatic issuer pin before signing and verifies the returned profile. Connecting still requires explicit VPN permission. See the [test policy and server contract](../node-os/docs/fortiswire-mobile-enrollment.md#passwordless-enrollment-for-isolated-tests). Replace invitations issued for the former host before testing.

## Native macOS VPN

### When the lease succeeds but London rejects admission

Check the extension selected by macOS before resetting a device. The Flutter
window and the packet tunnel can come from different copies of Fortis VPN.

```sh
pluginkit -m -v -i io.fortisnet.vpn.PacketTunnel
pluginkit -m -A -D -v -i io.fortisnet.vpn.PacketTunnel
```

The first command shows the selected extension. The second lists registered
copies. Compare their paths and versions with the signed build being tested.
An older extension can obtain a lease yet omit the admission ticket from
encrypted control records. Update the installed app and verify the selected
path again. Hot reload only updates Dart.

For an account-managed profile with no pending certificate change, the Mac
app requests the lease before starting full-tunnel routing. It passes the
ticket once in memory through the tunnel start options. The extension checks
the profile and gateway, discards this ticket on certificate renewal and
fetches fresh tickets for subsequent sessions. The gateway verifies both
signatures and the current certificate. Direct product sessions keep their
own authorization path. Never log start options or save them in VPN preferences.

The Mac dashboard refreshes the public directory every five minutes while disconnected and idle in the foreground. While connected it schedules a separate exit check every 60 seconds. Quick Connect can target a lone eligible node. The list highlights a gateway only after exit verification. Opening the app only reads VPN status and directory data. Connect requires a fresh operator-approved `vpnReady` entry. The Mac creates a Secure Enclave key and verifies the enrollment response against the bundled public pin, device key and selected address. The app and extension share the data protection Keychain. An expired test identity may need operator recovery.

On first Connect, approve the macOS VPN configuration. The embedded packet tunnel uses the shared Apple FortisWire worker, default IPv4 and IPv6 routes and DNS at 1.1.1.1. London provides IPv4 egress and the extension drops IPv6 packets. The dashboard checks the observed IP over a fresh HTTPS connection when the OS reports connected. An unverified exit means the IP was unavailable or different. Disconnect before leaving the test. Closing or quitting the app can leave the system VPN active. Use System Settings → VPN if needed.

### Apple Silicon development build

Use Xcode with team C7Z98WBK8H and development profiles for io.fortisnet.vpn and io.fortisnet.vpn.PacketTunnel. Obtain the Base64 DER P-256 issuer public key through the trusted operator channel. Never put a private key in the app. Restore the public pin and static libraries after cleaning build outputs.

```sh
flutter pub get
sh tool/build-macos-wire.sh arm64
printf %s "${TEST_PUBLIC_PIN:?}" >build/macos-wire/issuer.spki
flutter build macos --release --no-pub
```

Use the approved test network. Verify London at 138.68.172.190, then compare the app and a browser IP check after Connect. Confirm DNS, IPv6 blocking, sleep and wake, network loss and restoration of normal connectivity after Disconnect. The isolated Linux exit check cannot establish device behavior. Keep development builds local. For the simulated dashboard use `flutter run -d macos --dart-define=FORTISWIRE_PREVIEW=true`.

See the [AEGIS evaluation](docs/aead-benchmark.md) for packet-size measurements and transport compatibility.

For an isolated AEGIS-128L Android test, run `sh tool/fortiswire-android.sh --aegis`. This requires an Apple Silicon Mac with the Android ARM64 API 35 Play Store emulator image, NDK 28 and SDK CMake 3.22.1. The emulator-only peer discards traffic. Success verifies one authenticated packet from the Flutter app through the Android TUN. It does not verify internet access or a remote exit.

### London AEGIS transport check

With explicit authorization for the London test droplet, a verified ED25519 pin in `~/.ssh/fortiswire-london.known_hosts` and the operator identity in `~/.ssh/digitalocean_id_ed25519`, run from the VPN checkout on Apple Silicon with Docker available.

```sh
app=$PWD
work=$(mktemp -d)
(cd "$work" && sh "$app/tool/build-aegis-ssh-peer.sh") &&
  FW_AEGIS_LONDON_SINK="$work/sink" sh tool/fortiswire-android.sh --aegis
```

Use only the freshly built test binary. The harness transports encrypted datagrams between two loopback sockets using adb and pinned SSH. The unprivileged remote process authenticates the client, receives an inner packet and discards it. Require the Flutter cipher label, remote packet receipt and confirmed scratch directory cleanup. No public listener, routing or forwarding changes are needed. This test cannot measure direct UDP performance, bidirectional internet traffic or public exit IP.

### Direct London UDP exit test

Use only with authorization for the dedicated London droplet. The test requires its existing NAT and forwarding policy, a verified SSH pin, an idle UDP port 41212 and an unused slot 11. The Android emulator must share the SSH client's public IPv4. Run on Apple Silicon from the VPN checkout with Docker and the matching Node and Node OS checkouts.

```sh
app=$PWD
work=$(mktemp -d)
(cd "$work" && sh "$app/tool/build-aegis-ssh-peer.sh" london) &&
  sh tool/fortiswire-android.sh --london-udp "$work/london"
```

Use the freshly built test binary only. The launcher signs a separate debug APK with an ephemeral key. A second Android package checks the public address over fresh HTTPS connections to Cloudflare before connection, during the session and after disconnect. It checks the active network, default IPv4 route and DNS configuration and rejects an unexpected IPv6 unicast route. The test mode uses SSH only to provision and supervise the temporary gateway. The VPN data uses UDP directly. Do not publish the raw log, which includes the tester's public IP.

#### One-hour Android stability and leak test

For an authorized extended test, build the London binary as above and run the following command from the VPN checkout.

```sh
FW_LONDON_SOAK=yes sh tool/fortiswire-android.sh --london-udp "$work/london"
```

The launcher changes only the disposable emulator’s network settings. It sets a 20 Mbps link each way, confirms Android’s validated default transport changes from Wi-Fi to simulated mobile data and back and tracks the Android VPN network ID. The two emulator transports share one external address. A physical carrier change, NAT roaming to a new public address and OS lockdown across app process death require separate tests.

The second app uses ordinary sockets. It checks a fresh HTTPS exit, sends a DNS query to 1.1.1.1 and attempts IPv6 TCP to Cloudflare. During a 15-second drop restricted to the temporary gateway it requires both DNS and HTTPS timeouts. Afterward it requires recovery to the London address and a working DNS response. During switching and interruption, QEMU's captures of both emulated interfaces must contain tunnel packets and zero direct packets to the probe address on ports 53 or 443 or to global IPv6 destinations in 2000::/3. These checks do not inspect every resolver, protocol or application. The capture is deleted with the disposable AVD.

The following hour uses a fresh HTTPS request after each 20-second wait. Each first-attempt timeout or connection error is recorded as an interruption. An unsuccessful immediate retry, missing default VPN, changed VPN ID, wrong exit or invalid route fails the test. Inspect the interruption count even when the command succeeds. The log counts fresh server admissions. They include reconnects and cannot by themselves distinguish a scheduled rekey from recovery. The fixture uses a one-day certificate.

## Managed kernel gateway verification

The Android and Apple native clients advertise the managed AEGIS-128L profile on eligible hardware. The gateway must have the corresponding driver and worker. DTLS authenticates the peer before the gateway hands off each epoch. The server kernel handles UDP record protection. Client cryptography stays in the native adapter. A failed handoff after negotiation terminates that connection. Older peers can still connect over DTLS.

For an approved London test, stage the [disposable guest](../node-os/tools/fortiswire/kernel-lab/README.md#london-internet-exit) first. Use the dedicated FortisLab emulator. Build the ordinary debug APK and probe, then set FW_LONDON_GUEST_DIR to the exact temporary directory on the host and run the launcher from this checkout.

```sh
flutter build apk --debug
(cd android && ./gradlew :probe:assembleDebug)
FW_LONDON_GUEST_DIR="$remote_guest_dir" sh tool/fortiswire-android.sh --london-udp "$work/london"
```

The executable must match /gateway inside the guest. The launcher checks for the managed exporter and excludes the strict London exporter. It creates a temporary test identity. Require three connected HTTPS checks showing 138.68.172.190, both kernel record directions in the gateway log, restoration of the baseline address after Disconnect and verified endpoint cleanup. The December 2026 run passed these checks on the Android emulator. Physical Apple and Android devices, long-lived sessions and leak testing remain release gates.

### Capture connection diagnostics

Restart the native app after building. Choose **⚙ → Logs** in the top bar. The **Hide public IP** switch is under **My Account → Settings**, even before sign-in. Clear the history before reproducing a problem, return to the dashboard, and press **Connect** once. After the status settles, reopen **Logs**, pause live updates and choose **Save visible logs** with the search empty and **All** selected. The view shows the newest events first. The exported UTF-8 file is chronological with UTC timestamps. Review it before sharing.

The app retains up to 500 events in memory. Request numbers pair starts with results. Account and directory requests include the method, sanitized route, HTTP status when available, and duration. The logger excludes request and response bodies, headers, query strings, IP addresses, credentials and user traffic. A successful directory response only confirms discovery. Check the tunnel state and exit verification separately.

On Apple platforms the packet tunnel runs in a separate process. It buffers up to 32 native request results for delivery on connection. When setup fails before that point, those individual results may be unavailable. On macOS 13 and iOS 16 or newer, the app can also retrieve a startup failure category from the OS. A lease failure occurs before the encrypted handshake. A handshake failure alone does not identify whether a firewall, gateway or client caused it. Clearing the view removes the app history. A new result from an in-flight native operation may still arrive.

### macOS debug reload

Open the VPN repository in VS Code, select **macOS** in the Flutter device picker and press F5, or use **Debug** above `main()` in `lib/main.dart`. The `templateFor` entry makes this the default for editor Run and Debug actions. Use **Save and Hot Reload** in the debug toolbar after editing a Flutter widget. For edits made outside VS Code, use the same button explicitly. A hot reload preserves application state. Changes to startup logic may need a hot restart. Native Swift, entitlements and packet tunnel changes still require a rebuild.

The macOS desktop runner in Flutter 3.50.1 normally copies the incremental Dart file into the app's container. macOS can deny this write even when the debug session is connected. The [project launcher](tool/flutter-macos-debug) selects Flutter's built-in VM service DevFS transport for macOS. The sandboxed process receives the update over the existing debug connection. No additional filesystem permission or change to the SDK installation is required.

The launcher requires Python 3 and an initialized Flutter SDK on PATH or in FLUTTER_ROOT. It compiles an isolated copy of the Flutter tool into the ignored `.dart_tool/fortis-devfs/` directory. The first start takes longer. Changes to the SDK stamp, tool package configuration, desktop writer or launcher invalidate the cache. If the SDK's writer implementation changes, review the compatibility check before updating the launcher. Mobile targets, profile builds and release builds use stock Flutter. Only macOS desktop debug sessions launched with `--machine` receive the direct distribution and payment flags.

When opening the parent FortisNet folder, copy the [VPN launch configuration](.vscode/launch.json) into the parent’s `.vscode/launch.json`. Set `templateFor` to `vpn/lib/main.dart`, `cwd` to `${workspaceFolder}/vpn`, `program` to `${workspaceFolder}/vpn/lib/main.dart` and `osx.customTool` to `${workspaceFolder}/vpn/tool/flutter-macos-debug`. The template path is relative to the workspace root. From the VPN directory the equivalent terminal command is `tool/flutter-macos-debug run -d macos --dart-define=FORTIS_ACCOUNT=true`. Press `r` for a hot reload.

If the debug console reports a write denial for `main.dart.incremental.dill`, confirm the selected configuration uses the project launcher. Stop an older session once with Shift+F5 while disconnected, then press F5. Closing only the window leaves the tray app running.


### Android wake and system traffic

See [the Android continuity report](docs/android-protection-continuity.md) for recovery rules and the [Stage 3.24 lab](docs/android-system-protection-lab.md) for process loss, dual captures, DNS, IPv6 and push receipt testing.

Run `sh tool/lifecycle-android.sh doze doze_lockdown` on the disposable emulator.
Record the positive control, idle states, TUN continuity, TCP checks, measured
recovery, and **both** packet verdicts separately for each mode. A successful
HTTPS request through the gateway proves that request's route only. System traffic
can use a socket that predates Connect or one opened after the first tunnel
packet. Waking can trigger a send on either socket. Count every ACK and payload. Never allowlist a destination or infer
a process from a hostname. Match the full socket tuple against a contemporaneous
UID observation on a disposable device. Shared UIDs cannot identify one process.

The harness waits up to four additional 15-second intervals for a quiet interface
to provide evidence beyond the original end. It never shortens the interval.
Missing coverage stays inconclusive. A failed ordinary run is still a failure
when the lockdown run passes.

Fortis closes its repeatable account and dashboard reads on Android background
and before connecting. It leaves transactions such as purchases alone. A VPN
app cannot close another app's sockets. Android controls device-wide blocking.
The home screen says **VPN connected** after exit verification. The Android
blocking setting cannot certify that every socket follows the new route.
On the API 35 Play Store emulator a shared Google services UID sent 95 bytes
on a direct socket after wake even with blocking enabled. Keep this a failed
strict result and check real phones before claiming full-device coverage. The settings link only navigates. With blocking enabled,
network access can remain blocked after disconnect or free expiry. Never
change the user's Always-on or blocking preference automatically.
