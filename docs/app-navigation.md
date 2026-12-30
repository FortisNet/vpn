# Fortis VPN app navigation and debugging

## Mobile home and settings

The consumer iOS and Android home screen keeps the connection controls,
server search and list together. Tap the account button on the right of the
footer to check the account. Taps and swipes starting on that button never
move the chart panel. A device-only profile shows **Not signed in**, even if
the device has VPN access. **Not now** dismisses the sign-in question.
**Sign in** starts pairing or resumes a pending approval. Guests review the
link before it is applied. **Signed in** opens the profile page directly.
While a saved session is being checked, **Account** opens its current status.

### Free session notifications

On iPhone and Android, open **Settings → Notifications** from the cog.
The three switches work for guests too. They are separate from billing
push notifications. No account, push token or remote sender is needed.

| Switch | Default | Trigger |
| --- | --- | --- |
| 2 minutes before free time ends | On | Two minutes before the end of the connected free session |
| Free session ended | On | When the free window expires |
| Free access available again | Off | When the server's next start time arrives |

The first confirmed free start checks VPN permission and then asks for
notification permission before requesting free time. Declining alerts
does not decline VPN setup. If the phone blocks notifications, use
**Allow notifications** in that section to review system permission.
Turning off a switch removes its pending alert. These preferences survive
sign-out and apply to this device. English and Polish are supported.

**Example.** A new user starts a one-hour window at 09:00. The server
reports an end at 10:00 and another start at 12:00. The warning is due
at 09:58, expiry at 10:00 and the optional reminder at 12:00. The next
window might be only 15 minutes. Opening a notification never starts
free time. The next Connect still goes through normal eligibility checks.

* Disconnect at 09:20. Cancel both protection alerts. Keep the optional
  noon reminder. Disconnecting does not pause the original deadline.
* Reconnect at 09:59. Keep the 10:00 end and skip the warning already due.
  Renewing a shorter gateway credential does not restart the window.
* Buy a plan. When the phone learns of paid coverage, clear all three
  reminders. A purchase on another device cannot cancel a local request
  while this phone is offline and unaware of the change.
* Sign out or delete the profile. Remove the previous account's schedule.
  A later window uses the new server snapshot.
* Close the app. Android uses elapsed-time system alarms and a private
  receiver. A running service also checks the deadline directly. iOS queues
  dated local requests in the notification center. Neither platform needs
  a Dart countdown or a push server to deliver them.
* The OS controls timing and visibility. Doze may batch Android alarms.
  Force-stop, restart, Focus, notification permissions and channel settings
  can affect delivery. Android alarms do not survive reboot. Reopening the
  app lets the next account read refresh the schedule. Delivery never
  controls the tunnel or changes Android blocking policy.

See [the local scheduler and test guide](session-notifications.md).

### Visible IP

Tap **Visible IP** for a snapshot of the addresses seen by FortisNet. With
the VPN off, both rows show the same address. After connecting, **Original
IP** shows the last address observed before connecting, which may be from
a different network if you switched from Wi-Fi to mobile data. **Visible IP**
comes from the latest directory response. The app only describes a verified
VPN exit when the observed address matches the verified gateway.

Opening the popup makes no network request. The dashboard remembers the
address observed before an explicit Connect. Once the tunnel is active,
it shares that address with the Android VPN service or iOS packet tunnel
extension in memory. The native side accepts it once for that tunnel.
After the dashboard is recreated it can ask the surviving service for the
same address. The app never connects around the tunnel to discover it.
If the service has no address, **Original IP** says **Not available**.
The popup follows live status changes. Until the privacy setting loads, the
address stays hidden. Hiding it clears the provider copy for this tunnel.
Turning visibility back on cannot recover an erased address.

A missed response is different from an empty response. The app waits up to
three seconds per exchange and retries after one, two and four seconds.
Returning to the foreground renews the retry budget. A reply from a previous
tunnel or an earlier foreground visit cannot overwrite current state. An
empty acknowledgement means there is no address to recover. The provider
accepts IPv4 and IPv6 literals only for a matching app-started session.
A refused Connect cannot seed a later system start.

### Leaving the app while connected

The screen and the tunnel have different lifetimes. Leaving Home invalidates
the visible address and proof of protection. On return, the app checks the
tunnel again before showing green. The original address is historical. It
can be different from the network the phone is on now.

