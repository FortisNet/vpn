# Customer journey and local qualification

Use this alongside [the subscription flow](subscription-journey.md). The app still ships with fixed service origins. Never use an ordinary app launch to exercise a local account or a real user's profile. This checkout has no runtime switch to redirect customer credentials.

## Isolated checks

Start in the parent of the account-page, vpn and vpn-page checkouts with dependencies installed. Use a non-root account with PostgreSQL client and server tools, Flutter and Node on PATH. No Docker, store credentials or personal VPN profile is needed for these checks.

```sh
(cd account-page && npm run build && env -i HOME="$HOME" USER="$USER" PATH="$PATH" TMPDIR=/tmp FORTIS_FLUTTER_LOCAL=1 npm test)
(cd vpn && flutter --no-version-check analyze --no-pub && flutter --no-version-check test --no-pub -r expanded)
(cd vpn-page && python3 -B -m unittest discover -s tests)
```

The account runner starts a new PostgreSQL cluster on a private Unix socket, applies the schema and test roles, and removes the cluster on exit. The optional Flutter case uses the sibling vpn checkout. It binds Fastify on an ephemeral loopback port. The HTTP override in test/local_journey_test.dart accepts only the expected requests and routes them to loopback. An unexpected destination must fail. No overrides go into lib/.

| Evidence | Scope |
|---|---|
| account-page/test/flutter-local.test.ts | Real Flutter account reads, API and database. The fixture advances through a seeded 72-hour account trial, expiry, checkout pending, paid, renewed and withdrawn. No external payment is made. |
| account-page/test/trial.test.ts | Separate device setup, receipt handling, limited retry and eligibility checks. |
| test/local_journey_test.dart | Fixture catalogue, expected exit, mismatched exit and denied unexpected destination. No OS tunnel. |
| test/consumer_journey_test.dart | Mocked native state, foreground refresh, selection and approval, cancellation and expiry. |
| account-page/test/api.test.ts and test/mobile_stores.test.ts in that repository | Provider fixtures, duplicate checks and card renewal. A draft invoice cannot grant extra time or cancel already verified time. |

## What a customer should see

1. The customer can browse before signing in. A compatible installation with an eligible offer can start setup from Connect. Platform consent is still necessary. Verify the exit and submit a signed gateway receipt before counting the device trial. Three failed windows leave a single recovery window after a 24-hour wait. A repeat of the accepted confirmation cannot move the deadline.
2. Approval is checked in the foreground while the account drawer is open. A pending response keeps the chosen destination. Closing the drawer pauses polling. Explicit cancellation clears the request. A five-minute sign-in can resume from device-local secure storage. Reopening after process death requires a fresh choice of destination and Connect. Guest account transfers always require review.
3. Read the protection indicator separately from subscription status. An account can be paid while the device is disconnected. A successful browser return is insufficient evidence of payment. The account service checks the provider before updating coverage.
4. Store billing starts at purchase and can overlap the free period. Check the displayed renewal state. Unknown renewal is not evidence of cancellation. Save a guest recovery code and link a passkey before losing the installation. Restore is bound to the original owner. Having a receipt alone cannot transfer someone else's access.
5. On an interrupted payment, check status before starting another checkout. The client rechecks the account and can recover unfinished Play purchases. Preflight reduces duplicate attempts but cannot serialize independent purchases made outside the app.

## Remaining qualification by audit item

| Items | Before release |
|---|---|
| B1–B4, B12, B14, B19, B21 | Time fresh installs to verified exit on real devices. Test denial, offline launch, backgrounding, forced termination, reboot, reconnect and Android lockdown. Check IP and DNS independently. Confirm gateway selection after sign-in. |
| B5–B10, B13, B18 | Exercise each enabled provider in an isolated sandbox through success, failure, refund, delayed callbacks, renewal, cancellation, grace, restore and actual notification delivery. Race two purchases. Prove guest reinstall recovery with a saved recovery method. Store-only reassignment remains gated on independent ownership proof. |
| B11, B15–B17, B20 | Review draft terms and retention statements with the operator. Check each release storefront, deletion, all links, keyboard access, screen readers, large text and translations. English and Polish onboarding strings are a starting set. |

