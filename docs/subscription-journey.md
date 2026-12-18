# Fortis VPN from installation to renewal

You can browse the globe and server list before signing in. On an eligible account, the first week is free. No card is needed. You only pay if you choose a plan and approve the purchase.

## User flow

```mermaid
flowchart TD
    A[Install and browse servers] --> B[Select a location and press Connect]
    B --> C[Sign in with a FortisNet passkey]
    C --> D{Account access}
    D -->|Eligible| E[Start free week and connect]
    D -->|Already covered| F[Activate this device if needed]
    D -->|Expired| P[View plans or restore a purchase]
    E --> F
    F --> G[Approve VPN permission and connect]
    G --> H{Exit verified?}
    H -->|No| X[Retry setup without losing free days]
    X --> G
    H -->|Yes| I[Use the VPN]
    I -->|First confirmed trial connection| J[Seven days of account access]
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
3. Choose **Start free week and connect**. If you opened My Account independently, **Set up 7 free days** prepares the device. Press **Connect** when ready. Accept the operating system's VPN permission only if you want to route traffic through the selected gateway.
4. Wait for the verified exit and the account countdown. The setup deadline covers device registration and connecting. The seven days begin when the account service verifies the first exit. A failed permission prompt does not consume the week. Retry with the same device key.
5. Sign in on your other devices with the same account. They share the expiry. The standard plan permits three simultaneous reservations. [Manage devices and payment history](account.md).

## Buying and renewing

- Open **My Account** or tap the countdown. Store builds use the platform purchase sheet and support **Restore purchases**. Check the localized price, billing period and first charge before approval.
- Eligible direct builds show **View plans on FortisNet**. Sign in to the same account, review checkout, then return to the app. A browser return alone cannot grant access. The app refreshes on resume, checks up to ten times at three-second intervals after opening checkout, then resumes two-minute foreground refreshes. **Refresh account** checks immediately.
- Closing the drawer or signing out cancels a pending connection. A new connection request is valid for up to ten minutes in memory. After a restart or a longer checkout, press **Connect** again. A purchase made through My Account alone never requests a tunnel.
- A card subscription can be scheduled to follow the free week. Store terms and the checkout confirmation govern when billing starts. Verified prepaid USDC and voucher terms can extend the free week. A voucher does not cancel a recurring plan.
- Manage or cancel with the original store or use **Manage FortisNet account** for card billing. Check the access end date after cancellation. For failed renewals, update the payment method. The app displays account status while open. There are no new background marketing notifications.
- If access has ended, a new lease requires renewed coverage. Inspect the tunnel status before browsing. A blocked tunnel can prevent payment pages from loading. Disconnecting can restore ordinary, unprotected routing depending on the OS kill-switch settings. You can also renew on another device.

## Developer handoff

| Area | Source | Key rule |
| --- | --- | --- |
| Welcome and activation | [AccountGate](../lib/account.dart), [drawer](../lib/account_view.dart) | Keep the selected action only after an explicit Connect request |
| Account status | [AccountPlan](../lib/account_plan.dart) | Use the server expiry for display. The gateway enforces the lease |
| Mobile | [ServerAtlas](../lib/mobile_dashboard.dart), [Android](../lib/android_lab.dart), [iOS](../lib/ios_vpn.dart) | Refresh eligibility and confirm only after a matched exit |
| macOS | [DiscoveryDashboard](../lib/discovery_dashboard.dart) | Recheck location after profile changes and verify the observed exit |
| Test coverage | [Journey tests](../test/subscription_journey_test.dart) | Mock enrollment, browser return, cancellation and confirmation |
| Backend | [Account service guide](https://github.com/FortisNet/account-page/blob/main/docs/vpn-trials.md) | Issue time-limited access and validate payment independently |

Use the normal store build for iOS. For a separately distributed macOS build or Android APK, opt in with `--dart-define=FORTIS_DIRECT_DISTRIBUTION=true`. Never set this on a store artifact. Keep the existing issuer pin and signing configuration. The public offer comes from the account service. If that call fails, browsing and sign-in remain available.

Run `flutter analyze --no-pub`, `flutter test --no-pub` and `sh tool/test-native.sh`. The mock enrollment test uses the macOS bundle bridge or an issuer-configured build. Store sandbox purchases, a real device permission prompt and a real routed trial confirmation require separate qualification. Follow the [connection checks](connection-flow.md#how-to-verify-a-change).