| What happened | What to expect on return |
| --- | --- |
| Phone locked or another app opened | The same running tunnel keeps its counters and original address. Fresh status and exit checks establish protection again. |
| App screen removed, provider still running | A new screen can read the original address from provider memory. With client statistics enabled, the saved transfer minutes and totals load from the local cache. |
| Gateway changes inside one tunnel | The current gateway’s rate chart starts again. Cumulative byte totals and the original address follow the tunnel. |
| VPN disconnected, free time expired, or native service terminated | The old address cannot be restored from disk. A different tunnel starts a fresh counter baseline even on the same server. |
| VPN started outside the app | The original address stays unavailable, even after a refused in-app Connect. |
| Statistics disabled | No transfer checkpoint, saved timeline or historical recovery. Current tunnel readings and exit verification work independently. |

Closing the app from the task switcher may or may not leave the tunnel
running. A forced stop, a reboot, and uninstalling the app are different
tests. The UI never starts another connection to recover historical data.
If the provider stops while the UI is away, bytes transferred after the
last saved reading may be unavailable.

### Search servers

The **Servers** field filters the loaded directory on the device. Typing does
not contact a gateway or connect the VPN. The refresh icon reloads the list
and keeps the query. Search ignores case and accepts several words in any
order. Each word must match the same server. For example, `UK lon` shows
London in the United Kingdom. Matching text is highlighted, and a country
code such as `GB` highlights the country name. With **Hide public IP** on,
addresses are excluded from both the results and the search itself.

Matching countries open automatically. Collapse a result to hide its cities
without changing the filter. Clear the search with **×** to restore the
countries you had expanded before searching. The country action still picks
a gateway for that country. Tap a specific server row to choose that server.

### CPU and memory history

Drag the center handle up or tap **CPU** or **Memory** to show all three charts.
They share one time axis covering the current minute and the previous 119
minutes. Drag horizontally across any chart to inspect the same minute in
all three. Release to return to live readings and two-hour transfer totals.
Pull the header down, tap it again, or tap the dimmed area to close the panel.

**Data transferred** adds up downloads (teal) and uploads (blue) for each
minute using the same counters as **Statistics → My Client**. For example,
at 14:05 the chart covers 12:06 through 14:05, including the partial current
minute. At 14:06 it drops 12:06, even if there is no new traffic.

Tap the transfer chart to open **My Client** with its usual seven-day view.
Back returns to the dashboard with the slider closed. Turning off usage
history clears the transfer chart and My Client history. The shortcut
still works. The slider never reconstructs minute data from saved 15-minute
totals.

The footer shows live readings. CPU and Memory take the first available
reading each minute, even when the panel is closed. Peak means the
highest recorded sample in the displayed period. CPU can exceed 100% when
more than one core is used. Memory is shown in MiB. While connected, the iOS
reading includes the packet tunnel.

Each footer chart keeps at most 120 samples in RAM. Disconnecting and switching
servers preserve the history. Closing the UI process clears the detailed CPU
and memory samples. With **Save client statistics** enabled, the local cache
also holds up to 120 minutes of measured transfers. A new process loads these
minutes without inventing a per-minute distribution for any missed interval.
If sampling pauses from 10:10 to 10:25, the chart leaves those CPU readings
blank.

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

### Dashboard notices

The iOS simulator can fail to read VPN status. When native iOS reports
`simulatorUnavailable`, the header says **VPN status unavailable** and a warning
card explains that tunnel testing requires an iPhone. A fresh status reading
replaces the warning when the simulator can report status again.

Use the optional [DashboardNotice](../lib/dashboard_notice.dart) on
`MobileDashboard` for one notice above the device controls. The screen owns
when it appears and supplies localized text. Use `NoticeKind.warning` for a
limitation. An informational card can offer an action, for example:

```dart
DashboardNotice(
  message: updateMessage,
  action: (label: updateLabel, onPressed: openStore),
)
```

The card only renders the message and calls the supplied action on tap.
[AppUpdates](../lib/Service/app_updates.dart) checks the installed release
with the account API at launch, on resume and every 15 minutes while active.
A recommendation can be dismissed until the policy changes or the app restarts.
A mandatory update blocks new connections while preserving Disconnect. Only
tapping Update opens the fixed store or website link. A confirmed minimum
can survive an outage for up to 24 hours on the same build. A successful
policy rollback clears it on the next check.

### Navigation

- **Profile** beside the cog opens **My Account** or **My VPN** directly.