Before planning a FortisLab run, check `docker images` and the matching local ARM64 artifacts required by tool/fortiswire-android.sh. Missing build inputs are a blocked test, never a pass. Use isolated test devices only. No native macOS launch on a workstation with a personal tunnel. No analytics uploader was added.

## Offline qualification on Apple Silicon

Run these commands in the vpn checkout. Start with Docker Desktop, cached dependencies, compiled ARM64 Apple libraries and the sibling checkouts. The normal Android launcher with the `--local` option still includes external internet tests. Do not use that option when external traffic is forbidden.

```sh
export FLUTTER_SUPPRESS_ANALYTICS=true
export PKG_CONFIG_PATH="$(brew --prefix openssl@3)/lib/pkgconfig"
export PATH="$(brew --prefix openssl@3)/bin:$PATH"
unset FW_AEGIS_LONDON_SINK FW_LONDON_GUEST_DIR FORTISWIRE_INTERNET
docker images
sh tool/fortiswire-internet.command --private
sh tool/fortiswire-android.sh --aegis
FW_TEST_AEGIS=yes sh tool/test-ios-wire.sh
sh tool/test-ios-isolated.sh
FW_SANITIZE=yes sh tool/test-native.sh
```

- The private Docker run checks the Flutter control connection, Linux TUN, encrypted DNS, address translation, firewall counters and teardown. Its second run checks the routed IPv6 path, including full-MTU UDP and TCP. The test uses Docker's kernel with Node OS user space. It cannot qualify the Node OS kernel driver.
- The Android run uses port 5584 and creates and removes a disposable FortisLab emulator. The app-only debug variant disables account startup. In local mode the harness checks airplane mode and absence of external default routes before installation. Android retains a discard route on dummy0. The peer must report an authenticated inner packet. The app must show the negotiated cipher. If Flutter's live chart prevents an idle accessibility tree, the harness can recognize the status locally from a temporary screenshot. An external HTTPS failure is expected in this mode. Never distribute this APK. Rebuild the ordinary app after the lab run.
- The Apple signing harness uses local sockets and software keys. The simulator runner copies the native project to a temporary directory, uses a blank Flutter entry point and runs RunnerTests against the bundled StoreKit configuration. It creates a separate iPhone 16 simulator and removes it on exit. Set FORTIS_IOS_RUNTIME to a locally installed simulator runtime identifier if iOS 26.0 is unavailable. The test verifies native packaging and local transactions. It does not run the customer sign-in UI or make App Store purchases.
- Select OpenSSL 3 for the current lab. OpenSSL 4 caused a strict TLS fixture failure and deprecated API compilation errors on this workstation. Repair a missing dependency instead of relaxing TLS checks.

### Local image inventory

| Required Docker name | Local build used in qualification |
|---|---|
| fortis-node-native-build:local-aarch64 | Cached Node OS release toolchain 716998be21ae. Checked aarch64-linux-musl, static linkage and package checksums. |
| fortis-kernel-toolchain-qualification:20261202 | Compatible lab builder 1f153a68fab0 assembled from ARM64 CI image 1a605fe8e72e and iproute2 with its musl libraries from df87fa9f2cc9. Only the gateway lab was qualified. |
| fortis-node-os:fortiswire-exit-aarch64 | 9740175bd10f from the locally signed ARM64 container root using tools/fortiswire/build-test-root.sh. |

The IDs identify local artifacts. No claim of byte identity with historical builders or release qualification is implied. If the test root disappears, verify the compressed container.rootfs.tar.gz against the sibling Node OS image/apk-repository-public.pem and detached signature with OpenSSL before decompressing to aarch64.container-root.tar. Use the Node OS build-test-root.sh helper with that archive. Verify the FortisWire OpenSSL and AEGIS archives remain cached before rebuilding the static package. Keep all release keys and device secrets outside test images.

