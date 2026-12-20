# Fortis VPN from installation to renewal

You can browse the globe and server list before signing in. When the signup offer is available, your 3 free days start as soon as you create your FortisNet account. The clock runs for 72 hours, including time spent offline. No card is needed. You only pay if you choose a plan and approve the purchase.

## User flow

```mermaid
flowchart TD
    A[Install and browse servers] --> B[Select a location and press Connect]
    B --> C{Have an account?}
    C -->|No| E[Create a passkey account and start 72 hours if offered]
    C -->|Yes| L1[Sign in with passkey]
    E --> D{Account access}
    L1 --> D
    D -->|Trial or paid| F[Activate this device if needed]
    D -->|Expired| P[View plans or restore a purchase]
    F --> G[Approve VPN permission and connect]
    G --> H{Exit verified?}
    H -->|No| X[Retry or select another gateway]
    X --> G
    H -->|Yes| I[Use the VPN]
    I -->|Trial| J[Show remaining time and plans]
    I -->|Paid| S
    J -->|Subscribe now or after expiry| P
    J -->|No purchase| K[Free access ends without a charge]
    K --> P
    P --> L{App distribution}
    L -->|Store| M[Apple or Google billing]
    L -->|Direct| N[FortisNet browser checkout]
    M --> O{Account verifies access}
    N --> O
    O -->|Pending or failed| P
    O -->|Verified| R[Resume requested connection or keep existing tunnel]
    R --> S{End of term}
    S -->|Renewed| I
    S -->|Prepaid or cancelled| P
    S -->|Payment failed| T[Update payment method]
    T -->|Recovered| I
    T -->|Coverage ends| P
```

## First connection

1. Choose a country for weighted selection or expand it and choose a specific server. Use **Sign in** if you just want to manage the account.
2. Review the disclosure, choose **Continue and sign in**, open FortisNet in the system browser and approve the code shown in your app. Return and choose **Finish sign-in**.
3. For new accounts the trial is already running. Look under **My Account** for the server-provided expiry. Activate the device if prompted. Allow the operating system to add the VPN configuration when you are ready.
4. Wait for the app to verify the selected exit. If permission is denied, retry from the same account. A failed connection, reinstall or new device cannot reset or pause the clock.
5. Sign in on your other devices with the same account. They share the expiry. The standard plan permits three simultaneous reservations. [Manage devices and payment history](account.md).

## Buying and renewing

- Open **My Account** or tap the countdown. Store builds use the platform purchase sheet and support **Restore purchases**. Check the localized price, billing period and first charge before approval.
- Eligible direct builds show **View plans on FortisNet**. Sign in to the same account, review checkout, then return to the app. A browser return alone cannot grant access. The app refreshes on resume, checks up to ten times at three-second intervals after opening checkout, then resumes two-minute foreground refreshes. **Refresh account** checks immediately.
- Closing the drawer or signing out cancels a pending connection. A new connection request is valid for up to ten minutes in memory. After a restart or a longer checkout, press **Connect** again. A purchase made through My Account alone never requests a tunnel.
- A card subscription can be scheduled to follow the trial. Store terms and the checkout confirmation govern when billing starts. Verified prepaid USDC and voucher terms can extend the trial. A voucher does not cancel a recurring plan.
- Manage or cancel with the original store or use **Manage FortisNet account** for card billing. Check the access end date after cancellation. For failed renewals, update the payment method. The app displays account status while open. There are no new background marketing notifications.
- If access has ended, a new lease requires renewed coverage. Inspect the tunnel status before browsing. A blocked tunnel can prevent payment pages from loading. Disconnecting can restore ordinary, unprotected routing depending on the OS kill-switch settings. You can also renew on another device.

## Developer handoff