- **Cog → Statistics** pushes a page with **The Globe**, **The network**
  and **My Client**. Drag the globe with one finger to rotate it. Spread two
  fingers to zoom in or pinch to zoom out (0.5× to 3×). The + and − buttons
  use the same limits. Reset restores the initial zoom and orientation.
  A flick slows to a stop. A new touch stops the glide immediately. Pinching
  and reduced motion skip the glide. Country captions fade towards the rim.
  Tap a marker to inspect the city and its gateways in a bottom sheet.
  Swipe down or tap outside to keep browsing the same view. Only **Show in
  servers** reveals the city in the server list. It never starts a connection.
  **The network** places the country and time range side by side. It refreshes
  automatically every 15 minutes while open. The time range defaults
  to one day and offers eight ranges. **My Client** defaults to seven days
  and offers one hour, 12 hours, one day and seven days.
- **Cog → About us** introduces FortisNet and the VPN. Each card has a
  **Read more** link to its website. **Privacy** and **Terms** below the cards
  open the VPN policies. If the browser cannot open, copy the address from
  the dialog. Back returns to the dashboard.
- **Cog → Logs** opens a full diagnostic page. Back returns to the dashboard.
- **My Account → Devices → Manual device setup → Open setup** opens the invitation and profile controls. Use the profile icon beside the cog.
  Guests see **My VPN** and can open Devices without signing in. Expanding the
  card only shows instructions. An administrator might send you an invitation
  to connect to a managed gateway. Only use profiles from a trusted source.
  Disconnect before changing the configuration. Back clears private input and
  returns to the dashboard. For regular free or paid access, use Connect instead.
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
   If you decline system approval, a warning card appears above the dashboard.
   **Allow VPN setup** asks for permission again. **Open app settings** opens
   the phone’s settings for Fortis VPN. Neither action starts a session.
   After approval, tap Connect again to use your free time.
3. Open Statistics while a lookup is slow. The pending tap is cancelled.
   A late response cannot connect from the Statistics screen. If an account
   action opens the profile page, Back returns to Statistics.
4. Tap London, then **Show in servers** to return to Home. The free action now names
   London. Tap it separately to connect. A free period requires VPN permission
   and server acceptance. Disconnecting does not pause the period.

The status card in **My Client** follows the dashboard's verification state. Hide public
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

