# Fortis VPN app navigation and debugging

## Mobile home and settings

The consumer iOS and Android home screen keeps the connection controls,
server search and list together. Tap the footer beside CPU and memory to
check the account. A device-only profile shows **Not signed in**, even if
the device has VPN access. **Not now** dismisses the sign-in question.
**Sign in** starts pairing or resumes a pending approval. Guests review the
link before it is applied. **Signed in** opens the account drawer directly.
While a saved session is being checked, **Account** opens its current status.

### Starting a free window

Quick Connect, a country and an individual gateway use the same confirmation.
The public offer supplies the introductory minutes, recurring minutes and interval.
Registration verifies the actual allowance. If it differs from the preview, ask
again before requesting any time. Cancel leaves the window unstarted. Existing
paid access and reconnects within an active window skip this step.

For example, an eligible device starting at 10:00 with a 60-minute introduction,
15 recurring minutes and a 180-minute interval sees 30:00 and 50% left at 10:30.
Protection ends at 11:00. The next period is available at 13:00, three hours
after the start. With a different policy the app displays the returned amounts.
The countdown uses the account clock. Local time and date labels are for display.
A disconnect does not pause the timer. At zero the app requests fresh account
state. The countdown itself never grants access.

### Navigation

- **Cog → Statistics** pushes a page with **The Globe**, **The network**
  and **My Client**. Selecting a marker returns to the servers. A selection
  is a preference and never authorizes a connection.
- **Cog → Device enrollment** opens manual invitation and credential
  controls. Free users do not need an invitation. Disconnect before changing
  enrollment. Back returns to the same running dashboard.