## Local results on 2026-12-21

These measurements describe a development checkout. No public service, customer's VPN profile, physical phone or paid store account participated.

| Check | Result |
|---|---|
| Flutter analysis and tests | Analysis clean. 184 passed and five conditional cases skipped in the general run. The five conditional cases ran separately with the native libraries and private TUN. |
| Account API, portal and disposable PostgreSQL | 89 passed with the loopback Flutter client and the native trial receipt signer enabled. Guest recovery retained the original owner and paid-through date, rejected a different claimant, retired the old session and consumed the code once. |
| Android | ARM64 debug build and 56 JVM tests passed. FortisLab authenticated AEGIS-128L, delivered an inner packet through the emulator TUN and showed the cipher. With external routes disabled the UI reported HTTPS failure, as expected. |
| Apple | 20 native simulator tests passed with the blank Dart host. StoreKitTest covered monthly and yearly purchase, account token, renewal, expiry and refund. The separate loopback harness passed automatic, AEGIS and ChaCha modes with managed cutover, renewal boundaries and signing. |
| Private Docker gateway | 12 Flutter link tests passed. The IPv4 checks included encrypted DNS, TCP and UDP translation, filtering and teardown. IPv6 passed full-MTU UDP, TCP and both firewall directions. |
| Native libraries | Debug and release codec checks, five Flutter FFI tests and the platform key adapter passed. The key adapter ran with address and undefined behavior sanitizers. Standard and hybrid admission each forwarded encrypted IPv4. |
| Node OS helper tests | 28 isolated enrollment, HTTPS API, policy and health tests passed with OpenSSL 3. The disposable issuer script also passed replay, malformed input, expiry and concurrent claim checks. The separate native mock issuer suite still requires nlohmann/json.hpp. |

The recovery test used a simulated paid contract and a virtual passkey. The StoreKit test used Apple's local transaction fixture independently. A complete storefront-to-reinstalled-device purchase and restore still needs an isolated sandbox. The private gateway and Android loopback are separate tests. Neither demonstrates a changed public IP, physical radio behavior or host kernel forwarding.

## Round three candidate

These are local engineering checks. The independent review and decisions about release are still pending. Do not combine different test fixtures into one end-to-end result.

| Area | Changes and remaining checks |
|---|---|
| Checkout | Review the pending order in the portal, continue it, request a provider check, or cancel an unpaid card session. Test delayed webhooks and a payment racing cancellation. Verify real provider behavior separately. |
| Recovery | Link a passkey first. The fallback uses a full saved-code check and retries the same candidate on an uncertain response. The displaced VPN session can receive an alert on its next API request within seven days. Offline devices cannot receive this alert immediately. |
| Store ownership | A mismatched receipt is skipped for the current profile in memory until manual restore or an account change. Relaunch can recheck it. Existing verified transactions still settle even if an older client missed preflight. Check simultaneous purchases in a real store sandbox. |
| Trial | Updated registration reserves eligibility. The first signed bind opens setup. Only the first issued credential in each window counts. A lost response after issuance or a gateway fault can still count. Confirmation requires the signed exit receipt. Review the later active deadline before linking. |
| Protection | An Android interruption marker follows an authenticated full-device tunnel. Android settings remain in the user's control. Apple automatic restart is disabled and the app attempts to disarm legacy preferences. Test revocation, expired coverage, system reboot, process termination and real lockdown on physical hardware. |
| Compatibility | See account-page/docs/operations.md. Exercise migration before API rollout and verify old and new clients separately. Front-end capabilities do not grant access. |
| Consumer build | Use the tester command below. There is no implicit issuer fallback. Eligibility also needs a compatible offer, valid attestation, available gateways and receipt pins. |
| Renewals | The payment status control asks the provider through a throttled API. Retry periods use the original paid deadline. Deferred first charges remain pending until verified. |
| Accessibility | Check status announcements, larger text, Polish and English, screen reader focus and two nodes with the same city name. Polish coverage is partial. Device IP and node IP are different. The city action omits the address. |
| Release | Verify reviewed terms, retention periods, signed store builds, an isolated review environment, and real time from first tap to verified exit. The offline Android launch time measures none of the network steps. |

