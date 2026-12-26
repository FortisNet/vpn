[![FortisNet](assets/fortisnet-lockup-black.svg)](https://fortisnet.io)

> *People and AI agents will work across borders, services and networks.
> They need a shared foundation for identity, resources, value and
> verifiable results. FortisNet is building toward that foundation.*

# FortisNet VPN

[Dashboard guide](#using-the-dashboard) · [Troubleshooting](#troubleshooting) · [Customer flow diagrams](docs/subscription-journey.md#choose-your-next-step) · [Start a free trial](#from-first-launch-to-a-paid-plan) · [Device and account IDs](#how-a-device-belongs-to-an-account) · [Subscription guide](docs/subscription-journey.md) · [Production acceptance checklist](docs/subscription-journey.md#production-acceptance-checklist)

**Eligible devices can try Fortis VPN for 72 hours without a card or a personal FortisNet account.** Where purchases are enabled, you can subscribe on the device and link an account later for recovery and additional devices.

**A high-performance VPN built for AI agents and humans.**

FortisNet VPN connects a device or an application to a gateway you choose.
[FortisWire](https://github.com/FortisNet/fortiswire/blob/main/docs/FortisWire.md)
authenticates both ends and encrypts the traffic between them.
[FortisNet Node OS](https://github.com/FortisNet/node-os) hosts the gateway.

[![Stage](https://img.shields.io/badge/stage-development-007D89)](#what-you-can-try-today)
[![Protocol](https://img.shields.io/badge/protocol-FortisWire_v1-1169A2)](#how-fortiswire-works)
[![Client](https://img.shields.io/badge/client-Flutter-02569B)](lib/main.dart)

![FortisNet VPN. A cyan fibre link runs behind a black marble shield and a glowing lock.](assets/social-preview.jpg)

## Using the dashboard

**For a quick start**, open the app, choose **Quick Connect** (or the free trial if offered), approve the system VPN prompt and wait for **You are protected**. Use **Disconnect** to stop routing through the VPN. On macOS, closing the window can leave the tunnel running. Check the tray or System Settings → VPN if you are unsure.

### Choosing a gateway

| Action | What happens |
| --- | --- |
| Open the app while disconnected | Countries start collapsed. The directory can show saved locations while it refreshes. No country, server or globe marker is selected, even with a single available gateway. |
| Choose **Quick Connect** | The app checks which gateways this device may use. It ranks available candidates using recent health and capacity information. One eligible server needs no comparison. |
| Click a country name | Connect to an eligible gateway in that country. On desktop, hovering reveals **Connect**. The arrow opens or closes the list separately. |
| Click a city row | Request that exact gateway. Use the IP to distinguish servers in the same city. A stale entry needs a fresh check. |
| Select a globe marker | Reveal the city in the list. A number on the dot counts gateways in that city. On a phone, the next Connect action can offer that city. Browsing alone never starts a tunnel. |
| Choose **Switch** | Ask the native client to prepare another compatible gateway in the same location. The incumbent keeps carrying traffic while the candidate is checked. |

Search by country, city or IP. On desktop, widen the window or use the arrow near your public IP to reveal **The Globe**. Drag to rotate, use **+** and **−** to zoom and use the target control to reset the view. The directory can list a city without a globe marker when its coordinates are unknown.

A second flag such as **🇫🇷 France 🇪🇺** marks [European Union membership](https://european-union.europa.eu/principles-countries-history/eu-countries_en). It never expands the connection request to other countries. **Saved** means the app has an address from an earlier listing. That address alone cannot grant access. Refresh manually from the cog menu if necessary.

### Reading the connection status

The progress panel identifies the proposed gateway during availability checks, device authorization, the FortisWire handshake and exit verification. A gateway accepting the device proves that the tunnel authenticated. To show protection, the managed app also checks that the public IP observed over HTTPS matches that gateway and completes any required trial confirmation.

| Status | What to do |
| --- | --- |
| **VPN disconnected** | The app has no active VPN connection. The displayed public IP normally belongs to your current network. |
| **FortisWire handshake** or **Checking the exit** | Wait for the current attempt. Pressing Connect again is unnecessary. |
| **You are protected** | Check the public IP and the highlighted gateway. The country, node and marker follow the verified connection. Disconnect clears the highlight. |
| **Exit IP unverified** or an unexpected IP | The app cannot confirm the route. Avoid sensitive traffic, check **Logs** and disconnect if the mismatch persists. |
| **Reconnecting** | The managed tunnel is trying to recover. A different exit IP can interrupt existing calls or downloads. |

On the first connection, Apple installs the VPN routes after the worker authenticates. Traffic can still use ordinary routes during that first handshake. Android establishes its virtual interface early and holds or drops captured packets until admission. A planned switch can test the candidate through a separate encrypted path while the original exit is working. [First connection and handover](docs/gateway-handoff.md#first-connection-and-verified-exit) explains the difference.

On Android, terminating the VPN service can remove the tunnel. If traffic must stay blocked when the VPN stops, review Android’s **Always-on VPN** and **Block connections without VPN** options. Blocking can leave the device offline until a tunnel is available.

### Understanding the numbers

The live chart retains up to **one hour** in memory for the current gateway. Hover, press or drag to inspect a sample. Select a metric to chart it and select it again to return to download and upload. Changing gateways, disconnecting or resetting counters clears the live trend. The macOS tray shows the most recent minute. A dash means a reading is unavailable. Gaps are left blank.

| Reading | How to interpret it |
| --- | --- |
| **App CPU** | Process CPU time divided by elapsed time between samples. One fully used core is 100%. Multiple threads can exceed 100%. Apple readings include the packet tunnel process while connected. |
| **App Memory** | The memory attributed to the app by the OS, in MiB (1,048,576 bytes). Apple adds the active extension’s footprint. Android reads resident memory. A running dashboard uses resources even while disconnected. |
| **Node CPU** | Busy CPU time across all cores and workloads on the remote gateway. Idle and I/O wait time are excluded from busy time. A reading expires after 30 seconds. |
| **Connected clients** | Open the Node CPU information icon. Supporting gateways count live customer tunnel interfaces, including standbys and excluding the monitor. The count expires after 20 seconds. A device can hold a tunnel on two nodes. Free slots measure allocation capacity separately. |
| **Download / Upload** | Changes in tunnel byte counters per sample interval. Peak rates cover the most recent minute. Downloaded and uploaded totals use the native session counters, which can span a gateway switch. |
| **Packet loss / Network jitter** | Estimates from gateway heartbeats. Loss measures missing responses. Jitter measures variation in timing. These readings describe the tunnel path and can differ from an individual website’s performance. |
| **Connected at / Observed at** | Local time of session establishment when provided by the OS, or the first time the app observed an existing session. |

Hover over a reading for its definition. The visible dashboard normally requests only the active gateway’s health about every 15 seconds. The [signed health report](https://github.com/FortisNet/node/tree/main/service-registration) and directory must support client counts. An older gateway can show CPU with an unavailable count.

### Network statistics and local history

- **The network statistics** presents country and worldwide summaries of availability, CPU and slot utilization. Choose one hour, 12 hours, one day, seven days, 30 days, three months, one year or all history. The service samples every 15 minutes. Changing countries uses the downloaded summary. Missing samples cannot establish uptime.
- **My Client** shows the device ID, public key details when available and local usage. The seven-day history is on by default and uses up to 672 fifteen-minute buckets in the app cache. Turning it off in **Settings** clears the stored summaries. This is separate from the hourly chart. [Client history](lib/Service/client_history.dart) stores aggregate counters without destinations, keys or device IDs.

### Account, logs and help

Open the cog menu and choose **My VPN** for a device profile or **My Account** for a linked account. The drawer refreshes account data when opened. Pull down on a tab to refresh again.

| Tab | Use it to |
| --- | --- |
| **Subscriptions** | Check the coverage deadline, retry activation, review offers, redeem a voucher or link an account. |
| **Payments** | Check receipts and payment outcomes before trying a purchase again. Shared devices have limited access to billing information. |
| **Devices** | Identify this device, approve another installation or remove an old device. Removing a device can end its access. |
| **Settings** | Manage IP visibility and local history. Hiding an IP masks it on screen. It does not change routing. |

**Logs** keeps the latest 500 diagnostic events in memory. Select an event to inspect its time, operation, duration, result and available byte counts. Use **Save logs** to export a copy. The log omits raw request bodies, headers, addresses and credentials. Review any export before sharing it.

**Help Desk** opens a choice between [vpn.fortisnet.io](https://vpn.fortisnet.io/) and [support@fortisnet.io](mailto:support@fortisnet.io). The app never attaches logs automatically. Include the version and build number from the bottom of the cog menu, the platform, the time of the issue and the last visible connection step. Never send a private key, recovery code, sign-in link or voucher.

## From first launch to a paid plan

**Does opening the app turn on the VPN?** No. You choose when to connect and approve the system VPN prompt. You can browse locations first. If you already pay, use the profile that bought the plan. Sign in with your passkey if you linked it, or use **Restore purchases** on the original guest profile.

> **Development status.** This describes the implemented mobile flow when the service offers a device trial and the build allows purchases. Tester builds disable purchases. An ordinary developer build can show sign-in instead of the trial. A real phone completing the trial and a real store purchase together still need verification. See [local test results](docs/customer-journey-qualification.md).

```mermaid
flowchart TD
    A[Open FortisNet VPN] --> B{Have a plan?}
    B -->|Yes| C[Use or recover the original profile]
    B -->|No| D[Set up this device]
    D -->|Trial offered| E[Allow VPN setup and verify exit]
    E --> F[Confirmed receipt starts 72 hours]
    F --> G[Wait for gateway activation]
    G --> H[Use the free trial]
    H -->|Stop| I[Trial ends without a charge]
    H -->|Subscribe| J[View plans in My VPN]
    D -->|No trial| J
    J --> K[Store, direct checkout or voucher]
    K --> L{Coverage verified?}
    L -->|Pending| M[Check existing payment]
    M --> L
    L -->|Yes| N[Paid guest access]
    C --> O[Quick Connect and verify exit]
    N --> O
    N -.-> P[Optional account link]
    N -.-> Q[Optional device sharing]
```

The trial clock keeps running if gateway activation is delayed. Choose **Retry activation**. If you need to replace a phone, [recover the original plan](docs/subscription-journey.md#recovering-a-paid-guest-subscription) before starting a new purchase.

### Your first connection

1. **Tap Try 3 days free** on the main screen when offered. The app can select an available gateway automatically. You can also choose a location. The app creates a device key and registers a guest profile in the background. No email, password or personal passkey is needed at this stage.
2. **Allow VPN setup** when your phone asks. While setup is restricted, the tunnel allows only the service traffic needed to complete verification. Registration and the system permission prompt alone do not start the clock.
3. **Wait for Protected.** FortisNet starts the trial when it accepts the gateway’s signed confirmation. The gateway must then acknowledge activation before general traffic can flow. If activation stalls, use **Retry activation**. The clock keeps running. Reconnect first if the tunnel is down.
4. **Check the deadline** under **⚙ → My VPN → Subscriptions → Trial timeline**. A confirmation at 10:00 UTC on Monday gives access until 10:00 UTC on Thursday. Disconnecting, switching countries or restarting the app does not pause or reset the trial. You can reconnect during those 72 hours without creating a personal account.

### Connecting again

Press **Quick Connect**. If your credential has expired, the app checks your coverage and tries to restore access with your registered key. A missing CPU sample does not prevent a connection to an eligible gateway. A missing key requires **Recover access**. Buying another plan will not restore the old identity.

**Check payment** checks an outstanding order when the service supports it. If you started from the connection button, the app can continue the request after verified payment. Close My Account to cancel the pending connection. This does not cancel a purchase. A purchase started independently in My Account does not request a connection.

### Buying from the app

Go to **My Account → Subscriptions**. The macOS debug app uses web checkout by default. Even before sign-in, **Buy** previews current prices from the public VPN offer. Sign in or register a device to purchase. With a registered device or signed-in account, tap **Buy 1 month**, **Buy 3 months** or **Buy 12 months** directly in Subscriptions or the expiry dialog. Each button shows the current total and any discount. The browser opens account.fortisnet.io with that plan already selected for confirmation. **Voucher** stays in the bottom bar when enabled. A device profile offers **Sign in** to link an account. A linked account offers **Log out** with confirmation. Choosing a web plan does not authorize payment. After checkout opens, the foreground app checks for updated coverage every ten seconds while the account drawer stays open. Closing the drawer stops the faster checks. Reopen it to refresh immediately.

After access ends, tap the main subscription button or the expiry message to see your options. The message distinguishes a free trial from a subscription and shows the end date when available. Choose a store offer, open the account portal on supported direct builds, or use **Use voucher** when enabled. Opening the dialog never charges you.

| Billing period | Standard web total in USD | Saving compared with monthly billing |
|---|---:|---:|
| 1 month | $2.99 | — |
| 3 months | $8.07 | 10% |
| 12 months | $28.70 | 20% |

Card plans renew at the chosen interval. When the account page explicitly offers **Emulate Payment**, approval grants a prepaid subscription without a charge or automatic renewal. The app reads web offers from the account service. Apple and Google supply local prices and may offer different periods or savings. Check the final checkout terms before approving.

You can subscribe during the trial or after it expires. **The trial never converts to a paid plan automatically.** An early store purchase can overlap the remaining free time. To use all 72 hours before paying, wait until the deadline.

1. Open **⚙ → My VPN → Subscriptions** on the phone you registered. Choose an available billing period. You do not need a FortisNet passkey, email address or recovery code to pay through the store.
2. Check the price and renewal terms. Approve the purchase with your Apple or Google account. Wait for FortisNet to verify the transaction. If the payment is pending, check the existing order before trying again.
3. Check **Access until**. Tap **Quick Connect** if disconnected. Buying from Subscriptions alone does not start a tunnel. If you were charged but access is missing, use **Restore purchases** with the same store account and VPN profile.

**Which payment buttons appear?** The build and account service must both enable sales. A store build uses its store. An eligible direct build can open a hosted card checkout using your device signature. A Bitcoin invoice, where enabled, buys 30 prepaid days. Use **Voucher** to redeem a code. You can still set up a device and buy when trials are disabled if device registration is offered. Older services may require linking first.

**What if payment stalls?** Returning from checkout never grants access. Under **Subscriptions**, check the payment status or continue the open checkout. Only set aside a Bitcoin invoice if you have sent nothing. Never pay an old address afterwards. Under **Payments**, check the receipt and coverage. Store purchases can be restored to the original profile using the same store identity.

### Use another device without signing up

[Pairing and revocation diagram](docs/subscription-journey.md#share-access-without-a-personal-account)

1. On a fresh installation, before starting its own trial, choose **Pair with another device**. Leave the code on screen.
2. On the original paid installation choose **My VPN → Devices → Approve another device**. Enter the 12-character code or paste its QR link. Compare the code on both devices and approve with the device lock. The code expires after five minutes.
3. Finish pairing on the new device. It can connect using its own key. Only the original device can view payments, change sharing or recover the profile. The plan allows up to three approved keys including the original, subject to the plan limit.
4. To withdraw access, select **Remove shared device** on the owner. Existing credentials may work briefly while the gateway receives the update. Remove all shares before linking to a personal account, then approve those devices again under that account.


### Optional linking and recovery

[Transfer to a personal account](docs/subscription-journey.md#adding-this-installation-to-an-existing-account) · [Restore or replace a device](docs/subscription-journey.md#recovering-a-paid-guest-subscription) · [Renewal and refund decisions](docs/subscription-journey.md#renewal-and-expiry)

**Before you reinstall, erase the app or change phones**, open **⚙ → My VPN → Subscriptions → Link account for recovery and sharing**. Before purchase, the button reads **Link or create FortisNet account**. Open FortisNet sign-in on this phone or scan the QR code on another device. Create an account or use an existing passkey. Compare the pairing codes, approve within five minutes, then review the destination on the original phone and confirm **Link device**.

Your phone keeps its key. The paid plan moves to the personal account with its existing expiry. Sign in on a second device and approve its own key to share coverage. If you already have a paid account, link **before** buying. If both profiles already have paid coverage or open orders, resolve the overlap first. Linking does not cancel another subscription. Manage renewals in the original store, even after signing out or deleting the app.

**A store receipt alone cannot recover a lost guest profile.** If you postpone linking, save and confirm a recovery code under My VPN. On an empty replacement profile use **Move a paid plan here** with the code and a separate approval. This signs out the old devices and discards the replacement trial. Save a fresh code afterwards. Paid recovery with a code also requires an enrolled device or [manual review](docs/subscription-journey.md#recovering-a-paid-guest-subscription). Losing the only installation without a passkey or saved code can leave you paying for access you cannot recover.

## How a device belongs to an account

Open **My Client → Identity and public key** to inspect the ID registered to this device, copy the public key, and check whether the two match. The dates show separate limits for account access, credentials and gateway reservations when available. A matching key confirms the local fingerprint corresponds to the registration. Check the VPN status separately to confirm protection.

FortisNet gives the installation a guest profile behind the scenes. The **Device ID** identifies its signing key. The **Account ID** identifies the owner of access. The subscription belongs to that owner, so approving a second phone does not require buying a second plan.

```mermaid
flowchart TD
    subgraph Guest["Before linking"]
        D1["Phone key · Device ID A"] -->|registered to| G["Guest profile UUID G"]
        G --> T["Trial start and deadline"]
        G -->|verified coverage| P["Paid plan on this phone"]
    end
    subgraph Linked["After linking"]
        D2["Same phone · Device ID A"] -->|devices.owner| U["Personal account UUID U"]
        B["Second phone · Device ID B"] -->|approved separately| U
        U -->|owns| S["Verified VPN contract and expiry"]
        U -->|if eligible| R["Original trial deadline"]
        S --> V["Current VPN access"]
        R --> V
        V -->|device and quota checks| J["Short-lived permission for each device"]
    end
    G -->|passkey and device approval| U
    P -.->|same contract and expiry| S
    T -.->|only if U has no trial history| R
```

| Identifier | Example or format | Meaning |
|---|---|---|
| Device ID | `91a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f80` | 64 lowercase hexadecimal characters. SHA-256 of the device’s P-256 public key in DER SubjectPublicKeyInfo format. Replacing the key changes this ID. It is independent of the phone’s serial number and public IP. |
| VPN profile ID / Account ID | `8ee7c8de-0376-48bd-80b7-48dafac7e231` | An example UUID. The guest and destination accounts have distinct UUIDs. Linking changes the owner recorded for the device. |
| Store product ID | `io.fortisnet.vpn.monthly`, `io.fortisnet.vpn.quarterly` or `io.fortisnet.vpn.yearly` | The plan offered for sale. Many customers can buy the same product. The service verifies the provider’s purchase reference and account association before granting access. |

At checkout, the app sends the current profile UUID to the store. When you link, FortisNet keeps a record connecting the original guest UUID to the new owner. A renewal or refund carrying the old UUID still reaches the same plan. The guest session ends. Knowing that UUID cannot transfer the purchase.

On a guest profile, **My VPN → Devices → Advanced · Registration details** shows the Device ID and VPN profile ID. Keep identifiers private. You never need to type these IDs to connect or buy.

**Example with two phones.** Your personal account already has phone A. You try the VPN as a guest on phone B. When you approve the link, B appears alongside A if the account has room. Both can use the same paid coverage, each with its own key. The standard plan permits three simultaneous connections. If the account has no trial history, an active guest trial keeps its original deadline. If the account already has an active or expired trial, its own deadline wins and B loses any remaining guest trial. Review that warning before linking.

### Where developers can verify this

| Stage | Implementation |
|---|---|
| Free start and activation | [Mobile action](lib/mobile_dashboard.dart), [registration](lib/device_registration.dart), [account gate](lib/account.dart) and [gateway receipt](lib/trial_receipt.dart) |
| Registration and ownership | In the sibling account-page checkout, `src/device-first.ts` verifies possession through `proof()` in `src/store.ts`. The `link_vpn_device` transaction in `schema.sql` moves the device to the approved owner and applies the trial-history rule. |
| Purchase and renewal | [Plan buttons](lib/account_view.dart) and [receipt handling](lib/store_purchases.dart). Account service `src/vpn.ts` advertises `guestStorePurchase` and rechecks the device session, registry and store before guest checkout. Personal accounts keep the passkey requirement. `src/billing.ts` verifies provider records. `contracts` holds store coverage and the `service_access` view combines eligible coverage with trial access. |
| Connection | The gateway checks a short-lived permission bound to the device. Store receipts stay with the account service. See [the protocol flow](#3-complete-fortiswire-connection-flow). |

## One network for agents and people

An AI agent might call several APIs, download a model and send a result back
to its owner. A person might open a private dashboard from a hotel network.
Both need to know which gateway is carrying their traffic. The operator
needs a way to admit one device and suspend it without disrupting another.

| For | What FortisNet VPN is designed to do |
| --- | --- |
| **AI agents** | Give an isolated workload a controlled network route. The Linux lab lets an authorised local process start and stop a session without handling the gateway credentials. |
| **People** | Keep device signing keys under platform control and use the phone’s VPN settings to manage the connection. |
| **Node operators** | Verify each device and allocate a local route. Suspend one device while other authorised devices stay online. |

The tunnel protects the connection to the gateway. The operator can still
observe traffic destinations and timing. Use HTTPS for end-to-end protection
and choose a gateway operator you trust.

## How FortisWire works

**The account authorizes a device. The device and gateway establish the encryption keys together.** The account can issue a new VPN permission without knowing the keys that protect a single packet.

[Connection diagram](#3-complete-fortiswire-connection-flow) · [Symmetric keys](#5-when-and-how-is-the-symmetric-key-generated) · [AEGIS-128L](#6-how-fortiswire-generates-aegis-128l-encryption-keys) · [Rotation](#8-when-are-encryption-keys-rotated) · [Code and tests](#10-where-to-verify-the-flow)

### 1. Which connection profile am I using?

This walkthrough follows **local-v1**, the default direct profile for Android, iOS and macOS builds with a pinned gateway CA. It requires a compatible account publisher, a provisioned gateway CA and configured gateway groups. See [staging configuration](docs/connection-flow.md#direct-product-profile-for-staging).

The normal build keeps the [enrollment and lease flow](docs/connection-flow.md). That path can use a preassigned slot and gateway-specific credentials. The direct profile skips the VPN website’s `/api/enroll` and `/api/lease` calls. Both paths use FortisWire for transport. The desktop simulation leaves system routes unchanged.

### 2. What does each key do?

| Credential or key | Who controls it | What it proves or protects |
| --- | --- | --- |
| Account passkey | Account owner | Approves a revision of the device list |
| Device P-256 signing key | Android Keystore or Apple Secure Enclave | Proves the app controls the approved device key during pairing, binding and the tunnel handshake |
| Account publisher’s Ed25519 key | Isolated publisher | Signs the short-lived VPN permission, called a JSON Web Token or JWT |
| Client and gateway certificates | Each peer presents its own certificate | Bind public keys to identities authenticated during the handshake |
| Ephemeral key pair | Each endpoint creates a fresh pair for the handshake | Lets both sides compute a shared secret locally |
| Symmetric traffic keys | Device and selected gateway | Encrypt and authenticate records in each direction |

The gateway needs a trusted issuer public key before accepting a JWT. Operators can provision the public keys directly or verify a signed key bundle under an offline authority root. The client separately checks the gateway certificate against its configured trust anchor and selected certificate pin.

### 3. Complete FortisWire connection flow

```mermaid
sequenceDiagram
    actor Owner
    participant App as Flutter and native tunnel
    participant Account as Account and publisher
    participant Directory as VPN catalogue
    participant A as Active gateway
    participant B as Standby gateway
    participant Site as Internet destination
    App->>Directory: Load locations and availability
    alt Eligible guest starting a device trial
        App->>App: Create or reuse device signing key
        App->>Account: Register public key, signed challenge and eligibility evidence
        Account-->>App: Device-bound guest session
    else First personal sign-in on this device
        App->>App: Create or reuse device signing key
        App->>Account: Request pairing with device public key
        Owner->>Account: Approve device list with passkey
        App->>Account: Redeem pairing with secret and device signature
        Account-->>App: Device-bound account session
    end
    Owner->>App: Select a location and connect
    App->>Directory: Fetch selected gateway certificate group
    App->>Account: Request one-time challenge
    Account-->>App: Random challenge
    App->>Account: Send device public key, signed challenge and product VPN
    Account->>Account: Check session, device list, quota and setup or coverage
    Account-->>App: Client certificate and device-bound VPN JWT
    App->>A: Mutual DTLS handshake and fresh traffic keys
    App->>A: Present JWT inside encrypted control record
    A->>A: Verify proof and withdrawals, claim local adapter
    A-->>App: Confirm route permission
    App->>App: Activate OS packet path and DNS policy
    opt Restricted first connection
        App->>Account: Request challenge after verifying exit
        App->>A: Send challenge through tunnel
        A-->>App: Signed gateway receipt
        App->>Account: Submit receipt for confirmation
        Account-->>App: Trial deadline and separately issued activation
        App->>A: Present signed activation for this grant
        A-->>App: Acknowledge general forwarding
    end
    App->>A: Encrypted outbound traffic
    A->>Site: Forward traffic using gateway exit
    Site-->>A: Return traffic
    A-->>App: Encrypted reply
    opt Eligible standby available
        App->>B: Independent handshake and different traffic keys
        App->>B: Present same valid JWT on this protected channel
        B-->>App: Confirm independent route and probe health
    end
```

The diagram shows a fresh bind. A returning device can reuse a valid cached proof and previously pinned peers while the gateways have fresh withdrawal information. **Tunnel readiness and internet access are separate checks.** Verify DNS, an HTTPS request and the observed public exit IP before reporting a working internet connection.

### 4. How does the gateway recognize my device?

An eligible guest starts with a one-device registry signed by that device. For a personal account the owner approves the device list with a passkey. The account service orders revisions and enforces the plan limit. Each device keeps its own private key. Approving a laptop by QR code gives it its own permission without copying the phone’s signing key.

The direct gateway learns the device public key from its authenticated client certificate. It hashes the public key’s DER-encoded SubjectPublicKeyInfo with SHA-256. For hybrid devices this **gateway fingerprint** also includes the verified SQIsign-V binding immediately after the key, so it differs from the Device ID shown in the app. The gateway compares the fingerprint with the signed JWT and checks the issuer signature, service (`product.access` or `product.session`), audience, validity period, device limit and withdrawn proof IDs. The normal audience is `vpn`. A `vpn-setup` grant limits traffic until activation. A copied JWT alone cannot complete the handshake.

Only after these checks can the gateway grant a route. The JWT carries no gateway IP or slot. For example, the app can keep virtual slot 29 and address `192.0.2.30` while gateway A uses local slot 31 and gateway B uses local slot 29. A gateway with no free route can refuse admission. The standby consumes capacity on its own gateway and shares the same device allowance.

### 5. When and how is the symmetric key generated?

**During each fresh DTLS 1.2 handshake, before the app sends the JWT.** A symmetric key is a secret that one endpoint uses to encrypt and the other uses to decrypt. FortisWire uses separate keys for the two directions.

1. The peers negotiate the connection profile and exchange temporary public keys. Certificate signatures authenticate the handshake.
2. Each side combines its own temporary private key with the other side’s temporary public key using ephemeral elliptic-curve Diffie–Hellman (ECDHE). Both compute the same shared secret. The secret never travels over the network.
3. OpenSSL derives the DTLS master secret and traffic keys. Each side checks the handshake’s Finished message. For managed AEGIS, FortisWire also requires the Extended Master Secret extension and a full handshake without session reuse.
4. If both peers selected AEGIS-128L, they derive separate FortisWire record keys as described below. Otherwise the normal managed DTLS policy uses AES-128-GCM or ChaCha20-Poly1305.

The account session, passkey, device signature and JWT are never used as packet encryption keys. A new handshake with the same gateway and the same valid JWT still produces fresh traffic keys.

### 6. How FortisWire generates AEGIS-128L encryption keys

On compatible managed builds, the client offers AEGIS-128L through a private DTLS extension. The gateway needs a usable kernel gateway device to accept it. Both endpoints check hardware and backend support. The handshake authenticates the negotiated choice. AES hardware alone does not guarantee that AEGIS was selected.

After the handshake, both endpoints call OpenSSL’s `SSL_export_keying_material` with the same label, the negotiated FortisWire profile’s `offer(profile)` bytes as context, and an output length of 64 bytes. The managed label is `EXPORTER-FortisWire-Gateway-AEGIS-128L-v1`. Laboratory profiles use separate labels.

| Exported bytes, starting at zero | Meaning |
| --- | --- |
| 0–15 | Client-to-gateway 128-bit key |
| 16–31 | Client-to-gateway nonce template |
| 32–47 | Gateway-to-client 128-bit key |
| 48–63 | Gateway-to-client nonce template |

The client’s send key is the gateway’s receive key. The gateway’s send key is the client’s receive key. The two endpoints derive these bytes independently. The managed gateway transfers its keys to the kernel once and clears the userspace copies so only one component owns the record counters.

For the underlying standards see [ECDHE authentication](https://www.rfc-editor.org/rfc/rfc8422.html), [Extended Master Secret](https://www.rfc-editor.org/rfc/rfc7627.html) and [TLS exporters](https://www.rfc-editor.org/rfc/rfc5705.html). The exporter label, byte layout and record format are FortisWire-specific.

### 7. What happens to each packet?

Android supplies a VPN interface through `VpnService`. On Apple platforms the packet tunnel extension reads and writes `packetFlow`. The native worker frames outgoing packets, protects the records and sends them over UDP. At the gateway, the FortisWire driver can authenticate and decrypt the records while the daemon enforces access and routes traffic through the local TUN adapter. Replies follow the reverse path.

Each managed AEGIS record has a five-byte authenticated header, encrypted payload and 16-byte authentication tag. The header contains marker `0xe1` and a four-byte sequence number in network byte order. The sender retains the first 12 bytes of the direction’s nonce template and replaces its final four bytes with that sequence number. This gives each record a distinct nonce under that key.

The receiver rejects invalid tags and duplicate or overly old records. The native AEGIS receiver tracks a 64-record replay window and advances it only after successful authentication. The tunnel ends at the gateway. HTTPS still protects application data between the app and the destination.

### 8. When are encryption keys rotated?

The managed mobile worker requests a fresh handshake at the **first** applicable threshold. A busy connection can rotate much earlier than a quiet one.

| Trigger | Action |
| --- | --- |
| Default profile, 210 seconds of session age | Request replacement keys with 30 seconds left before the four-minute point-session deadline |
| Negotiated adaptive profile | Renew at 900 seconds below 25% of the record budget, 660 seconds from 25%, or 420 seconds from 50%. Subtract 0–30 seconds per association. The hard deadline is 20 minutes |
| Adaptive proof nearing expiry | Aim to renew 45 seconds before expiry with a minimum scheduled age of 30 seconds. An expired proof cannot authorize traffic |
| 65,536 or fewer writes remaining out of 1,048,576 | Start renewal before the send budget runs out |
| 983,040 received records | Start renewal because the peer may be approaching its send limit. Loss makes this count a lower bound |
| New connection or new standby | Perform an independent handshake with fresh keys |
| Session expires or the record budget is exhausted | Stop using the old keys. A valid replacement is required to continue |

These counters include control traffic. One record need not equal one user IP packet. The thresholds come from the managed point worker. The default lower-level endpoint has a five-minute ceiling. The [adaptive policy](https://github.com/FortisNet/fortiswire/blob/main/docs/adaptive-renewal.md) requires both peers to negotiate support.

**Identity lasts longer.** The updated direct issuer gives each new client certificate ten days of validity. The native P-256 key persists until replacement or removal. With default direct hybrid enrollment the owner also approves a SQIsign-V signature binding that public key to the device. The gateway verifies the binding and checks live possession of P-256. See [build and recovery steps](docs/connection-flow.md#hybrid-enrollment-and-adaptive-renewal).

**Access renewal runs separately.** The legacy direct JWT lasts at most 15 minutes. The default direct VPN session JWT lasts at most one hour. Both end earlier if the subscription or account session expires. The native service tries to renew with 255–285 seconds remaining, spreading demand across devices, by signing the current proof ID. Renewal supplies credentials for subsequent handshakes. It does not change the current connection’s traffic keys in place.

The publisher targets a 20-second withdrawal cadence. A gateway requires a signed checkpoint younger than 65 seconds for direct access. A stale checkpoint, a withdrawn proof or lost peer acknowledgements can end a session before its normal rotation time.

### 9. What happens during a switch or disconnect?

With overlap enabled, the native service can authenticate a replacement connection while the old one continues to carry traffic. Only one worker owns the OS packet stream at a time. A warm standby has already negotiated its own keys, so promotion can use that session immediately. The app never copies the old connection’s traffic key or sequence number to another gateway.

During a suspected outage, the app checks for new acknowledgements and inbound traffic while it verifies the spare. If the current gateway recovers, an automatic switch can be cancelled. After switching, the app starts rebuilding the standby after 250–650 ms. One early retry is available before it returns to 15-second retries. [Recovery measurements and limits](docs/gateway-handoff.md#standby-reconstruction-and-false-failover-tests) distinguish restored internet access from the time needed to prepare another spare.

A new public IP can interrupt existing TCP connections. If no safe path is available during recovery, the managed tunnel blocks traffic while it retries. An explicit disconnect stops the tunnel and releases its routes. The next connection performs another handshake.

### 10. Where to verify the flow

| Question for developers and AI agents | Source of truth |
| --- | --- |
| How does the app pair, choose peers and bind a device? | [Account flow](lib/account.dart) and [catalogue pins](lib/product_directory.dart) |
| How are owner approvals and JWTs checked? | [Account registry](https://github.com/FortisNet/account-page/blob/main/src/registry.ts), [product issuer](https://github.com/FortisNet/account-page/blob/main/src/product.ts) and [FortisAuth verifier](https://github.com/FortisNet/fortisauth/blob/main/include/fortisauth/product.hpp) |
| Which cipher was negotiated and how are keys derived? | [DTLS session](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/session.hpp), [cipher policy](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/cipher_policy.hpp) and [AEGIS records](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/aegis_lab.hpp) |
| Who authorizes the gateway route? | [Gateway association](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/gateway_association.hpp) and [dispatcher](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/shared_gateway.hpp) |
| Which timer triggered renewal? | [Point state](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_state.hpp), [worker](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/point_worker.hpp), [Android service](android/app/src/main/kotlin/io/fortisnet/vpn/FortisService.kt) and [Apple provider](ios/PacketTunnel/PacketTunnelProvider.swift) |
| How should I test a change? | [Change-to-test map](docs/connection-flow.md#how-to-verify-a-change), [development guide](DEVELOPMENT.md) and [release checklist](RELEASE.md) |

Cross-repository links point to `main`. For unreleased work, inspect the matching branches in the sibling checkouts. Record the build, platform, negotiated record cipher and failure stage. Keep pairing secrets, bearer tokens, JWTs, private keys and exported key material out of logs, screenshots and test reports.


[Protocol specification](https://github.com/FortisNet/fortiswire/blob/main/docs/protocol/specification.md) ·
[Threat model](https://github.com/FortisNet/fortiswire/blob/main/docs/security/threat-model.md) ·
[Mobile test results](https://github.com/FortisNet/fortiswire/blob/main/docs/benchmarks/mobile-dual/README.md)

## FortisNet Node OS and the Linux kernel

FortisNet Node OS is a Linux operating system designed to run nodes for
[FortisNet Blockchain](https://blockchain.fortisnet.io/). It handles node
installation, signed updates and recovery. An operator can run a FortisWire
gateway alongside node services.

## FortisWire in the Node OS kernel and as a standalone app

FortisNet Node OS builds the [FortisWire driver](https://github.com/FortisNet/node-os/tree/experiment/fortiswire-kernel/image/kernel/fortiswire) into its x86-64 Linux kernel by default. The driver requires AES hardware, passes an AEGIS-128L self-test before registration and processes one IPv4 UDP packet per record on a restricted local link. The standalone worker prefers AEGIS-128L on eligible peers and can group up to four packets under one tag.

Flutter’s Android and Apple clients negotiate kernel record protection by default with compatible managed gateways. The gateway kernel encrypts and authenticates UDP records and rejects replays. The client uses its native adapter. The gateway daemon still handles authentication, access policy and TUN. Older gateways continue to use DTLS. Installing the kernel does not establish a VPN or change a device's routes.

[Kernel integration](https://github.com/FortisNet/node-os/blob/experiment/fortiswire-kernel/docs/fortiswire-kernel-check.md) · [Gateway setup](https://github.com/FortisNet/node-os/blob/experiment/fortiswire-kernel/tools/fortiswire/README.md)

## ARM64 performance comparison

The Node OS research driver moves packet encryption and replay checks into Linux. Authentication stays in userspace. This build supports a restricted UDP test link. The app and release gateway do not use the driver.

On ARM64 Linux loopback, **kernel FortisWire delivered up to 39.5% higher burst throughput and approximately 45% lower median round-trip latency** than standalone FortisWire. The largest throughput gain came from 1,400-byte packets. The latency test sent one 64-byte packet out and one back.

| Median of three boots | Kernel FortisWire | Standalone FortisWire | Linux WireGuard | Kernel vs standalone FortisWire |
|---|---:|---:|---:|---:|
| Mixed bursts, Gbit/s | 3.018 | 2.497 | 1.624 | +20.9% |
| 64-byte bursts, Gbit/s | 0.372 | 0.348 | 0.182 | +6.8% |
| 1,400-byte bursts, Gbit/s | 6.092 | 4.368 | 3.881 | +39.5% |
| Mixed bursts, busy cores | 1.53 | 1.95 | 2.45 | -21.8% |
| Mixed bursts, cores per Gbit/s | 0.505 | 0.778 | 1.507 | -35.1% |
| 64-byte round trip, median µs | 39.46 | 71.58 | 70.38 | -44.9% |
| 64-byte round trip, p99 µs | 60.67 | 109.58 | 107.54 | -44.6% |
| Mixed bursts, p99 µs | 122.75 | 202.33 | 331.92 | -39.3% |
| 64-byte bursts, p99 µs | 131.29 | 113.42 | 362.00 | +15.8% |
| Mixed bursts, available RAM decrease, MiB | 12.08 | 5.85 | 3.69 | +106.6% |

The last column uses unrounded medians. On mixed traffic the kernel moved **20.9% more data per second with 21.8% fewer busy cores**. It avoids copying packets through the app’s TUN interface. Packet grouping also differs, so the test measures both changes together.

Two trade-offs matter. Guest available RAM fell by an extra 6.23 MiB during mixed bursts. For 64-byte bursts, the time to finish 99% of bursts (p99) rose by 15.8%.

The [36-boot comparison](https://github.com/FortisNet/fortiswire/tree/main/papers/matrix#native-arm64-three-way-comparison) used Linux 6.18.66 on an Apple M3 Max with hardware virtualisation. Each path carried the same traffic on guest loopback. Memory includes setup and the generator. Internet speeds and phone battery use remain unmeasured.

## Earlier userspace FortisWire with AEGIS-128L vs native WireGuard

On mixed 64-packet bursts, the experimental Linux worker delivered **2.65× the throughput** of kernel WireGuard. At a matched 100 Mb/s target, it used **67.6% less estimated CPU** in the packet train test. WireGuard had **8.29 MiB less container memory growth** during mixed bursts.

| Linux loopback measurement | FortisWire AEGIS-128L | Kernel WireGuard | FortisWire vs WireGuard |
| --- | ---: | ---: | ---: |
| Throughput, 64 mixed packets | 2.571 Gb/s | 0.970 Gb/s | 2.65× |
| Throughput, 16 mixed packets | 1.633 Gb/s | 0.635 Gb/s | 2.57× |
| Throughput, 64 × 64-byte packets | 0.408 Gb/s | 0.106 Gb/s | 3.87× |
| Throughput, 64 × 1,400-byte packets | 4.423 Gb/s | 2.182 Gb/s | 2.03× |
| p99 completion time, 64 mixed packets | 147.7 µs | 489.1 µs | 69.8% lower |
| Median round trip, 64-byte packets | 67.8 µs | 91.3 µs | 25.8% lower |
| Estimated busy cores, 64 mixed packets | 1.573 | 2.806 | 43.9% lower |
| Estimated busy cores, 100 Mb/s trains | 0.131 | 0.403 | 67.6% lower |
| Container memory growth, 64 mixed packets | 9.20 MiB | 0.91 MiB | 8.29 MiB more |

Comparisons use unrounded medians. Mixed 64-packet throughput ranged from 2.521 to 2.572 Gb/s for FortisWire and 0.692 to 0.977 Gb/s for WireGuard. Burst completion time covers delivery of the entire group. The separate round-trip test times one packet in each direction.

In the 100 Mb/s test, each trial delivered 98,304 packets in groups of 4,096 with a pacing wait after each group.

These are medians from three trials per workload on 15 December 2026
on one Apple M3 Max running an ARM64 LinuxKit 6.12.5 VM. Both paths used
a 1,420-byte inner MTU. Mixed packets ranged from 64 to 1,400 bytes.
CPU includes the generator, both endpoints and kernel work. The container
memory counter can miss shared kernel allocations. The previous run measured
9.03 MiB for FortisWire versus 9.20 MiB here. The ranges overlap, so the
smaller worker executable has no demonstrated RAM benefit.

The supervised Linux lab worker required AEGIS-128L data records after DTLS
authentication. It can batch several packets per record. The comparison
measures the complete forwarding paths and cannot isolate the cipher's
contribution. The managed app negotiates record protection as described above.
Phone, Mac and public internet speeds require separate tests.

[All seven workloads and methodology](https://github.com/FortisNet/node/blob/3c6df6e3ea6bc28f76af4a1ec0c22fe0cfa335fa/docs/benchmarks/aegis-memory/README.md) ·
[42 raw observations](https://github.com/FortisNet/node/blob/3c6df6e3ea6bc28f76af4a1ec0c22fe0cfa335fa/docs/benchmarks/aegis-memory/raw.csv)

## Connection and failover

[Follow a connection from the Flutter dashboard to the gateway](docs/connection-flow.md).
The guide includes sequence and state diagrams, the rules for choosing a
server, Android and Apple packet ownership, and tests for consecutive
failures. See the [London results](docs/gateway-handoff.md#consecutive-london-failures-17-december-2026)
for measured recovery times and limits.

## Troubleshooting

| Symptom | First check |
| --- | --- |
| My plan is active but my device certificate expired | Keep the device key. On supported managed profiles, the app can obtain a replacement using the existing key, a live account session and active coverage. It needs account and issuer connectivity. This does not use a second device slot. [Certificate renewal](docs/subscription-journey.md#device-certificate-renewal) |
| I lost the original device or key | Use the linked account, an approved device or the recovery method you set up. A new purchase cannot recreate the old private key. [Recovery options](docs/subscription-journey.md#recovering-a-paid-guest-subscription) |
| I paid but the app still shows expired access | Reopen the drawer, check the original profile and inspect the order status. Restore an eligible store purchase with the original store identity. Avoid paying twice. |
| The directory is empty or shows saved entries | Check connectivity and use the cog menu’s **Refresh**. A cached listing can survive a temporary outage. New connections still require authorization. |
| macOS starts the tunnel but admission fails | Check which signed extension macOS selected. A second installed copy can supply an older extension even when VS Code runs new Dart code. [Inspect installed extensions](DEVELOPMENT.md#when-the-lease-succeeds-but-london-rejects-admission) |
| The chart is blank or a count is unavailable | Wait for new samples and check the last health report. A missing measurement does not mean zero load. |

## What you can try today

**Development release.** Use disposable credentials and an isolated test
gateway. Physical-device qualification, production enrollment and
independent security review remain open.

| Platform | Current support |
| --- | --- |
| [Android](DEVELOPMENT.md#local-android-test-and-renewal) | The debug app routes traffic from a disposable emulator through a Node OS gateway. Tests cover HTTPS, suspension, recovery and session renewal. |
| [iOS](ios/README.md) | Native packet tunnel extension and operator enrollment. The unsigned build and simulator checks pass. Signed iPhone routing still needs verification. |
| [Linux](DEVELOPMENT.md#direct-linux-development-client) | The isolated client exercises real routing, DNS and HTTPS through the gateway. |
| [macOS](DEVELOPMENT.md#native-macos-vpn) | Signed development app with a native packet tunnel, interactive globe and restricted London IPv4 exit. The dashboard charts up to one hour of traffic. The menu bar shows the latest minute. Verify the signed extension and system routes on the target Mac. |
| [Desktop preview](DEVELOPMENT.md#offline-preview) | Explore the Flutter interface on macOS, Windows and Linux. The preview uses simulated connections and leaves system routes unchanged. |

### Developer map and local checks

Start with [app navigation](docs/app-navigation.md) for UI behavior, [the connection walkthrough](docs/connection-flow.md) for the native boundary and [the release checklist](RELEASE.md) for distribution. The Flutter app owns the interface. Native workers own the packet stream.

| Responsibility | Where to start |
| --- | --- |
| Decide what the user clicked | [macOS dashboard](lib/discovery_dashboard.dart), [phone layout](lib/mobile_dashboard.dart) and [tablet layout](lib/tablet_dashboard.dart) |
| Keep browsing, requested targets and verified connections separate | [Selection rules](lib/Service/gateway_selection.dart), [gateway ranking](lib/Service/node_load.dart) and [regional metadata](lib/Service/country_region.dart) |
| Explain a connection or a failed request | [Progress steps](lib/connection_progress.dart), [diagnostic events](lib/diagnostics.dart) and [request details](lib/log_drawer.dart) |
| Check billing, renewal or recovery | [Account drawer](lib/account_view.dart), [automatic access](lib/automatic_access.dart), [account API](https://github.com/FortisNet/account-page) and [Node OS issuer](https://github.com/FortisNet/node-os/tree/main/tools/fortiswire/service) |
| Trace a health reading | [Node OS receipt](https://github.com/FortisNet/node-os/tree/main/tools/fortiswire/discovery) → [Node registration](https://github.com/FortisNet/node/tree/main/service-registration) → [directory](https://github.com/FortisNet/vpn-page/tree/main/directory) → [footer](lib/app_stats_footer.dart) |
| Understand the charts | [Live metrics](lib/traffic_chart.dart), [interactive trend](lib/traffic_trend.dart) and [network and client statistics](lib/statistics_panel.dart) |

From the Flutter project root with dependencies installed, run the following local checks.

```sh
flutter analyze --no-pub
flutter test --no-pub
flutter test --no-pub --dart-define=FORTIS_GATEWAY_CA=fixture
```

On a Mac, the second run repeats the suite in direct product mode, which releases use, and adds the isolated renewal tests. On Linux the app never uses this mode. Never ship a build using that value. Widget tests exercise state transitions with controlled replies. They cannot prove routing, DNS behavior, physical-device battery use or a store purchase. Follow the [development guide](DEVELOPMENT.md) for platform prerequisites and isolated tunnel tests. Keep the sibling repositories at compatible revisions when rebuilding native code.

### VS Code hot reload on macOS

Open the `vpn` folder in VS Code and press **F5**, or click **Debug** above
`main()` in [lib/main.dart](lib/main.dart). The [launch configuration](.vscode/launch.json)
also makes the editor’s **Run** and **Debug** buttons use the
[custom launcher](tool/flutter-macos-debug) for this entry point. It sends
Dart updates through the Flutter VM service while keeping the macOS sandbox enabled.

If you started debugging before this change, disconnect the VPN, press
**Shift+F5** once and start again with **F5**. Closing the window alone
leaves the tray app running. For subsequent widget edits, use **Save and Hot Reload**.
Startup changes may need a hot restart. Swift and entitlement changes need a rebuild.
See [macOS debug reload](DEVELOPMENT.md#macos-debug-reload) for prerequisites
and parent-workspace setup.

### Offline preview

To explore the interface on macOS from this checkout, run

```sh
flutter pub get
sh tool/build-macos-wire.sh arm64 x86_64
tool/flutter-macos-debug run -d macos --dart-define=FORTISWIRE_PREVIEW=true
```

For a real test tunnel, follow the [development guide](DEVELOPMENT.md).
The [iOS guide](ios/README.md) covers signing, enrollment and native builds.

## Media

[VPN artwork](assets/fortiswire.png) · [README banner](assets/social-preview.jpg) ·
[Landscape social card](assets/social-landscape.jpg) · [Square social card](assets/social-square.jpg)

---

[FortisNet](https://fortisnet.io) · [Blockchain](https://blockchain.fortisnet.io/) ·
[XFN](https://token.fortisnet.io) · [Wallet](https://wallet.fortisnet.io)

## Shared account

See [FortisNet Account](docs/account.md) for opt-in sign-in, device activation and subscription tests.

For staged direct access see [signed device pairing and local gateway selection](docs/connection-flow.md#direct-product-profile-for-staging). The normal build keeps its existing enrollment flow.