- The production build uses `FORTIS_ENV=production` with
  `tool/build-consumer.sh`. The tester warning appears only in the cog
  menu of explicitly marked tester builds. Changing the banner alone does
  not select production hosts. Verify the release endpoints, CA and
  [iOS registration export](../ios/README.md#guest-registration-in-a-testflight-build)
  before distributing a build.

## Stage 3.16 guest and device safety

The account gate owns one [connection intent](../lib/connection_intent.dart) per explicit tap. The directory supplies a location
preference. Only the native VPN client can confirm the tunnel.

1. Open Home. The app checks the public offer. An early Connect tap shares
   the pending lookup. Looking at the offer or selecting a city spends no time.
2. Tap Quick Connect or a server. Confirm the offer to start setup
   on Home. A failed lookup shows **Retry connection**. For example,
   if the server returns 503, retry checks the offer again. A server that
   explicitly requires an account follows the account flow.
3. Open Statistics while a lookup is slow. The pending tap is cancelled.
   A late response cannot connect from the Statistics screen. If an account
   action opens the drawer, the dashboard closes its own pushed page first.
4. Select London on the globe to return to Home. The free action now names
   London. Tap it separately to connect. A free period requires VPN permission
   and server acceptance. Disconnecting does not pause the period.

The Statistics header follows the dashboard's verification state. Hide public
IP also hides the gateway in My Client. Tablets with at least 720 logical
pixels of width and a shortest side above 600 keep the country and device
sidebar at normal text sizes. Above 1.4× text at 14 points, tablets use the scrollable phone layout. Phone layouts use the cog menu. The globe markers and period choices
have at least 48 logical pixels of touch area in each direction.

Manual enrollment and consumer access share a signing key. Removing it while
a guest binding or account session survives would strand that identity.
The app hides removal for active profiles and rechecks secure storage before
deleting a manual key. A failed check leaves the key intact. Leaving the
enrollment page clears invitations, proofs and displayed IDs. A reply from
the old page cannot repopulate a new page.

### Where an explicit tap becomes a connection

The boundary is the call to `vpn/bind`. A server can start the clock before
the phone receives its response. The account gate records the session and
owner immediately before sending. The coordinator keeps the selected action
in memory. It does not save a second credential or retry a bind on resume.

| Example | Expected result |
|---|---|
| The user opens Statistics while the offer is loading | Cancel the lookup's pending action. No bind or free window. |
| The user opens enrollment after bind is sent | Install the response. Continue the original Connect without changing the page. |
| The phone leaves the foreground before the response | Keep the installation. Wait for the foreground and recheck session, account, valid access and time remaining. |
| Two resume events arrive in one frame | The first schedules dispatch. A second event cannot invoke the same callback twice. |
| The user changes accounts or the credential expires | Do not start the tunnel with that response. |
| The operating system kills the process | The in-memory tap is gone. A fresh tap must check existing access. The free timer on the server continues. |

The ten-minute intent lifetime is a cap, never an entitlement. Permission is
still required before the first free bind. Native installation, a native
Connect call, and verified protection are three separate outcomes.

During a cooldown the server's next-window timer remains visible and the
Connect action is disabled. An existing linked key cannot create a second
guest account. A server response of `already_linked` presents Sign in.
A transient device verification failure offers retry. The account service's
ownership, payment and free-time rules are unchanged.

After a failed empty directory read, Home retries after 3, 6, 12, 24, 48 and
then 60 seconds, subject to foreground and tunnel policy. A retry reads
availability only. It cannot register a device or spend a free window.

### Developer and release trust

VS Code uses `tool/debug-gateway.json`, which contains only the previously
verified public CA. Update it from an independently approved public certificate
when trust changes. Never copy a CA from an untrusted server response.
The development setting does not change the production release configuration.

Production and review builds require 180 days of remaining CA validity and
30 days on each leaf in the public default group. The public IP-specific
records must match that group. The offline tester fixture retains a seven-day
CA minimum. A failure means the affected issuer or gateway must be investigated.
A test fixture must never be substituted in a distribution build.

Run the preflight before building. Repeat it on the actual exported IPA,
including archives made directly with Flutter or Xcode. Those commands can
bypass the consumer build wrapper.

```sh
FORTIS_ENV=production sh tool/build-consumer.sh check "$CA_PEM" "$CA_SHA256"
python3 -B tool/check-gateway-trust.py "$CA_PEM" "$CA_SHA256" --ipa "$IPA"
sh tool/check-ios-binding.sh "$IPA"
```

The guard checks the published catalogue and presence of the approved CA
inside the Flutter payload. Verify the certificate each gateway serves
separately with a real DTLS connection. Existing apps pin an exact leaf
and a built-in CA. Reissuing certificates without coordinating cached clients
can break reconnect. A new root requires app distribution and a staged
gateway transition. This check performs no key generation or rotation.

### How to check a release

Run `flutter test --no-pub test/consumer_hardening_test.dart` and
`sh tool/test-direct-windows.sh`. The second command includes the guest
registration and delayed-offer cases in direct mode. Also run the native
Android unit tests and `sh tool/test-ios-isolated.sh`. Check the exported
IPA with `sh tool/check-ios-binding.sh path/to/app.ipa` after signing.

Use a real iPhone for the system permission sheet and verified exit. A
simulator can fail to read Network Extension preferences even when account
and directory requests succeed. It should say that VPN status is unavailable
in the simulator. Verify a clean install and an upgrade separately. On each,
check the guest retry, a real connection, reconnect within the same window,
expiry, optional account linking, large text, Polish navigation and screen
reader announcements. Keep account and gateway credentials out of reports.

## Support and diagnostics

Choose **Help Desk** below **Logs** in the cog menu. **Visit website**
opens [vpn.fortisnet.io](https://vpn.fortisnet.io/). **Send email** opens
a draft to `support@fortisnet.io` without attaching account details or logs.
If the browser or email app cannot open, copy the link or address from the
dialog. The caption at the bottom of the menu shows the app version and
build number supplied by Flutter at build time.

Open the cog, select **Logs**, then click any row. A request that is still
running updates in place when the matching request ID completes. The detail
window shows UTC times, the route template, method, HTTP status, duration and
available payload sizes. Native events may supply only a result and duration.
Use the copy icon for a single entry or **Save logs** for the session summary.
Headers, request and response contents, query parameters, device identifiers,
addresses and tokens are intentionally excluded. The app keeps 500 events in
memory. A successful lease alone does not prove that a node accepted a tunnel.
For that failure see [Mac extension selection](../DEVELOPMENT.md#when-the-lease-succeeds-but-london-rejects-admission).

Use this map to find the code behind a user action. Paths are relative to the VPN
repository. Follow the linked symbols in the current branch when behavior differs
from a screenshot or an older benchmark.

## Find the running screen

[main.dart](../lib/main.dart) chooses the platform and wraps supported builds
with [AccountGate](../lib/account.dart) when `FORTIS_ACCOUNT` is enabled.
The account shell and platform dashboards have separate widget trees.

| What you see | Start here | What to check |
| --- | --- | --- |
| Mac dashboard with Quick Connect | [DiscoveryDashboard](../lib/discovery_dashboard.dart), [ConnectionHeader](../lib/connection_header.dart) | Check the `discovery` flag and debug control path. A preview or link harness can bypass this dashboard. |
| Android or iPhone | [AndroidLab](../lib/android_lab.dart), [IosVpnApp](../lib/ios_vpn.dart), [ServerAtlas](../lib/mobile_dashboard.dart) | Trace the platform callbacks supplied to the shared directory. A directory-only view can browse without a VPN controller. |
| Tablet sidebar | [Tablet layout](../lib/tablet_dashboard.dart) | This file is part of the mobile dashboard library. Check both the available width and shortest side. |
| Cog, login, device details, privacy or logs | [Account view](../lib/account_view.dart), [account state](../lib/account.dart), [log drawer](../lib/log_drawer.dart) | The cog opens My Account and Logs. The Mac dashboard registers Refresh with `bindDirectory`. Hide public IP is available under My Account before login. |
| Sample nodes or simulated connections | [Preview service](../lib/Service/preview_vpn_service.dart) | The preview also supplies local map coordinates. Its connection result cannot establish that internet traffic used a gateway. |

## My Account tabs

[Customer journey diagrams](subscription-journey.md#choose-your-next-step) cover checkout, sharing, linking and replacement.

The same drawer is titled **My VPN** for a device owner. [Guest actions](../lib/guest_access.dart) sign short-lived checkout and recovery challenges using the native device channel. Sharing presents a separate review and signs a registry revision. A shared installation only receives a limited access summary. Its session must never fetch payments or initiate store restoration. See [guest widget tests](../test/guest_direct_test.dart).

The cog opens a drawer over the running dashboard. Each opening starts on
**Subscriptions**. Opening My Account with a session fetches current account data.
Pull down from the top of any tab to refresh, including by mouse drag on desktop.
Opening Payments loads the newest receipts automatically. Switching tabs keeps
the loaded pages. Pull down or reopen the drawer and select Payments to fetch fresh data.
The Subscriptions action bar stays outside the scrolling content. It shows only eligible server terms or products returned by the platform store.
The tab selector stays above the scrolling content and
wraps to two rows in narrow drawers. See `accountTabs` and `accountDrawer` in
[account_view.dart](../lib/account_view.dart).

| Tab | Controls |
| --- | --- |
| Subscriptions | Sign in, check coverage, activate, renew, redeem a voucher, manage store subscriptions and link a guest profile. |
| Payments | Receipts appear automatically. Recent store updates also appear here. |
| Devices | Check reservations, manage registered devices, approve another device and inspect guest registration details. |
| Settings | Hide public IP and control local history even before sign-in. Signed-in users can manage alerts, recovery and sign-out. |

## Follow a click

```mermaid
flowchart TD
    A[Directory and saved locations] --> B[Country list and globe]
    B --> C[Country arrow]
    C --> D[Expand or collapse]
    B --> E[City marker]
    E --> F[Clear filter, expand country and reveal city]
    B --> G[Quick Connect or country body]
    G --> H[Check access, refresh and rank candidates]
    B --> I[City card]
    I --> J[Keep the exact selected IP]
    H --> K[Check selected gateway and device access]
    J --> K
    K --> L[Native connection or eligible switch]
    L --> M{Verified exit matches the tunnel?}
    M -->|Yes| N[Highlight the matching gateway and country]
    M -->|No| O[Clear the connection highlight]
    N -->|Disconnect| O
```

**Example with two London nodes.** The globe shows one marker labelled 2.
Click it to see both IP cards. Browsing keeps the current connection highlight
unchanged. Clicking the UK country body asks for the best eligible
gateway in that country. Clicking a London IP requests that specific gateway.
If it becomes ineligible, surface the failure instead of silently choosing a
different IP for that click. Automatic recovery has separate rules.

### Where selection happens

[Gateway selection](../lib/Service/gateway_selection.dart) separates three
questions that used to share one mutable value.

| Question | Source | Effect |
| --- | --- | --- |
| What is the user looking at? | Search, expanded groups and globe navigation | Reveal rows. A phone can offer a specific city on its next Connect button. |
| What should Connect request? | One exact target or the current eligible ranking | Carry the request through authorization. Compare ID, IP and location after refresh. |
| Which gateway is connected? | Verified exit and the current tunnel peer matched to the directory | Highlight one row, its country and the matching globe marker when mapped. |

The third answer is empty at startup, during initial setup, on a failed
exit check, when the peer is missing and after disconnect. A saved address
alone cannot select a gateway. A switch candidate cannot replace the
verified incumbent by being tapped. Once the association changes, verify
the new exit. Hover, keyboard focus and expanded-group shading remain
independent of connection state. Keep Disconnect available whenever an
OS tunnel can be stopped, including during verification.

Run `flutter test --no-pub test/gateway_selection_test.dart test/mac_session_test.dart test/rapid_switch_test.dart`
to exercise these transitions with controlled directory and tunnel responses.


- [CountryHeader and CountryNodeRow](../lib/country_header.dart) separate the
  country action from the disclosure arrow. A continuous background spans the
  header and lazily built rows. Only the last row rounds the lower corners.
- [NodeLoad, byCountry, leastBusy and directoryView](../lib/Service/node_load.dart)
  handle city parsing, alphabetical display order, ranking and scoped refresh.
  Sorting the display must leave the original directory order untouched.
  A sole eligible node needs no CPU comparison. With several candidates,
  missing measurements must never count as zero load. Follow `selectionCost`
  in [RegisteredNode](../lib/Service/directory.dart) for current scoring.
- On Mac, the header and tray share `quickConnect`. One candidate can be
  checked directly. Otherwise `connectCountry(null)` ranks across countries.
  [CityCard](../lib/city_card.dart) calls `connectNode` or an eligible `switchTo`.
  The hover label is part of the same tap target. Keep the gateway IP through
  `AccountGate.allowConnection` and check the selection again after async work.
- On phones, `nodeAction` passes an exact node to `connectCountry`. On tablets,
  `serverRow` calls `connectNode`. Check stale data, busy state and switch
  eligibility on both paths. A signed-in account can still need activation.

### SOLID review of the connection screens

| Principle | Finding and next improvement |
| --- | --- |
| Single responsibility | The tablet no longer maintains a second selected ID. [DiscoveryDashboard](../lib/discovery_dashboard.dart) and [ServerAtlas](../lib/mobile_dashboard.dart) still coordinate refresh, timers and rendering. Extract a directory controller first, with explicit cancellation for stale replies. |
| Open/closed | Ranking and verified selection are independent functions. Keep new ranking rules in [node_load.dart](../lib/Service/node_load.dart) and test them without changing the views. |
| Liskov substitution | The fake Mac worker tests delayed and failed transitions. Add shared contract tests for the native status adapters, including unknown replies, before treating them as interchangeable. |
| Interface segregation | [TabletVpn](../lib/tablet_dashboard.dart) passes status and commands to both mobile layouts. Read-only widgets only need a verified peer. Keep permission, switch and disconnect actions in controls that use them. |
| Dependency inversion | Mac accepts injected directory, tunnel, tray and exit checks. The platform screens still call native channels directly. Move those calls behind typed adapters. [AccountGate](../lib/account.dart) also owns billing, identity and access decisions. Separate entitlement checks from account presentation before adding more purchase paths. |

These observations cover the Flutter connection flow. Widget tests do not
establish the behavior of native routing, device permissions or live services.

### What updates on screen

[NetworkGlobe](../lib/network_globe.dart) groups markers by country code and
normalized city name. `directoryMarker` requires a known city and country.
A missing coordinate can leave a valid list entry without a pin. Check
[the coordinate list](../lib/Service/preview_vpn_service.dart) before debugging
the API. The land dots come from [land_points.csv](../assets/land_points.csv).

The globe painter and interactive markers use the same projection. Zoom changes
the radius and keeps the hit targets readable. The reset control restores scale
and orientation. [StatisticsPanel](../lib/statistics_panel.dart) keeps the globe mounted while switching tabs.
[CityScroll](../lib/city_scroll.dart) waits for the expanded list to lay out.
A distant row can be unmounted until the list reaches it. Keep the target key
on only one row, even when several servers share a city.

On Mac, inspect `fetchListing` for a loading issue. The fixed strip below search
shows progress for a full refresh. A country lookup still sets `busy` but runs
silently. Check the request generation before applying a delayed result.
[Cached nodes](../lib/Service/directory_cache.dart) restore browsing while the
network catches up. Saved status alone grants no access.

The Mac sidebar pins warnings in `_SidebarNotice`. Account reminders remain
clickable. If the IP is masked, check My Account settings first. For an
unavailable profile, inspect activation and account state before blaming the
directory. For stale charts compare [TrafficChart](../lib/traffic_chart.dart)
and [DesktopTray](../lib/desktop_tray.dart). The Mac dashboard publishes tray
updates from `_update` because a hidden window can stop rendering frames.

## Trace a real connection

Start with [account setup](account.md) and [subscription states](subscription-journey.md).
Follow [product directory lookup](../lib/product_directory.dart) and the
[managed and direct connection paths](connection-flow.md) for the active build.
Trace each platform from the Flutter call to the code that owns packets.

- **Apple.** [MacTunnel](../lib/Service/mac_tunnel.dart) sends calls over
  `fortiswire/macos`. Both Apple targets use [TunnelManager.swift](../ios/Runner/TunnelManager.swift)
  and [PacketTunnelProvider.swift](../ios/PacketTunnel/PacketTunnelProvider.swift).
  The [Mac Xcode project](../macos/Runner.xcodeproj/project.pbxproj) includes
  these files from the iOS tree. Check platform conditionals and both builds
  when changing shared code.
- **Android.** Start at [MainActivity](../android/app/src/main/kotlin/io/fortisnet/vpn/MainActivity.kt)
  and follow [FortisService](../android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt)
  into [GatewaySession](../android/app/src/main/kotlin/io/fortisnet/vpn/GatewaySession.kt).
  For standby issues inspect [StandbyAdmission](../android/app/src/main/kotlin/io/fortisnet/vpn/StandbyAdmission.kt)
  and [StandbyPolicy](../android/app/src/main/kotlin/io/fortisnet/vpn/StandbyPolicy.kt).
  Check [ExitProbe](../android/app/src/main/kotlin/io/fortisnet/vpn/ExitProbe.kt)
  before interpreting recovery times.

Separate the user's request, native tunnel status, observed exit IP and
successful HTTPS traffic in a report. Check `verifyExit` in
[directory.dart](../lib/Service/directory.dart). An unavailable IP check is
inconclusive. Recovery must preserve one reader of OS packets. Use the
[change-to-test map](connection-flow.md#how-to-verify-a-change) for standby,
renewal and failure tests. Live route changes require separate coordination.

## Verify an edit

Run these commands from the VPN checkout after resolving dependencies with
`flutter pub get` if needed.

```sh
flutter test --no-pub test/mac_session_test.dart test/dashboard_paint_test.dart
flutter test --no-pub test/mobile_dashboard_test.dart test/tablet_dashboard_test.dart
flutter test --no-pub test/node_load_test.dart test/directory_cache_test.dart
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
git diff --check
```

| Regression | Test and observable result |
| --- | --- |
| Wrong server or double connect | [Mac session tests](../test/mac_session_test.dart) check the requested IP using a fake tunnel. Test the row body, hover label and switch separately. |
| Moving list or lost search result | In the same suite, hold a refresh pending and compare row coordinates. Collapse a country, filter another city and tap the original marker. |
| Zoom, clipping or repeated painting | [Globe tests](../test/dashboard_paint_test.dart) check pin selection, reset, repainting and the vertical zoom controls above Rotate east. |
| Narrow or tablet layout | [Phone tests](../test/mobile_dashboard_test.dart) and [tablet tests](../test/tablet_dashboard_test.dart) cover browsing, expiry and choosing an IP. |
| Drawer or login regression | [Device and drawer tests](../test/account_devices_test.dart) and [subscription tests](../test/subscription_journey_test.dart) exercise account state and resuming setup. |

For Mac UI verification see [macOS debug reload](../DEVELOPMENT.md#macos-debug-reload).
Use **Save and Hot Reload** after external Dart edits. The
[debug launcher](../tool/flutter-macos-debug) keeps sandbox protections intact.
A startup change can require hot restart. Rebuild after Swift, entitlement or
extension edits. A screenshot verifies layout only. Use an isolated device
for routing tests and report skipped cases explicitly.

## Statistics and privacy

**The Globe** is the default. Switching views preserves the globe position and
does not select a gateway. **The network** fetches the public
[country report](https://vpn.fortisnet.io/api/statistics/countries/1d) for the
selected period when opened, when changing to an uncached period, on manual
refresh and every 15 minutes while selected. The tab caches up to eight periods
in memory. Switching countries or switching between CPU, availability and slot
use redraws the chart locally. No country choice is sent to the server.
The world group weights checks across gateways. Sparse chart columns represent
up to 24 intervals, with missing data left blank and measured zeros drawn at the
baseline. Changing the chart never changes the selected VPN gateway. The
[reader](../lib/Service/network_statistics.dart) checks the schema, size and
periods. A failed refresh keeps the current view visible. Data over 30 minutes
old carries a warning. Availability is the fraction of valid directory samples
that reported ready. CPU is weighted by CPU sample count. A missing observation
cannot establish uptime. The portal's probe times may differ from your own.

**My Client** starts with a [device card](../lib/client_identity.dart). The account shell projects only the current session’s `thisDevice` record, account type, last known deadlines and refresh status. The dashboard supplies the gateway when verified and listed. The row can show the registered ID even when the key store is unavailable. Expanding the row reads only the existing public key via `devicePublicKey`. Apple uses the shared TunnelManager and Identity code. Android reads the public certificate from ManagedDevice. Do not substitute `accountProof`, which signs a challenge and may create a new key.

The local SHA-256 digest covers the DER-encoded P-256 SubjectPublicKeyInfo. The comparison checks the account binding. It cannot attest that a gateway accepted this particular key in a handshake. A reservation deadline is independent of tunnel status. No identity data enters ClientHistory. The card remains available when history is off. Rebuild native targets after changing the method channel. Use `test/statistics_test.dart` for account refresh, mismatches, unavailable keys and copy actions.

If Connect arrives during startup or a foreground account read, the account
gate holds one explicit request and checks authorization again when the read
finishes. Leaving the foreground or opening My Account cancels the wait.
A server refresh already in progress can supply the list for that tap.
Country selection ranks the refreshed eligible nodes. A city tap must still
match the requested identity and address. The selected country's background
stays highlighted when collapsed and follows the active gateway.

The [connection progress card](../lib/connection_progress.dart) appears above
the footer during a connection attempt. It shows the requested address as
soon as a target is known. Hide IP applies to the current and proposed exits.
Account preparation, directory checks, Android permission, tunnel startup
and exit verification follow actual app or platform events. Authentication
and key exchange share one handshake label because the native status API
does not report these steps separately. No timer advances the card.

During a manual switch the original traffic panel stays in place until the
native client reports a new gateway. An authenticated standby may already
have keys. A failed switch leaves the original panel if that path is still
active. A successful handoff still needs a separate exit check before the
app reports protection. Automatic failover may report only the new gateway,
without advance notice of the candidate.

While connected, the [traffic panel](../lib/traffic_chart.dart) sits above the
app counters. It matches the native gateway IP to a directory entry for the
city, country and node CPU, independently of the highlighted search result.
Hide IP also hides the gateway address. The visible panel refreshes just
the active node using `GET /api/nodes/{id}/health` approximately every 15
seconds. It checks the node ID and IP, expires readings at 30 seconds and
stops polling when hidden or disconnected. A missing reading stays blank
with a dash. The address icon opens HTTPS directly
on the gateway in the browser. A gateway may have no web interface.
The CPU icon explains the latest reading. Connection time uses the Apple
VPN session start or the Android elapsed counter, displayed in local time.
With older Apple runners, the client uses the observed transition to connected.
If the app first sees an already running tunnel without a native time, it
labels that first observation “Observed at”.
Downloaded and uploaded show the native tunnel byte counters. On Apple,
they span gateway changes during the same VPN session. Peak rates are
the highest sampled rates in the chart's last 60 seconds. Packet loss and
jitter are estimated from gateway heartbeats.

The [interactive chart](../lib/traffic_trend.dart) keeps up to an hour of
samples in memory for the current gateway. It clears on disconnect, gateway
change or counter reset. Missing readings and long pauses break the line.
Hover, press or drag on the chart to inspect a sample's local time, rates
and cumulative bytes. Hover over a metric for its definition. Select a metric
to see its own history and select it again to restore both transfer rates.
The tray still uses one minute of samples. The live panel does not write its
samples to disk or read back the separate seven-day usage summaries.

The [dashboard footer](../lib/app_stats_footer.dart) shows CPU and Memory
on one line. Connected sessions reuse tunnel updates, including the packet
provider on Apple devices. While disconnected, the foreground app samples its
own process every five seconds. These idle samples stay out of usage history.
CPU needs two readings. A dash means a reading is unavailable.

**Usage history** shows traffic, observed time, app resource use,
loss and jitter from [existing native counter updates](../lib/traffic_chart.dart).
No additional gateway probes run. Only successive observations 0.5–15 seconds
apart with nondecreasing counters contribute. Time without updates, including
when the app is suspended, can be missing. These figures are unsuitable for billing.

[ClientHistory](../lib/Service/client_history.dart) uses 672 quarter-hour slots
in the local app cache. The OS can evict it. Writes are batched for up to a
minute and requested when leaving the foreground. Expired entries are discarded
while running and at next launch. No node IDs, addresses, destinations or
account data are saved in this cache. Usage belongs to this installation across
sign-ins. Nothing from it is sent to the server.

**My Account → Settings → Save client statistics** defaults to on. Disabling
clears memory and the cache, and persists the choice in secure storage.
Re-enabling starts fresh. Run `flutter test test/statistics_test.dart` for the
ring, recovery, opt-out and tab refresh tests.

## Device profile and renewal shortcuts

The sidebar, phone and tablet use `AccountGate.primaryAction`. Disconnect takes priority for an active tunnel. The device trial still requires a verified offer, a compatible build and platform consent. The welcome link helps returning customers recover an existing account.

- [Automatic access](../lib/automatic_access.dart) checks current coverage, the session and the registered device. [AccountGate](../lib/account.dart) compares the SHA-256 digest of the public key with the existing device ID before automatic repair. The service verifies the signed challenge and enforces revocation, account ownership and limits. New enrollments remain subject to server approval. The app never substitutes a store receipt for identity proof.
- [Server selection](../lib/Service/node_load.dart) prefers current measurements. When none exist, only live eligible entries compete using sustained load, gateway cost or available slots, age and stable address order. A saved entry can trigger a recheck. It cannot grant a route.
- [Renewal dialog](../lib/renewal_dialog.dart) uses the account plan, independent of gateway availability. Eligible customers can see renewal options during the last seven days of trial or prepaid access. The app checks current eligibility again when the dialog closes. Store approval alone does not establish coverage.
- An explicit connection request lasts at most ten minutes. Closing the drawer during checkout or cancelling a store purchase clears it. Verification and receipt processing can still complete. `continueRequest` consumes the callback once and waits for profile-change listeners before retrying the selected destination. The dashboard still requires an exit check to display protection.
- Active tunnels keep the native renewal path. The foreground app checks on resume and every two minutes. For a disconnected direct profile with at most 285 seconds left and more than 30 seconds of additional coverage, it can request a replacement. It rechecks native status and expiry before installing a longer-lived credential. A transient refresh failure leaves the valid one in place. This is not a guarantee that a suspended app will wake up.
- My Account → Devices → Advanced · Registration details holds guest identifiers. Keep recovery codes, payment tokens and device identifiers out of logs.

Use `flutter test --no-pub test/automatic_access_test.dart test/node_load_test.dart` on a Mac with the Flutter test runner. The macOS widget cases use a fake tunnel and method channel. Separately run `flutter test --no-pub --dart-define=FORTIS_GATEWAY_CA=fixture`. The fixture flag repeats the suite in direct product mode, adds the renewal cases and must never be used in a distributed build.

## After device registration

The dashboard may show one optional FortisNet card after successful registration. Tap **×** to dismiss it. A card with an arrow opens **My VPN**. On screens shorter than 680 logical pixels, look in the scrollable account drawer instead. This keeps the dashboard controls available in landscape. The card expires automatically within ten minutes. Reopening the app or pressing Connect does not request another card.

For example, a new iOS installation may receive a welcome message. If the app restores the same key later, it can receive only campaigns that include restores. The server chooses the audience. The app sends its locale language, region and numeric Flutter build only when invited. A missing build excludes campaigns that require a specific version. An image is part of the response, so displaying it never requires another server.

Follow `registerInstallation` in `lib/device_registration.dart`, then `startDevice` and `fetchAdvert` in `lib/account.dart`. Rendering lives in `lib/registration_advert.dart` and `lib/account_view.dart`. The optional request uses its own client so a failed advert cannot sign the user out. Run `flutter test test/device_first_test.dart test/registration_advert_test.dart` to check the invitation and card behavior.

## Stage 3.17 acceptance examples

- On a tablet in landscape, the server and status list can scroll. Disconnect stays outside that list and the device tab. Exercise both tabs with safe areas and text sizes up to 3×.
- With two hours left on a free cooldown, a pending card purchase still shows Check payment. One tap checks the provider once. A confirmed purchase can continue the original connection. An unpaid waiting account cannot start a new free window.
- A device previously linked elsewhere can be unlinked while the app is in the background. Returning makes Connect available to try again. Ownership is verified on the next tap. No registration happens simply because the app resumed.
- Pause during guest registration and the profile can still finish saving. A fresh tap is required before opening VPN permission or starting a free period. Pause after the bind was submitted and the app finishes the same connection once on return.