### Isolated Android tester

Use a disposable self-signed CA for local validation. A distribution build needs its own independently authenticated public gateway CA and fingerprint. The helper rejects private keys, an unexpected fingerprint, a non-CA and certificates expiring within seven days. It selects direct access, hybrid identity and adaptive sessions. It disables new purchases while retaining restoration. The manual enrollment issuer is a different key. Never distribute a build using a lab CA.

```sh
sh tool/build-consumer.sh check "$FW_TEST_CA_PEM" "$FW_TEST_CA_SHA256"
sh tool/build-consumer.sh appbundle "$FW_TEST_CA_PEM" "$FW_TEST_CA_SHA256"
python3 -B tool/check-android-release.py
```

The release smoke harness needs a network-denied process sandbox, a disposable ARM64 emulator and the two exported variables above. It switches the emulator offline before installing the app. The release still has fixed service origins. Never press Connect or sign in against live services during local qualification. Use the independent loopback API tests and isolated gateway harness for those layers.

### Local evidence for the third audit

Measured against the working trees based on vpn `91a3b673ca8a` and account-page `9c57a13f2862`. No production services were used. The tester used a disposable CA. Do not use it for distribution.

| Check | Result | Boundary |
|---|---|---|
| Account and portal | 92 passed, zero skipped | Disposable PostgreSQL, loopback Flutter client, native receipt signer, simulated provider responses. Includes failed cancellation, deferred invoice, renewal grace, ownership and recovery. |
| Upgrade | Passed | Seeded a prior-schema setup row, applied the new schema twice, checked preservation and exercised the updated API role. A full rollback with queued live provider events remains untested. |
| Flutter | Analyzer clean, 186 passed, five skipped in the ordinary run | Five FFI tests passed separately with native libraries. |
| Android | 56 JVM tests, unsigned ARM64 bundle inspection and offline release smoke passed | On the first run a separate ADB server missed the disposable emulator. The assertions passed manually and the complete smoke script passed on a fresh run. The first bundle included unsupported ABIs. Restricting the tester to ARM64 fixed it. |
| Android local transport | Passed | A separate debug APK authenticated an AEGIS-128L loopback peer and delivered an inner packet through the disposable Android TUN with external routes disabled. |
| Native | Passed | Debug and release codecs, platform-key DTLS, Apple loopback signing, MTU, overlap and cutover. The Apple manager passed syntax parsing. No native macOS application launch or device reboot test. |
| Docker gateway | 12 Flutter link tests passed, isolated IPv4 and routed IPv6 checks passed | Separate Linux lab with internal networks. No live London or public internet verification. |
| Companion services | 11 website and 28 Node OS helper tests passed | Local Python test suites. |

At round three the remaining work included the independent [third review](audits/mythos-5.2-vpn-journey-round-3.md), an isolated hosted store review path, actual provider transactions and notifications, physical device integrity, accessibility, termination and reboot testing, and a timed first connection with the same purchased or trial identity. Do not enable public purchases based on this table.

## Round four local candidate — 21 December 2026

The [third audit](audits/mythos-5.2-vpn-journey-round-3-report.md) assessed an earlier working tree. The local baseline commits are d66db846d26a in vpn and 379d30794b13 in account-page. The candidate also changes fortiswire from b849d0f79797. See the [fourth audit brief](audits/mythos-5.2-vpn-journey-round-4.md) for content identifiers. Keep the three changes together for review. No Node OS image was updated.