Choose **Help Desk** below **Logs** in the cog menu to open a dedicated page.
Back returns to the dashboard. **Visit website**
opens [vpn.fortisnet.io](https://vpn.fortisnet.io/). **Send email** opens
a draft to `support@fortisnet.io` without attaching account details or logs.
If the browser or email app cannot open, copy the link or address from the
corresponding card. Returning from either external app keeps Help Desk open.
The caption at the bottom of the menu shows the app version and
build number supplied by Flutter at build time.

### Inspect a connection

Choose **Cog → Logs** to open a full page. Back returns to the dashboard.
The app keeps the last 500 raw events from this session. An operation may use two
events. The list joins start and finish by local request ID, so an operation appears
only once. Native events without IDs remain separate. The newest events appear first.

1. Select **Failures** to find unsuccessful operations. Search for a route such as
   `vpn/bind`, a status such as `503`, or a local request number such as `#12`.
   Search also accepts a full displayed endpoint or several terms in any order.
   For example, `POST bind 503` matches one operation containing all three terms.
   A bare number matches a request ID or HTTP status. Prefix it with `#` for
   an exact ID. Only sanitized details and previews are searchable.
   Matching text is highlighted in the list and in the detail sheet. If the
   match is inside a preview or **More**, that section opens automatically.
   Copy and export keep the original sanitized text without highlighting.
   The counts reflect the search. One native HTTP operation can match both filters.
2. Tap a row to open its bottom sheet. Swipe left or tap **Next** for the
   following row, usually an older event. Swipe right or tap **Back** to return.
   The counter follows the filtered list as it was when opened. New arrivals
   cannot move the selected card. Scroll vertically for UTC times, platform,
   app release, service, HTTP category, timings and byte counts. Combined size
   includes only the two measured bodies and excludes transport overhead.
   Live details follow a pending operation until it finishes. For account
   and gateway list requests, time to response headers includes connection setup,
   upload and waiting for the server. Body time measures reading the complete reply.
   A missing measurement means unknown.
3. For example, if a request took 1,250 ms and headers arrived after 1,200 ms,
   most of the wait came before reading the body. **Slow ≥ 1 s** highlights
   completed operations that took at least one second. Use **Pending** to find
   operations that have started without a recorded result.
4. The list updates live as new events arrive. Use the copy icon for one entry
   or **Save visible logs** for all matching operations, oldest first. The search
   text itself is never exported. Clearing removes the entire session log, even
   when the view is filtered, and requires confirmation.

### Reading HTTP previews

The sheet header shows the local request number, such as **#42**, beside
the copy button on the right. Swipe down or tap outside to close the sheet. This identifies an operation in the app session. The centered number
in the footer is the position within the filtered list.

The full-width endpoint appears first and excludes private parameters.
The six boxes below show method, duration, request start in the phone’s local time,
HTTP response, result and measured response body size. A dash means no
measurement is available.
**More** expands the remaining attributes, including UTC timestamps, service,
timing breakdowns and troubleshooting hints when available.

The four HTTP sections show request headers, request body, response headers
and response body. Tap a heading to expand its highlighted JSON. Each section
remembers its own state as you swipe between requests. The copy icon beside
a heading copies that section alone, even when collapsed. The icon in the
sheet title copies the full masked entry. A request still in progress can show **Pending** until
completion. **No body** means a body was absent or the method or status
excludes one. **Unavailable** means the client did not collect that part.
The app never repeats a request to fill a gap.

[HttpPreview](../lib/http_preview.dart) formats a limited set of approved
fields before they reach the session log. For example, a bind request can
show `"connect": true` and `"proof": "[masked]"`. Authorization, cookies,
IP addresses, query values, keys, tokens and arbitrary messages stay private.
Unknown names are grouped under **other fields** or **other headers**.
Arrays, nesting and field counts are bounded. Non-JSON and oversized text
can be omitted. Apple tunnel events use numeric flags to report the
presence of known fields without copying their values across the tunnel
boundary. These are diagnostic previews, not complete wire captures.

Copying one entry includes its masked preview. **Save visible logs** keeps
the compact summary format and excludes previews. The app keeps 500 events in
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
| Cog, login, device details, privacy or logs | [Account view](../lib/account_view.dart), [account state](../lib/account.dart), [log page](../lib/log_page.dart) | The profile icon opens the profile page. The cog opens Settings. Logs is directly below Statistics on mobile. The Mac dashboard registers Refresh with `bindDirectory`. Hide public IP is available under Cog → Settings before login. |
| Sample nodes or simulated connections | [Preview service](../lib/Service/preview_vpn_service.dart) | The preview also supplies local map coordinates. Its connection result cannot establish that internet traffic used a gateway. |

## My Account tabs

[Customer journey diagrams](subscription-journey.md#choose-your-next-step) cover checkout, sharing, linking and replacement.

The same profile page is titled **My VPN** for a device owner. [Guest actions](../lib/guest_access.dart) sign short-lived checkout and recovery challenges using the native device channel. Sharing presents a separate review and signs a registry revision. A shared installation only receives a limited access summary. Its session must never fetch payments or initiate store restoration. See [guest widget tests](../test/guest_direct_test.dart).

The profile icon pushes **My Account** on the standard navigation stack. It opens on **Subscriptions**. Use the Back arrow, Android system Back or iOS swipe-back to return to the previous screen. Before a session
exists, [the signed-out tabs](../lib/account_intro.dart) work locally.

- **Subscriptions** summarizes the available offer or existing-plan sign-in.
  Tap the sentence for timing, privacy and recovery details. Setup and sign-in
  remain visible when available.
- **Payments** explains how to access receipts. It never requests billing
  history without a session or treats private records as an empty history.
- **Devices** shows **This device** with the platform and installed app release.
  Viewing it does not register a key, start free access or use a device slot.
  When a guest profile exists, its registered device row takes precedence.
  If that row is missing, the local card remains available.
- **Cog → Settings → System VPN** opens the VPN pane on Android and macOS.
  On iPhone and iPad, the shortcut explains how to reach **Settings → General
  → VPN & Device Management → VPN** from the app’s Settings page. Opening
  settings does not start a tunnel or grant VPN permission.
- **Cog → Settings** opens a separate page for privacy and local history. Signed-in users can also manage alerts, recovery and sign-out here. Back returns to the dashboard.

**Continue and sign in** and the footer sign-in action lead to the same
[sign-in screen](../lib/account_sign_in.dart) inside the profile page. The tabs
return after approval or cancellation. Closing the profile page preserves a pending
code. Open My Account to resume without requesting another one. Only **New
code** or changing the pairing method replaces the active request.

While the profile page is open, the app checks browser approval every five seconds.
Pending replies keep the same code, QR image, scroll position and buttons.
Only the fixed-height countdown updates each second. Guest linking still
requires an explicit review before the account changes.

Opening My Account with a session fetches current account data.
Pull down from the top of any tab to refresh, including by mouse drag on desktop.
Opening Payments loads the newest receipts automatically. Switching tabs keeps
the loaded pages. Pull down or reopen the profile page and select Payments to fetch fresh data.
The Subscriptions action bar stays outside the scrolling content. It shows only eligible server terms or products returned by the platform store.
My Account, Statistics and the tablet sidebar share [SectionTabs](../lib/section_tabs.dart). The selector stays above the scrolling content. Each tab takes an equal share of the row, and all tabs grow together when a label wraps. The account page reserves space below the tabs for the loading bar so the content stays in place during refresh.

| Tab | Controls |
| --- | --- |
| Subscriptions | Sign in, check coverage, activate, renew, redeem a voucher, manage store subscriptions and link a guest profile. |
| Payments | Receipts appear automatically. Recent store updates also appear here. |
| Devices | Check reservations, manage registered devices, approve another device and inspect guest registration details. Mobile users can expand Manual device setup here. |

## Follow a click

```mermaid
flowchart TD
    A[Directory and saved locations] --> B[Country list and globe]
    B --> C[Country arrow]
    C --> D[Expand or collapse]
    B --> E[City marker]
    E --> S[Inspect location in sheet]
    S -->|Show in servers| F[Clear filter, expand country and reveal city]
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
Tap it to inspect both gateways. Choose **Show in servers** for their IP cards. Browsing keeps the current connection highlight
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
clickable. If the IP is masked, check Cog → Settings first. For an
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
| Profile or login regression | [Device and profile page tests](../test/account_devices_test.dart) and [subscription tests](../test/subscription_journey_test.dart) exercise account state and resuming setup. |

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
selected period when opened, when changing to an uncached period, and every 15 minutes while selected. The tab caches up to eight periods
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

Tap a measured column to open [interval details](../lib/statistics_details.dart).
The first tap fetches the public [gateway report](https://vpn.fortisnet.io/api/statistics/network/1d)
for the chart period. Other columns reuse this snapshot. The left and right arrows skip missing readings. The sheet shows local
times, clipped to the last published sample when available. It uses the selected
country filter and groups nodes by their reported country and region. A node
without a region stays under its country. The historical location can differ
from the current directory if a gateway moved.

The [reader](../lib/Service/network_breakdown.dart) requires the same period,
sample timestamp, start and column width as the chart. If reports are out
of sync, the chart values remain visible and **Retry** requests fresh details.
Public measurements are rounded by the collector. For each region add ready
seconds and divide by known seconds. For CPU add CPU totals and divide by
sample counts. For example, one 80% observation and three observations totalling
40% give 30% across the four samples. Missing readings show a dash.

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
apart with nondecreasing counters contribute to rates and observed time.
On mobile the native counter lifetime has a random UUID. A hash of that UUID,
the last counters and sample times are saved atomically with local usage.
The raw UUID and original address stay out of the cache. A match never
authorizes VPN access or proves protection.

For example, suppose the download counter reads 10 MiB before locking
the phone and 16 MiB on return. With the same counter lifetime, increasing
native time and nondecreasing counters, the app adds 6 MiB once to the totals.
A note identifies that amount. The bars show only measured intervals. The
app has no evidence of which minute carried those bytes. A reset, a different
tunnel or an unreadable identifier cannot bridge the gap. Each quarter hour keeps
up to 16 separate gaps. For example, a range starting at 10:05 excludes a
pause starting at 10:02 and includes a pause starting at 10:08. If a 17th
gap arrives, the two oldest are combined using the earlier start. A narrow
range may then omit the second gap. These figures are unsuitable for billing.

[ClientHistory](../lib/Service/client_history.dart) uses 672 quarter-hour slots
in the local app cache. The OS can evict it. The first counter checkpoint is
scheduled after two seconds. Further writes are batched for up to a minute
and requested when leaving the foreground. Killing the UI before a write
can lose unsaved measurements. Without a saved baseline, even a surviving
provider cannot reconstruct the earlier interval. Expired entries are discarded
while running and at next launch. No node IDs, addresses, destinations or
account data are saved in this cache. Usage belongs to this installation across
sign-ins. Nothing from it is sent to the server.

**Cog → Settings → Save client statistics** defaults to on. Disabling
clears memory and the cache, and persists the choice in secure storage.
Re-enabling starts fresh. Run `flutter test test/statistics_test.dart` for the
ring, recovery, opt-out and tab refresh tests.

## Device profile and renewal shortcuts

The sidebar, phone and tablet use `AccountGate.primaryAction`. Disconnect takes priority for an active tunnel. The device trial still requires a verified offer, a compatible build and platform consent. The welcome link helps returning customers recover an existing account.

- [Automatic access](../lib/automatic_access.dart) checks current coverage, the session and the registered device. [AccountGate](../lib/account.dart) compares the SHA-256 digest of the public key with the existing device ID before automatic repair. The service verifies the signed challenge and enforces revocation, account ownership and limits. New enrollments remain subject to server approval. The app never substitutes a store receipt for identity proof.
- [Server selection](../lib/Service/node_load.dart) prefers current measurements. When none exist, only live eligible entries compete using sustained load, gateway cost or available slots, age and stable address order. A saved entry can trigger a recheck. It cannot grant a route.
- [Renewal dialog](../lib/renewal_dialog.dart) uses the account plan, independent of gateway availability. Eligible customers can see renewal options during the last seven days of trial or prepaid access. The app checks current eligibility again when the dialog closes. Store approval alone does not establish coverage.
- An explicit connection request lasts at most ten minutes. Closing the profile page during checkout or cancelling a store purchase clears it. Verification and receipt processing can still complete. `continueRequest` consumes the callback once and waits for profile-change listeners before retrying the selected destination. The dashboard still requires an exit check to display protection.
- Active tunnels keep the native renewal path. The foreground app checks on resume and every two minutes. For a disconnected direct profile with at most 285 seconds left and more than 30 seconds of additional coverage, it can request a replacement. It rechecks native status and expiry before installing a longer-lived credential. A transient refresh failure leaves the valid one in place. This is not a guarantee that a suspended app will wake up.
- My Account → Devices → Advanced · Registration details holds guest identifiers. Keep recovery codes, payment tokens and device identifiers out of logs.

Use `flutter test --no-pub test/automatic_access_test.dart test/node_load_test.dart` on a Mac with the Flutter test runner. The macOS widget cases use a fake tunnel and method channel. Separately run `flutter test --no-pub --dart-define=FORTIS_GATEWAY_CA=fixture`. The fixture flag repeats the suite in direct product mode, adds the renewal cases and must never be used in a distributed build.

## After device registration

The dashboard may show one optional FortisNet card after successful registration. Tap **×** to dismiss it. A card with an arrow opens **My VPN**. On screens shorter than 680 logical pixels, look in the scrollable profile page instead. This keeps the dashboard controls available in landscape. The card expires automatically within ten minutes. Reopening the app or pressing Connect does not request another card.

For example, a new iOS installation may receive a welcome message. If the app restores the same key later, it can receive only campaigns that include restores. The server chooses the audience. The app sends its locale language, region and numeric Flutter build only when invited. A missing build excludes campaigns that require a specific version. An image is part of the response, so displaying it never requires another server.

Follow `registerInstallation` in `lib/device_registration.dart`, then `startDevice` and `fetchAdvert` in `lib/account.dart`. Rendering lives in `lib/registration_advert.dart` and `lib/account_view.dart`. The optional request uses its own client so a failed advert cannot sign the user out. Run `flutter test test/device_first_test.dart test/registration_advert_test.dart` to check the invitation and card behavior.

## Stage 3.17 acceptance examples

- On a tablet in landscape, the server and status list can scroll. Disconnect stays outside that list and the device tab. Exercise both tabs with safe areas and text sizes up to 3×.
- With two hours left on a free cooldown, a pending card purchase still shows Check payment. One tap checks the provider once. A confirmed purchase can continue the original connection. An unpaid waiting account cannot start a new free window.
- A device previously linked elsewhere can be unlinked while the app is in the background. Returning makes Connect available to try again. Ownership is verified on the next tap. No registration happens simply because the app resumed.
- Pause during guest registration and the profile can still finish saving. A fresh tap is required before opening VPN permission or starting a free period. Pause after the bind was submitted and the app finishes the same connection once on return.