| Area | Source | Key rule |
| --- | --- | --- |
| Welcome and activation | [AccountGate](../lib/account.dart), [drawer](../lib/account_view.dart) | Keep the selected action only after an explicit Connect request |
| Account status | [AccountPlan](../lib/account_plan.dart) | Use the server expiry for display. The gateway enforces the lease |
| Mobile | [ServerAtlas](../lib/mobile_dashboard.dart), [Android](../lib/android_lab.dart), [iOS](../lib/ios_vpn.dart) | Refresh account access and verify the exit separately |
| macOS | [DiscoveryDashboard](../lib/discovery_dashboard.dart) | Recheck location after profile changes and verify the observed exit |
| Test coverage | [Journey tests](../test/subscription_journey_test.dart) | Mock enrollment, browser return, cancellation and confirmation |
| Backend | [Account service guide](https://github.com/FortisNet/account-page/blob/main/docs/vpn-trials.md) | Issue time-limited access and validate payment independently |

Use the normal store build for iOS. For a separately distributed macOS build or Android APK, opt in with `--dart-define=FORTIS_DIRECT_DISTRIBUTION=true`. Never set this on a store artifact. Keep the existing issuer pin and signing configuration. The public offer comes from the account service. The default is 72 hours. Read `freeHours` from `/v1/vpn/offer` for new accounts and use the authenticated expiry for existing subscriptions. Changing the offer cannot reset a subscription. If that call fails, browsing and sign-in remain available.

Run `flutter analyze --no-pub`, `flutter test --no-pub` and `sh tool/test-native.sh`. The mock enrollment test uses the macOS bundle bridge or an issuer-configured build. Store sandbox purchases, a real device permission prompt and a routed connection across trial expiry require separate qualification. Follow the [connection checks](connection-flow.md#how-to-verify-a-change).

## Production acceptance checklist

Keep launch gated until the following journeys pass on release builds. Record the OS, app revision, gateway, outcome and recovery time without storing personal data or credentials.

| Priority | Journey | Evidence needed |
|---|---|---|
| P0 | Create an account and return to the app | Test fresh signup, sign-in on an existing account, cancelled passkey, expired pairing code and interrupted browser return. Resume only an explicit Connect request. |
| P0 | Connect and stay protected | Check the actual public exit, IPv4, IPv6, DNS, denied permission, sleep, Wi-Fi to cellular, loss of both gateways and recovery. Verify no ordinary-route traffic while protection is required. Check clean route restoration on explicit disconnect. |
| P0 | Use the full trial | Verify the same deadline after reinstall, on all three devices and after revoking one. Reject a fourth reservation. Cross the deadline with an active tunnel, a standby and unavailable account service. Confirm no unauthorized renewal. |
| P0 | Buy and restore | Verify store sandbox, direct checkout and prepaid journeys. Include delayed confirmation, failed purchase, duplicate callback, restore on a new device, cancellation, refund, failed renewal and recovery. Show the actual first billing date before approval. |
| P0 | Recover access safely | Exercise lost passkey recovery, stolen device removal, sign out everywhere, subscription management and account deletion. Give clear options if a blocked tunnel prevents renewal. |
| P0 | Operate the service | Test signup abuse controls, gateway exhaustion, monitoring, key rotation and rollback. Verify privacy disclosures against actual data collection and review authentication and packet handling independently. |
| P1 | Validate quality | Measure physical battery drain, CPU and memory under idle and traffic workloads. Test accessibility, small screens, localization and redacted support log exports. |

The [account deployment guide](https://github.com/FortisNet/account-page/blob/main/docs/vpn-trials.md) covers rollout and legacy trials. Keep the signup offer off until the account service and gateway path are ready.

### Access restored after a lapse

A withdrawn JWT can still have a future expiry. When the account confirms
a lapse or removal of the local device, the app marks the cached product
as withdrawn in secure storage. A failed network request alone does not
set this marker. Once coverage returns and the same device is still
approved, the app requests a new device-bound proof. The old JWT stays
withdrawn. The account drawer stays open to show the receipt. Starting
a tunnel still requires a connection request.