| Check | Result | What remains unproven |
|---|---|---|
| Account and portal | TypeScript build and 97 tests passed, none skipped. Includes loopback Flutter, native receipt fixture, trial linking and simulated billing under restricted roles | Live payment, delivery and refund behavior |
| Database | Synthetic prior database dump restored, migration repeated, grants applied. Startup denied with a missing required privilege | Customer backup restore, rollback and production permissions |
| Flutter | Analyzer clean, 189 tests passed and five skipped. Five native cases passed separately | A single device completing all steps against an isolated fleet |
| Android | 56 JVM tests passed. Unsigned ARM64 tester and review bundles passed inspection. Final offline tester launch reached dashboard in a disposable emulator. Android reported 3,327 ms cold activity launch | This is one launch sample. Time to verified protection has no end-to-end sample. Process death, reboot and lockdown need physical devices |
| Tunnel | Separate Android debug lab authenticated AEGIS-128L and delivered an inner packet. Private Docker lab passed 12 link tests and IPv4 and IPv6 routing checks | The Docker run preceded the final UDP length check. No public traffic, production trust or London verification |
| FortisWire | Linux make check, local hybrid and encrypted admission checks, platform-key DTLS sanitizer test passed. Includes restricted admission and authorized forwarding | No integrated release kernel test, dedicated service addresses or independent review of the new policy |
| Apple | Native loopback signing, MTU, renewal, cutover and generated Swift syntax checks passed | Xcode could not resolve a package under the nested sandbox. The simulator run was blocked. No Apple app qualification |
| Companion services | Website 11 and Node OS helper 28 passed locally | No deployment or repinning |

The two Android variants used disposable test trust. Review and tester services have not been provisioned. Keep credentials, gateways, database and devices separate. The account reconciliation unit files were not installed. Simulated callbacks cannot substitute for provider sandbox receipts. Require approved terms, privacy and retention text, device testing and independent review before release. Keep the server purchase switch off for testers.

## Round five local candidate after the fourth audit

No hosted services, real transactions or device journeys. The prior audit and its evidence remain separate. Pass/skip/fail below describes the final run of each suite. Focused runs overlap the full suites.

| Finding | Change and regression evidence |
|---|---|
| N31 | In test/subscription_journey_test.dart the signed-in offline widget previously rejected a verified exit. The gate now allows a missing plan and still withholds approval for a known restriction. |
| N37 | The same widget suite caught a visible voucher action. Payments off hides voucher, web management and checkout status even for an advertised pending order. In account-page/test/mobile_stores.test.ts the tester summary previously advertised purchasing. It now retains only staged recovery and disables subscription starts. |
| N32 | Same-session plan switching previously returned 409. Apple and Play fixtures found a leftover reservation. mobile_stores.test.ts now checks all three, plus another session, another store, web checkout and expiry. A store-sheet cancellation still reserves that store against competing channels for up to five minutes. |
| N33 | vpn/tests/admission.cpp in FortisWire originally rejected the production tier. A reserved probe also failed encrypted routing. The gateway now reads both addresses and the app targets the configured account IP. test/trial_receipt_test.dart catches hardcoded destinations. The address check is source evidence. UDP loopback and encrypted admission are separate tests. No extra resolver or forwarding exception. |
| N39 | test/subscription_journey_test.dart originally found no waiting message. A simulated missing acknowledgement now shows the running clock and Retry activation. A mock recheck retries the activation once without repeating confirmation. Clock policy unchanged. |
| N38 | tool/test_release_guide.py failed on the missing production section. It checks the documented inputs and release gates only. |
| F2 / B12 | test/consumer_journey_test.dart lost Tokyo after drawer close. Both open and closed paths now resume once. Closing during checkout still cancels the request. |
| F1 / B21 | The same suite found the revocation button before expansion. It now checks Advanced before and after expansion. test/ios_vpn_test.dart checks display and background clearing using a mocked channel. |
| N16 | account-page/test/trial.test.ts previously got already_active. A seven-day voucher now allows card checkout with the first charge deferred to its expiry in the Stripe stub. The existing threshold of more than 49 hours still applies. Shorter remaining time can overlap billing. |

