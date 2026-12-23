# FortisNet VPN from installation to renewal

[Local qualification and release gates](customer-journey-qualification.md)

Browse servers without signing in. If **Try 3 days free** appears, choose it to register this installation. Your 72 hours start when FortisNet confirms the first working VPN exit. Device-first mode reserves the free offer for this path. Creating a web account does not issue another trial. No card is required and the trial does not renew automatically.

## Choose your next step

The gear menu opens **My VPN** for the original guest installation. A linked profile uses **My Account**. Open **Subscriptions** for access and **Payments** for receipts. Pull down to refresh. A receipt shows a transaction. The access deadline tells you whether the service currently permits a connection. The dashboard shows whether the VPN is actually protecting traffic.

| What do you want to do? | Start here | What changes? |
|---|---|---|
| Try the VPN | [First connection](#first-connection-without-a-personal-account) | The installation gets a key and a guest profile. No personal login or card. |
| Keep using this device | [Choose and pay](#choose-and-pay) | Verified coverage belongs to the current profile. |
| Add a phone or laptop | [Share access](#share-access-without-a-personal-account) | The new device gets its own key. The original stays in control. |
| Manage the plan with a passkey | [Link the installation](#adding-this-installation-to-an-existing-account) | The personal account takes ownership. The original device keeps its key. |
| Replace a phone | [Recover a paid plan](#recovering-a-paid-guest-subscription) | Moving the plan signs the old installations out. |
| Understand a charge, cancellation or refund | [Follow the billing status](#renewal-and-expiry) | The service rechecks all remaining coverage. |

If you already paid, **recover or link the original profile before buying again**. A new installation can have a different profile even on the same phone. See [device and profile IDs](../README.md#how-a-device-belongs-to-an-account).

The diagrams describe supported configurations. Features depend on the build, the service and device eligibility. [Local qualification](customer-journey-qualification.md#device-owned-purchase-and-optional-linking) separates simulated purchases from private tunnel tests.

## First connection without a personal account

During setup the gateway permits only the account and catalogue connections needed to verify the exit. It blocks general forwarding until the issuer signs a separate activation for that grant. If confirmation succeeds but activation is delayed, the displayed trial clock can already be running. Choose **Retry activation** to reload the plan and check the connected gateway again. Reconnect if the tunnel is down. The Logs drawer measures an explicit free-start tap through verified gateway approval with a local monotonic timer. It includes time spent in permission prompts. A process exit can leave an unfinished sample.

On Android, **Protected** describes a verified active exit. Android can still stop the service. The system may restart an interrupted managed product connection. To block traffic during a gap, enable **Always-on VPN** and **Block connections without VPN** in Android settings. Blocking also applies after manual disconnect. A restart is never guaranteed.

```mermaid
flowchart TD
    A[Open the app and browse locations] --> B[Choose free start or set up this device]
    B --> C[Register the device key and check eligibility]
    C --> D{Free setup granted?}
    D -->|No| E[Use existing coverage or view plans]
    D -->|Yes| F[Allow VPN setup and establish a restricted tunnel]
    F --> G{Exit and gateway receipt verified?}
    G -->|No| H[Check connectivity and retry within setup limits]
    H --> F
    G -->|Yes| I[Record the trial start and deadline once]
    I --> J{Gateway accepts activation?}
    J -->|Waiting| K[Trial clock running, general traffic blocked]
    K -->|Retry activation| J
    J -->|Yes| L[Verify forwarding before showing Protected]
    L --> M[Use the trial until its deadline]
    M -->|No purchase| N[Free access ends without charge]
    M -->|Subscribe| O[Choose a plan in My VPN]
    N --> O
```

If the service offers registration without a free trial, **Set up this device** still creates a guest profile. It does not open a setup tunnel or start a clock. A failed registration is different from an ineligible trial. Retry registration before attempting payment.

1. Select **Start setup and connect** and allow the system VPN prompt. Keep the app open. New direct clients reserve eligibility at registration. The first signed connection request opens a 15-minute window. The server counts a window when it returns a signed credential. After three windows, an eligible device can retry after each 24-hour cooldown. A credential issued before a gateway failure still counts. An unsuccessful connection consumes setup time only. Retry from **⚙ → My Account** if the window expires.
2. Open **⚙ → My VPN → Subscriptions → Trial timeline**. Check the registration date, windows used, first verified connection and deadline in your local time zone. The server decides the deadline. For example, a Monday 09:00 UTC start ends Thursday 09:00 UTC even if you disconnect overnight. Refresh after an interrupted confirmation.
3. Expand **Registration details** for the platform, verification method and support identifiers. Keep those IDs private. FortisNet records a pseudonymous VPN profile. Your private signing key stays on the device.
4. Under **Purchases and recovery**, review how to keep access. For an eligible guest, choose a plan directly in **My VPN**. After payment, use **Link account for recovery and sharing** whenever you are ready. Tester builds disable purchases and restores. Restore checks ownership. Direct guest checkout and limited sharing use the original device key. See [guest sharing](../README.md#use-another-device-without-signing-up).
5. Before replacing your phone or reinstalling, choose **Link or create FortisNet account** or the recovery and sharing button after purchase. Compare the codes, approve the passkey request in your browser and confirm the destination in the app. Your registered device follows you. Check which deadline applies in the confirmation dialog. An account with trial history keeps its own deadline, including an expired one. Trials never stack. A new account created through linking keeps the original deadline.
6. **Delete device profile** requires confirmation and a device signature. It removes access and history from the service. Local keys and a server-side trial claim hash remain. Cancel any recurring subscription separately in the store. Losing the device before linking may prevent recovery.

## Choose and pay

Choose **Subscriptions** on the device that should own the plan. If prices are missing, check whether this is a tester build or a shared device. Neither can start a purchase. The service and the build must both allow the payment method.

```mermaid
flowchart TD
    A[Open Subscriptions] --> B{Already paid or waiting?}
    B -->|Yes| C[Check or restore purchase]
    B -->|No| D{Available method}
    D -->|Store| E[Apple or Google]
    D -->|Direct card| F[Signed checkout]
    D -->|Bitcoin| G[Pay invoice]
    D -->|Voucher| H[Redeem code]
    E --> I{Coverage status}
    F --> I
    G --> I
    H --> I
    C --> I
    I -->|Pending| J[Keep existing order]
    J --> C
    I -->|Failed or cancelled| K[Review Payments]
    I -->|Scheduled| L[Check first charge date]
    I -->|Active| M[Check deadline]
    M --> N[Resume or tap Quick Connect]
```

- **Store purchase.** The store account authorizes the charge. A personal FortisNet account is optional for an eligible guest. Use **Restore purchases** on the original profile if delivery is interrupted. A receipt tied to a different profile cannot move the plan.
- **Direct card.** Choose an offered period of one, three or twelve months. A guest signs a one-time request and goes directly to the payment provider. A linked customer uses the account portal. Check the renewal interval, amount and first charge date before confirming.
- **Bitcoin.** This is prepaid access. If you sent any funds, check the original invoice. Only set aside an unpaid invoice when nothing was sent. An old payment address may still accept funds.
- **Voucher.** Enter the code once. If the reply is lost, retry the same code on the same profile to retrieve the receipt. A voucher does not stop an automatic renewal.

A checkout return page never opens the VPN. The app reads the verified plan again. An explicit pending connection may resume after verification. Opening **Subscriptions** on its own never requests a connection. See [buying and renewing](#buying-and-renewing) for polling, cancellation and timing.

## Share access without a personal account

Use this when you want **both devices to keep working**. Start on a fresh installation before it registers a separate guest profile. The paid owner and approved devices share the plan limit, up to three keys including the owner.

```mermaid
sequenceDiagram
    participant New as New installation
    participant API as Account service
    participant Owner as Original paid device
    New->>API: Request pairing for its own public key
    API-->>New: Return code and private redemption secret to the app
    New-->>Owner: User enters the code or pastes the QR link
    Owner->>API: Request the proposed device list
    API-->>Owner: Device ID and challenge for this revision
    Owner->>Owner: Compare the code and confirm with the device lock
    Owner->>API: Sign and approve the new list
    API->>API: Recheck coverage, capacity and current revision
    New->>API: Redeem with the secret and proof of the new key
    API-->>New: Restricted VPN session
    New->>API: Request its own connection permission
```

1. Choose **Pair with another device** on the new installation. The pairing code expires after five minutes. The app keeps the separate secret private.
2. On the original installation open **My VPN → Devices → Approve another device**. Enter the 12-character code or paste the matching QR link. Compare both screens before approving. Scanning the browser link instead takes you to the personal passkey flow.
3. Finish pairing and connect on the new device. It can check its access and use the VPN. It cannot see payments, purchase a plan, approve another device or recover the owner profile.
4. To withdraw permission, choose **Remove shared device** on the original installation. The service removes the session and renewal eligibility. Existing gateway credentials may continue briefly while revocation propagates.

If the code expires, request a new one. If approval succeeded but redemption failed, inspect **Devices** for an unused approval before trying again. Remove shared access before linking the owner to a personal account. Reapprove additional devices under the linked account.

## Recovery and ownership

### Recovering a paid guest subscription

**Restore** checks a purchase for its existing owner. **Move** transfers a paid guest plan to a replacement installation. **Link** gives a personal account control of the plan. Choose the action that matches what you still have.

```mermaid
flowchart TD
    A[Need access to an existing purchase] --> B{Linked personal account?}
    B -->|Yes| C[Sign in with a passkey or use browser recovery]
    B -->|No| D{Original guest profile still available?}
    D -->|Yes, same device| E[Refresh coverage or restore the store purchase]
    D -->|Replacing it| F{Confirmed recovery code saved?}
    D -->|Lost| F
    F -->|No| G[Can the owner still save a code?]
    G -->|Yes| H
    G -->|No| X[Transfer unavailable]
    F -->|Yes| H{Original owner device available?}
    H -->|Yes| I[Get a five-minute approval on the original device]
    H -->|No| J[Request independent support review]
    J -->|Approved| K[Use the one-time approval within 15 minutes]
    I --> L[Enter both codes on an empty replacement profile]
    K --> L
    L --> M{Transfer verified?}
    M -->|No| N[Check the codes and destination before retrying]
    M -->|Yes| O[Old sessions retired and paid deadline preserved]
    O --> P[Save a new recovery code and reconnect]
```

**If the owner device is gone and no code was saved**, a receipt or shared installation alone cannot authorize a transfer. Support approval replaces the second factor only. Check recurring billing with the original provider before buying again. Never send your recovery code to support.

Link a passkey and register a second authenticator if possible. If you stay a guest, generate a recovery code before you lose the installation. Save the full code in a password manager. The app hides the code and asks for the full saved copy. Confirm within ten minutes. If the response is lost, keep both codes and use **Retry activation** with the same candidate. The server may already have replaced the old code. Cancelling before sending a confirmation leaves the existing code active. A passkey is the recommended recovery method.

**Without signing up**, set up the replacement as a new guest and select **My VPN → Subscriptions → Move a paid plan here**. Use the saved code and the approval described below. Only a fresh destination with no purchases can receive a paid guest plan. The old installation and shares lose access. Verify the deadline and create a new backup. A replacement trial is discarded.

**For browser recovery**, open **My Account → Subscriptions → Recover account**. If a new guest profile already exists, choose **Recover a previous VPN profile**. For paid profiles, open **Approve account recovery** on a still-enrolled device. Enter its five-minute approval and your saved recovery code in the portal, then create a new passkey. If you have neither a working passkey nor an enrolled device, select **Lost access to every registered device?** in the portal. Request manual review without sending credentials. After independent review a one-use support approval can replace the device approval for 15 minutes. You still need your saved code. Completing recovery consumes the code and signs out the previous devices. Return to the app and sign in or link your replacement installation. Check the existing paid-through date before starting a purchase. Create a fresh account recovery code in Security.

If you already linked a passkey, use it directly. A store receipt alone cannot authorize a transfer. Never give a recovery code to support. Deleting a profile is different from reinstalling the app and can permanently remove access.

### Adding this installation to an existing account

Linking is optional. Resolve overlapping paid plans or open checkouts before combining profiles. A store launch can reserve checkout for up to five minutes. If you paid, wait for the result before retrying. Remove any guest shares first. The guest device must approve the destination even after a successful browser sign-in.

```mermaid
sequenceDiagram
    participant App as Guest installation
    participant Web as Account portal
    participant API as Account service
    App->>API: Request pairing for the current key
    API-->>App: Pairing code
    App-->>Web: User opens the sign-in link and compares codes
    Web->>API: Approve this key using the destination passkey
    App->>API: Request link preview
    API-->>App: Destination ID, trial impact and challenge
    alt User cancels
        App->>App: Keep the guest profile and purchases
    else User confirms the intended destination
        App->>API: Sign the transfer with the original device key
        API->>API: Recheck eligibility and lock both owners
        alt Conflicting purchases or missing approval
            API-->>App: Reject the transfer without moving purchases
        else Accepted
            API->>API: Move history, preserve provider references and retire the guest session
            API-->>App: Return the new session and credential retention result
        end
    end
```

| Destination at confirmation | Result for free time |
|---|---|
| No trial or setup history | Keep the guest's original deadline or pending setup reservation. |
| Prior trial, expired trial or setup reservation | Keep the destination history. The guest's remaining free time is discarded. |
| User cancels before transfer | The guest keeps its existing access. Check the portal for any key approval already recorded. |

The paid subscription keeps its verified deadline. For example, a later store refund may still arrive with the old guest UUID. The service looks up the current owner through the purchase alias before updating coverage.

**Example with two devices.** Your laptop already uses a personal account and the phone has a guest profile.

1. On the phone, open **⚙ → My VPN → Subscriptions**. Choose **Link or create FortisNet account** or **Link account for recovery and sharing**.
2. Open the link on the phone or scan the QR code on the laptop. Choose the laptop account's passkey and approve the matching code.
3. Back on the phone, choose **Review account link**. Compare the destination ID and check the trial deadline. If all three places are occupied, review registered devices first.
4. Choose **Link device** and verify with biometrics or the device lock. Refresh **Devices** to see both installations. The laptop stays signed in. The phone keeps its key and receives a new session.

The browser approval records an authorized public key. The phone must still sign the transfer to move the guest profile and its eligible purchases. Cancelling the final dialog leaves the guest profile in place. If you approved the key in error, remove that authorization in the account portal. A web login alone cannot move a profile.

When the destination account covers a current signed product grant for its full remaining lifetime, the service transfers the grant to the new session. The app keeps the installed credential. A shorter plan, expired coverage or insufficient capacity can interrupt the connection. Check the VPN indicator after linking.

For a paid guest, use [device sharing](../README.md#use-another-device-without-signing-up). To approve from an existing personal account device, open **Approve another device**. Enter the 12-character code from the new installation and confirm locally. The browser opens the matching passkey approval. Verify both codes. Approval still requires your account passkey.

### Recovery before you create a personal account

Choose **⚙ → My VPN → Subscriptions → Create recovery code**. Confirm the saved copy before relying on it. No code is sent by email.

- **No purchase history.** Browser recovery can use the saved code alone to create a passkey.
- **Purchase history.** Even an unpaid open checkout or an expired subscription can require separate device or support approval for browser recovery. Moving a paid guest plan in the app also requires an existing VPN contract.
- **Already linked.** Use the destination personal account’s recovery settings. The former guest code no longer controls the plan.

**Recent security activity** shows the latest 30 account events in local time, including approvals, registrations, recovery, trial activation and linking. No browsing destinations or packet contents are recorded in this history.

## How the app verifies the exit

The app checks the selected public IP and requests a unique challenge. The connected gateway signs that challenge and its active access grant inside the tunnel. The account server checks both before starting the timer. The server can reject a late receipt after switching gateways. Refresh the plan and reconnect if the start time is missing. This step is needed only during setup.

## Local verification

Run `flutter test --no-pub test/device_first_test.dart test/guest_checkout_test.dart test/guest_direct_test.dart test/trial_receipt_test.dart` for the registration, timer and narrow-screen fixtures. The app requires the account, direct product and hybrid identity features, gateway trust configuration and a matching platform in the server offer. The test fixtures isolate requests from the public account service. An ordinary build will keep showing the existing sign-in path until the connected server enables this offer. See the [server verification guide](https://github.com/FortisNet/account-page/blob/main/docs/vpn-trials.md) for provider checks and setup policy.

## Personal account flow when the separate signup offer is enabled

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
    O -->|Pending| Wait[Check the existing purchase]
    Wait --> O
    O -->|Failed| P
    O -->|Verified| R[Resume requested connection or keep existing tunnel]
    R --> S{End of term}
    S -->|Renewed| I
    S -->|Prepaid or cancelled| P
    S -->|Payment failed| T[Update payment method]
    T -->|Recovered| I
    T -->|Coverage ends| P
```

## First connection with a personal account

1. Choose a country for weighted selection or expand it and choose a specific server. Use **Sign in** if you just want to manage the account.
2. Review the disclosure, choose **Continue and sign in**, open FortisNet in the system browser and approve the code shown in your app. Return to the app. It checks approval automatically. **Finish sign-in** also checks manually.
3. Only the separate signup offer starts a trial at account creation. Look under **My Account** for the server-provided expiry. Activate the device if prompted. Allow the operating system to add the VPN configuration when you are ready.
4. Wait for the app to verify the selected exit. If permission is denied, retry from the same account. A failed connection, reinstall or new device cannot reset or pause the clock.
5. Sign in on your other devices with the same account. They share the expiry. The standard plan permits three simultaneous reservations. [Manage devices and payment history](account.md).

## Buying and renewing

VS Code runs the normal dashboard, session and account service. There is no separate checkout account or local entitlement flag. For account-hosted checkout, tapping a plan button in **Subscriptions** or the expiry dialog sends its catalogue ID and price directly to the account service. The browser opens the selected quote for confirmation without another plan picker. A guest signs a plan-specific challenge. The browser receives a five-minute ticket in a URL fragment and clears it immediately.

When **Emulate Payment** is enabled on the account page, all accounts can use it without individual approval. It grants prepaid VPN coverage at no charge. Normal subscription eligibility and device ownership checks still apply. The app waits for the normal account refresh, displays the resulting subscription and uses the regular VPN credentials. A page visit, browser success message or pending order cannot grant access. Payment history distinguishes emulated payments from card charges.


The tester build and tester service disable purchases. The review build is for a separate sandbox. Follow [the release guide](../RELEASE.md) to select the appropriate helper. A raw Flutter build is unsuitable for either environment. A direct guest with `guestCheckout` goes to the payment provider with a signed checkout request. The portal route for a linked account requires browser sign-in. Apple and Google checkout also support a registered guest when the service returns `guestStorePurchase`.

- Open **My Account** or tap the countdown. Store builds use the platform purchase sheet and support **Restore purchases**. Check the localized price, billing period and first charge before approval.
- For legacy web checkout without the hosted checkout capability, **Subscriptions → Buy** opens the plan picker. Eligible direct builds show **Buy 1 month**, **Buy 3 months** and **Buy 12 months** for available card plans. For a linked account, the browser highlights the selected term after ticket verification. The selection is a display hint only. The portal confirms the current offer and the server verifies the price and duration. Sign in to the same account, review checkout, then return to the app. A browser return alone cannot grant access. After web checkout opens, the app checks access every 10 seconds while **My Account** is open in the foreground. It pauses in the background and checks immediately on return. Closing the drawer or confirming activation or scheduled coverage ends the faster checks. Normal two-minute foreground refreshes continue. When access updates, the app reloads visible payment history or fetches it next time you open Payments. Open **My Account** or pull down at the top of any account tab to check immediately.
- Closing the drawer during a pending sign-in preserves the selected gateway while approval is pending. Cancel sign-in to stop that request. Closing during checkout or signing out cancels the pending connection. A new connection request is valid for up to ten minutes in memory. After a restart or a longer checkout, press **Connect** again. A purchase made through My Account alone never requests a tunnel.
- A card subscription can be scheduled to follow a trial or voucher with more than 49 hours left. With less time remaining, checkout can charge immediately. Check the first billing date before paying. Store terms and the checkout confirmation govern when billing starts. Verified prepaid USDC and voucher terms can extend the trial. A voucher does not cancel a recurring plan.
- Manage or cancel with the original store or use **Manage card subscription** as a direct guest or **Manage FortisNet account** after linking. Check the access end date after cancellation. For failed renewals, update the payment method. The app displays account status while open. There are no new background marketing notifications.
- If access has ended, a new lease requires renewed coverage. Inspect the tunnel status before browsing. A blocked tunnel can prevent payment pages from loading. Disconnecting can restore ordinary, unprotected routing depending on the OS kill-switch settings. You can also renew on another device.

### Device certificate renewal

Your subscription and device certificate have separate lifetimes. Keep your
existing device key. Renewing a certificate does not charge you or consume
another device slot.

For account-managed certificates, the foreground app checks the signed renewal
time during account updates, at most once every ten minutes per session when the
server advertises support. The connected tunnel handles its own renewal. An app
that was closed or offline can still renew on its next connection with active
access and the same registered key. The account service must be reachable.
Direct product JWT credentials use their separate renewal path.

If renewal is interrupted, retry activation. A missing or retired device key
requires recovery. Buying another subscription cannot replace a lost key.

### Renewal and expiry

```mermaid
flowchart TD
    A[Provider event or payment status check] --> B[Verify provider record and resolve current owner]
    B --> C{Result}
    C -->|Successful renewal| D[Record the verified period once]
    C -->|Cancellation| E[Keep any remaining paid term]
    C -->|Payment problem| F[Check grace deadline and update payment method]
    C -->|Refund or reversal| G[Recheck the affected purchase]
    D --> H{Any valid coverage left?}
    E --> H
    F --> H
    G --> H
    H -->|Yes| I[Show current deadline and allow eligible credential renewal]
    H -->|No| J[No new VPN authorization]
    J --> K[Renew or restore existing coverage]
```

A cancelled renewal and an expired plan are different states. Cancellation normally leaves an existing paid period usable until its deadline. A refund can change that deadline. A failed payment can leave temporary grace coverage. **Payments** shows the events. **Subscriptions** shows what is usable now. After a lapse, the app must obtain valid connection permission again. [Credential renewal](app-navigation.md#device-profile-and-renewal-shortcuts) does not charge the customer.

## Developer handoff

Start with [account state](../lib/account.dart), [guest actions](../lib/guest_access.dart), [plan interpretation](../lib/account_plan.dart) and the [native connection flow](connection-flow.md). In a sibling account-page checkout, read `docs/purchases.md` for the purchase-to-gateway diagram and ownership transitions, then `docs/vpn-trials.md` for the signed activation sequence. Keep claims about fixtures separate from [device and provider qualification](customer-journey-qualification.md#device-owned-purchase-and-optional-linking).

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

## Mobile store qualification

Both stores use the application ID `io.fortisnet.vpn` and the products
`io.fortisnet.vpn.monthly`, optional `io.fortisnet.vpn.quarterly` and `io.fortisnet.vpn.yearly`. Only configured products returned by the store appear. Compare a longer term with the same currency monthly offer and round the saving to a whole percentage. Without a comparable monthly offer, show only the price and term. The free
72-hour trial belongs to the eligible profile. It never starts a
recurring store purchase. Before buying, review the first charge date
in the store. A store subscription can overlap remaining free access.

1. The app reads `storeProducts.apple` or `storeProducts.play` from
   the authenticated plan. It queries the platform for the matching
   products. Only the store supplies the localized price.
2. The app sends the guest or personal profile UUID through the purchase
   parameter. Apple returns it as the [app account token](https://developer.apple.com/documentation/storekit/product/purchaseoption/appaccounttoken(_:)).
   Google returns the obfuscated account identifier. An identifier by
   itself cannot authorize access.
3. A purchased or restored event queues the signed Apple transaction or
   Google purchase token in memory. An unrelated product, pending payment,
   cancellation or empty receipt cannot unlock VPN access. Each distinct
   receipt is processed independently. Do not copy receipts into logs.
4. The account service verifies the provider response, environment, SKU,
   owner, expiry and latest status. After the database commit the server
   acknowledges Google. Flutter finishes the Apple transaction only after
   successful verification. A failed delivery stays queued for retry.
   Use **Restore purchases** with the original profile or its linked owner after a restart.
5. The app refreshes server coverage. Only a verified entitlement allows
   device admission. For [Google replacements](https://developer.android.com/google/play/billing/security),
   the account service retires the previous token once the replacement
   is active. Replaying the old token cannot reinstate its coverage.

### Evidence and remaining tests

| Layer | Local check | Remaining gate |
|---|---|---|
| Flutter | `flutter test test/store_purchases_test.dart` checks product filtering, duplicate delivery, interrupted verification, retry and session changes | Signed store builds and a real restore on a second device |
| iOS | Run RunnerTests on an iOS simulator. The StoreKit fixture is bundled only with RunnerTests. It exercises both periods, UUID propagation, renewal, expiry and refund. Fixture prices are examples | [Apple sandbox](https://developer.apple.com/documentation/storekit/testing-in-app-purchases-with-sandbox) transaction verification and Notifications V2 |
| Android | Flutter tests check receipt delivery. Account tests exercise simulated Play responses | [Play license testing](https://developer.android.com/google/play/billing/test) with an internal-track build, pending payments, plan replacement and authenticated Pub/Sub delivery |
| Account | Run `npm run build` and `npm test` in account-page. Disposable PostgreSQL tests cover ownership, grace, hold, withdrawal, stale notifications and acknowledgement retry | Provision an isolated verifier with genuine provider credentials and separate test storage |

In the isolated environment, check each plan on a fresh account and an
expired account. Verify one initial charge, the receipt, access through
the intended gateway, restore, renewal, cancellation through the paid
period, failed renewal, refund and eventual loss of access. Repeat with
another FortisNet account and verify that it cannot claim the purchase.
Use a fixture with no other active subscription when testing withdrawal.
Keep the live portal and London credentials out of these tests.

## Renewals, refunds and account recovery

The store renews the purchase. The app can be closed. The account service
verifies the callback and recalculates VPN access. In **My Account**, recent
store updates show when the server received a renewal, refund, partial refund
or refund reversal. Refresh manually or return to the app. While in the foreground
the normal account sync runs every two minutes. These are in-app updates.
Push and email are optional and disabled by default. An old payment refund can
coexist with a valid newer plan. Use the access deadline to decide whether to connect.

- **Recovery settings** opens FortisNet Account. Verify a passkey and save
  the single-use recovery code offline. A new code replaces the previous one.
- **Recover account** on the sign-in screen opens the browser. For paid profiles,
  first choose **Approve account recovery** on an enrolled device. Enter the
  five-minute approval and your saved code on the recovery page. Create a replacement passkey.
  If all devices and passkeys are gone, use the manual review option described above. Return to the app, sign in again
  and approve the device. Other devices must also be reapproved. The original
  trial and paid coverage are preserved. Generate a replacement recovery code.
- **Delete FortisNet account** opens a confirmation section in the browser.
  Check the account ID, cancel recurring billing first and save any receipts
  you need. Deletion covers every FortisNet service. Type DELETE and verify
  your passkey. Opening the link alone changes nothing. Account deletion
  does not request a refund or cancel an Apple or Google subscription.

The recovery link carries only the screen name. A guest can generate a code in Flutter. The portal accepts the full code during recovery. After a reset or deletion, an authenticated request
with an old session returns 401. The app clears the account view on that
response. A temporary network error keeps the last known state marked stale.

## Optional device alerts

With a configured account service, open **My Account → Settings → Enable subscription alerts**.
The OS permission prompt appears only after this action. Push uses a generic
message. Open the app to read the verified account history. Denial and token
failures leave VPN access unchanged. Disabling alerts removes the server
destination. Sign-out also removes it. Re-enable after a new sign-in.
The app refreshes an enrolled token on return to the foreground. An update
while the app is closed can delay alerts until the next foreground sync.

Apple builds use APNs on iOS and macOS. Enable Push Notifications for the app
ID and renew provisioning profiles. Verify the signed archive's APS entitlement
matches the server environment. Keep this capability off the tunnel extension.
For Android, provision Firebase for the application ID and supply generated
Android resources for the chosen build variant, including `google_app_id`,
`gcm_defaultSenderId`, `google_api_key` and `project_id`. FCM auto-init
is disabled. No project credentials are bundled by this change.

To enable email, open **Manage FortisNet account → Subscription email alerts**.
Enter an address and confirm the code in that browser session. Device alerts
and email can be disabled independently. Local tests simulate approval and
delivery. Physical-device permission, lock-screen, offline, token rotation,
and actual mailbox delivery still require a separate qualification run.
