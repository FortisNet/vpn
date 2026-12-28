# FortisNet Account in Fortis VPN

[Free windows, checkout and renewal diagram](subscription-journey.md)

The account interface is enabled by default on Android, iOS and macOS. Use `--dart-define=FORTIS_ACCOUNT=false` only for standalone test harnesses. Supply the trusted public issuer using FORTISWIRE_ISSUER_SPKI on Android and iOS and the existing Issuer.spki resource on macOS. A build without a trusted issuer can check UI behavior only.

## Device first

Choose **Set up this device** when available or start with **Try 3 days free**. Buy and manage the plan in **My VPN**. Linking a passkey is optional. [Sharing, recovery and device ownership](../README.md#use-another-device-without-signing-up) describes what to save before uninstalling.

## Personal account or legacy setup

1. Browse the public server directory. Choose **⚙ → My Account** in the top bar or press **Connect** and confirm the login prompt. Read the disclosure and continue. Open the account portal in the system browser. Approve only the code shown on your device within five minutes.
2. Finish sign-in in the app. Use the same FortisNet account on every device. A VPN session is scoped to this service.
3. Web registration creates no free time. Check your plan, recover paid access or use Connect on an eligible verified installation. Your devices share one account timer.
4. A pending Connect request can activate this device automatically. For manual setup activate the device while disconnected. The platform signs a one-use challenge with its VPN key. Only the public key and proof leave the device.
5. Open VPN controls, choose a gateway and connect. The gateway requires both a valid certificate and current lease. Controls remain reachable for offline disconnect.
6. Three devices can reserve access simultaneously. A local disconnect can leave a reservation for up to 15 minutes. Release a connection from the account screen to free it earlier. Activate again before reuse. For a lost device, revoke its key and sign out other sessions in the portal. Follow the issuer retirement procedure as well.

Implementation starts in lib/account.dart and the native ManagedDevice and Identity classes. The sibling account-page/docs/architecture.md defines the signing transcripts and access rules. See account-page/docs/operations.md for store configuration, test boundaries and remaining release gates.

## London test on macOS

macOS activation and connection use the P-256 public key bundled as Contents/Resources/Issuer.spki. Restore the approved public pin to build/macos-wire/issuer.spki after a clean build directory reset and before building. The Flutter issuer define is optional on macOS and must match the bundled key if supplied. Use a signed release with the embedded packet-tunnel extension.

1. Choose **Sign in**, then **Continue and sign in**. Copy the code, choose **Open FortisNet sign-in**, use the passkey for the approved account and enter the code within five minutes.
2. Choose **Finish sign-in** in the app. The account should show London and a test expiry. No store purchase is required. **Activate this device** while disconnected. The Mac signs a fresh challenge. It reuses an existing signed profile if available or requests a new issuer slot.
3. Select **United Kingdom → London** and **Connect**. Only approve the system VPN dialog if ready to change the default route. Wait for the exit check to report 138.68.172.190. Disconnect and verify the previous public IP returns.
4. For a failed activation retry using the same app and key. Avoid deleting the key or revoking it while troubleshooting. This issuer has finite slots. Directory reads are public. Enrollment and lease requests can originate from any network. The account service checks the session, access and device proof. The issuer is private.

The London deployment is IPv4-only and blocks tunneled IPv6. It is a test gateway. A successful sign-in or device activation does not prove that traffic is flowing through it.


## My Account

Use **Settings → Hide public IP** to mask the address on the dashboard. This preference leaves the exit verification check enabled. Open **My Account** above the globe, or use the globe icon to return to VPN controls. The account screen shows the FortisNet account ID, access expiry in local time, active billing sources when available and every registered, unrevoked device. London test access is labelled separately. An active entitlement can come from a test grant, so the app does not claim that a payment was made. Manage Apple and Google subscriptions through their respective stores. Use **Manage FortisNet account** for the web portal.

The app refreshes access and devices every two minutes while in the foreground, on resume and on manual refresh. In-app reminders appear in the final seven days and again during the last 24 hours. These are visible while using the app. They do not schedule OS notifications. A sync warning means the last known details may be stale. The gateway still makes its own access decision.

The device menu supports three actions on updated VPN servers.

- **Rename** changes the display name for this account. The short fingerprint distinguishes devices with identical names.
- **Release connection** clears the reservation and device binding. The gateway may take time to receive the update. Activate again before reconnecting. A reservation alone does not prove that a tunnel is currently online.
- **Revoke key** permanently retires the key in the account service. Check the device name and fingerprint, approve in the signed-in browser, then choose **Finish revocation** in the same app within five minutes. If the request expires, cancel it and start again. A retired key cannot be reactivated.

The **This device** marker identifies a key bound to the current app session. It disappears after release or a new sign-in until activation. Sign-out and local tunnel disconnect are separate actions. Disconnect first if you want traffic to stop immediately.

## Payments

Choose **My Account → Payments**. Expand a purchase for the product, coverage, tax, conversion and transaction details available from the provider. Use **Show older payments** to load the next page. Pull down for the latest receipts. Switching tabs keeps the loaded pages. Reopening My Account or signing out clears the in-memory list.

The paired VPN session can only request VPN purchases. Use **Manage FortisNet account** to see other services in the signed-in portal. Payment history loads automatically when you open Payments and kept separate from the countdown to access expiry. A test grant can provide access without a purchase. The shared API and deployment requirements are in the account-page architecture guide.

## Claim a voucher

When available, open **My VPN → Subscriptions → Voucher** as a guest or **My Account → Subscriptions → Voucher** after linking. Enter the code and choose **Redeem voucher**. Your access starts immediately or after existing VPN coverage. The receipt shows a week, calendar month or calendar year of service and the exact start and end dates. A zero total means nothing was charged when you redeemed the code. Open **Payments** to see the receipt again.

If the connection drops, retry the same code on the same account. A retry returns the existing receipt. A voucher does not cancel an existing store subscription. Check the renewal settings separately. Activate this device while disconnected before starting a new tunnel.


## Running on macOS from VS Code

Open the `vpn` folder, select **macOS** in the Flutter device picker, choose **Fortis VPN (selected device)** in Run and Debug and press **F5**. Quit previous copies with **⌘Q** first. The red window button only hides the dashboard. The launch configuration enables account mode and builds the native extension. Keep the approved public issuer in `build/macos-wire/issuer.spki`. Restart the debug session after native Swift changes.

An active subscription and the device certificate expire independently. London device certificates last 24 hours. Normal renewal starts after 18 hours while the tunnel is running or reconnecting. A Mac that was offline through renewal can show **Discovery only**. Keep the existing device key. With operator approval for the expired certificate, use **My Account → Activate this device** while disconnected. Verify London shows **FortisWire** and **Connect** is enabled. Actual routing requires a separate connection and exit IP check.

## Approve a second device

On the new device choose **Continue and sign in** and **Show QR code instead**.
Scan with a trusted device, compare the visible codes and confirm with your
FortisNet passkey. On the new device choose **Finish sign-in** within five
minutes. The QR code contains only a request identifier. Never approve an
unsolicited code. An expired request requires a new code.

The platform signs the redemption challenge with the same P-256 key used
at enrollment. A VPN session does not authorize account administration.
A valid subscription and an available slot are still required. Keep server
selection, authorization and tunnel readiness as separate checks.

## FortisAuth gateway tickets

Android and the shared iOS and macOS packet tunnel request a lease for the
selected exit before opening a managed association. An absent `admission`
field preserves the existing lease flow. If present, the field must contain
a compact token of at most 768 bytes. The native worker receives the ticket
in memory and sends it inside encrypted control records until activation.
Keep it out of Flutter preferences, profiles, crash reports and logs.

Each standby association requests its own destination-specific ticket.
A fresh connection needs a fresh lease request. Ticket expiry bounds
admission, while the existing lease and revocation checks continue during
the tunnel. A tunnel cannot start on a ticket-required gateway using only
a legacy lease. This profile is for isolated pools until both failover directions
pass on real devices and the upgraded monitors verify the exits.