| Final local suite | Pass | Skip | Fail |
|---|---:|---:|---:|
| Account and portal, disposable PostgreSQL, Flutter loopback and native receipt fixture | 100 | 0 | 0 |
| Account mobile stores / trial focused reruns | 10 / 17 | 0 / 0 | 0 / 0 |
| Flutter full suite | 195 | 5 | 0 |
| Flutter focused N31 / N37 / N39 / receipt / consumer journey | 2 / 1 / 1 / 4 / 5 | 0 each | 0 each |
| Combined rerun of subscription, consumer, iOS widget and trial receipt files | 28 | 0 | 0 |
| Flutter with native libraries, including three of the five skips | 5 | 0 | 0 |
| Native CTest release / debug | 1 / 1 | 0 / 0 | 0 / 0 |
| Platform-key DTLS / encrypted admission / hybrid admission, one command each | 1 / 1 / 1 | 0 each | 0 each |
| Release guide / consumer helper inputs with disposable CA | 1 / 4 | 0 / 0 | 0 / 0 |

TypeScript build, Flutter analysis and Linux supervisor syntax check passed. The helper accepted tester and review fixtures and refused missing and malformed IPs. No release artifact was built. Native tests did not run the two Linux control and TUN cases. No physical devices, emulator, simulator, native macOS app, release kernel, private Docker routing lab, live billing or hosted tiers were exercised. Private DNS, a different resolver, IPv6-only, captive portals, Android process death and lockdown, setup failover and measured tap-to-protection all require separate runs. No evidence here establishes a complete journey.

### Owner decisions still open

| Decision | Options and costs |
|---|---|
| N36 tester identity | Separate IDs isolate app data but require separate signing, entitlements, links and platform setup. Shared IDs with a warning reduce setup but require dedicated devices and risk replacement and shared trial state. |
| N35 paid recovery | Keep self-service blocked without a passkey or enrolled device and accept lockouts, or fund manual identity review with fraud controls, evidence handling and an appeal process. Separately keep broad purchase history checks, or exclude unpaid open orders and set a post-expiry cutoff. Narrowing needs a cutoff policy and tests for delayed settlement, refunds and restored purchases. |
| N39 trial start | Confirmation provides one durable timestamp but consumes time during delays. First successful forwarding requires authenticated gateway evidence, retries, offline reconciliation and a bounded pre-start policy. |
| Android blocking | Recommend blocking and retain simpler onboarding with possible exposure during interruptions, or gate Protected on verified OS blocking and add settings guidance, compatibility checks and offline recovery. |
| N34 / N12 ownership and timing | Assign internal operations before invitations and payments engineering before review, or contract separate isolated hosting with handover and recurring costs. Deferral keeps both audiences blocked. Name accountable owners and dates for each tier. |
| Terms, privacy and retention | Assign a policy owner and reviewer to approve retention by data class, validate deletion and publish before release, or defer publication and hold release. Review, translation and implementation require time. |
| F3 linking | Keep the disclosed loss of guest time for accounts with trial history, or preserve remaining time with a bounded transfer or delayed link. The alternatives add eligibility, abuse-prevention and ledger work. |

## Owner decisions after the fifth audit candidate was pinned

These changes are subsequent to the candidate identified in the fifth brief. Review the follow-up commits separately.

- N36 retains the shared application ID. Include the preinstallation warning from RELEASE.md in invitations. Tester builds add a nonblocking banner.
- N35 keeps the broad payment history rule, including unpaid open checkouts and expired coverage. A customer without a working passkey or registered device can request human review in the recovery panel. Two independent reviewers can replace device approval with a short-lived approval. The saved recovery code remains mandatory. No reviewer access was provisioned.
- N39 keeps the 72-hour clock anchored to confirmation. The existing activation notice and retry remain. No new first-run steps were added.

Account tests passed 102/102 with synthetic accounts, including both historical classifications, reviewer separation, expiry, wrong owner and one-time recovery. Synthetic restore and repeated migration passed. Flutter passed 196 with five skipped and zero failures. The explicit tester banner widget case also passed with FORTIS_TESTER enabled. No live support request, real approval delivery or installed device was tested.

## Automatic access and renewal — local qualification

These results cover separate layers. The tests ran with outbound traffic blocked on the host and disposable Linux peers on an internal Docker network. No production account, provider or Mac VPN configuration was used.

| Scope | Passed | Skipped | Failed | Evidence |
|---|---:|---:|---:|---|
| Flutter suite with local preview, release and codec libraries | 216 | 2 | 0 | Dashboard, guest checkout, trial setup, vouchers, device recovery, cancellation, ranking and FFI. The two control-socket tests ran separately below. |
| Direct-profile credential suite with a fixture CA | 9 | 0 | 0 | Fake native storage and account responses. Covers idle refresh, live ownership, lost key, unreadable credential, capped expiry, replacement race, expired token, revocation and retry after failure. |
| Account service with PostgreSQL and Flutter loopback | 108 | 0 | 0 | Isolated provider fixtures. Flutter read account responses for a seeded trial, expiry, pending checkout, payment, renewal and refund. |
| Private Linux link suite | 12 | 0 | 0 | Includes the two control-socket tests skipped above. Native encrypted DNS, private TCP, disconnect, route checks, mismatched pin and peer loss cleanup. Most tests overlap the Flutter suite. |

Flutter analysis reported no issues. The separate FortisWire admission check passed encrypted IPv4 with disposable credentials. The default Linux builder lacked OpenSSL headers, so the current workers were built offline with the local `fw-lab-cross:local` image and passed to `vpn/point/linux-test.sh` with `FW_FLUTTER_TEST=1`. The temporary network was removed.

[Dashboard scenarios](../test/automatic_access_test.dart) simulate a guest choosing a store plan, receiving a pending event, verification, repair and the requested gateway connection. Closing the drawer or cancelling at the store prevented a late purchase event from starting a tunnel. These scenarios use a fake store, account and tunnel. [Direct renewal](../test/idle_renewal_test.dart) uses the separate test command in the [navigation guide](app-navigation.md#device-profile-and-renewal-shortcuts).

Still unproven together on physical devices: platform identity and consent, actual store checkout and provider reconciliation, native credential installation, a verified public internet exit, real elapsed trial and subscription deadlines, and recovery after app suspension or device loss. The local results are not release authorization.

## Device-owned purchase and optional linking

These checks used a disposable PostgreSQL cluster, generated keys, mock providers, a host network block allowing loopback and Unix sockets, and an internal Docker network. No installed VPN app ran. Each suite has a separate scope and counts overlap.

| Local check | Passed | Skipped | Failed | What it covers |
|---|---:|---:|---:|---|
| Account service with FORTIS_FLUTTER_LOCAL=1 | 113 | 0 | 0 | Provider fixtures, trial-disabled guest registration, signed checkout and replay rejection, prepaid settlement, ownership aliases, recovery, sharing and removal. The Flutter loopback case reads seeded account states. |
| Flutter default | 229 | 5 | 0 | Includes [guest actions](../test/guest_direct_test.dart), payment buttons, external URL rejection, local approval, recovery and restricted shared views. Native libraries and the TUN control socket were supplied separately below. |
| Flutter direct renewal | 9 | 0 | 0 | Fixture CA and fake device storage. |
| Native library Flutter tests | 5 | 0 | 0 | Debug and release exports plus codec round trip. Both CTest variants and the platform-key adapter also passed with OpenSSL 3.6.2. The host OpenSSL 4 headers triggered deprecation errors under the adapter's warnings-as-errors build. |
| Private Linux link | 12 | 0 | 0 | Private peer verification, DNS, TCP, routing and cleanup after peer loss. Used the cached fw-adaptive-builder image because the default builder lacked OpenSSL headers. |

Flutter analysis, TypeScript checks and the release guide test passed. The local runs do not demonstrate an uninterrupted purchase-to-tunnel journey. Outstanding work includes real platform attestation, provider sandbox purchases, refund delivery, QR capture on hardware, replacement between phones, approval by support staff and a public exit check. The test payment fixtures provide no evidence that hosted payment routes or provider credentials are configured.
