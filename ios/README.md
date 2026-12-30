# FortisNet VPN on iOS

This is an operator-provisioned development client. For a managed profile, get a private app invitation from your authenticated operator. Select **My Account → Settings → Manual device setup → Open setup**, paste the invitation and choose **Enroll this device**. The app sends the invitation challenge and signed proof to the fixed enrollment host, verifies the signed response locally and saves it to Keychain. The operator must first deploy the [mobile enrollment service](../../node-os/docs/fortiswire-mobile-enrollment.md). Deployment is outstanding.

Managed profiles renew automatically at the first tunnel startup or session refresh after the signed renewal time. A fresh certificate preserves the original VPN configuration identifier and requires the same key, issuer, gateway, server certificate, slot and address policy. Expect a short reconnect. A device left offline past expiry requires a new invitation. Manual profiles do not renew automatically.

A signed physical device and an authorized FortisWire test gateway are required for a system VPN test. The simulator covers app packaging and policy. The macOS loopback harness exercises the native client and gateway without changing host routing.

## App Store encryption declaration

The PacketTunnel extension links OpenSSL and libaegis. Include the FortisWire
AEGIS-128L integration in the export review. The host app declares
`ITSAppUsesNonExemptEncryption` as false, matching the wallet. Confirm that
the VPN qualifies for this exemption before uploading a build.

In App Store Connect, open FortisNet VPN → App Information → App Encryption
Documentation. Complete [Apple's review](https://developer.apple.com/help/app-store-connect/manage-app-information/determine-and-upload-app-encryption-documentation/)
for the actual algorithms and distribution territories. If the VPN is
non-exempt, set the Boolean to true in `Runner/Info.plist` and include any
Apple-issued code as the string `ITSEncryptionExportComplianceCode`.
Recheck the declaration when algorithms or distribution territories change.

## Build

Use Apple Silicon with the iOS SDK, Flutter, Python 3, OpenSSL 3 and the sibling `node` and `node-os` checkouts. From the Flutter project root run the following.

```sh
flutter pub get
sh tool/build-ios-wire.sh
flutter build ios --debug --no-codesign
```

The build script checks the sibling Node archive against its pinned SHA-256 and builds static OpenSSL 4.1.1 for ARM64 iPhone and ARM64 simulator. Rebuild after `flutter clean`. Only the packet extension links these libraries. Include the OpenSSL license and third-party notices in any distribution.

Open `ios/Runner.xcworkspace`. Both targets use iOS 15 or later, team `C7Z98WBK8H`, the packet tunnel Network Extension capability and Keychain Sharing. The native tests target iOS 17 or later.

| Target | Identifier | Role |
|---|---|---|
| Runner | `io.fortisnet.vpn` | Flutter UI, enrollment, system configuration and connection control |
| PacketTunnel | `io.fortisnet.vpn.PacketTunnel` | Device signing, DTLS, route installation and packet processing |

Use profiles authorizing both capabilities on both targets, with shared access group `C7Z98WBK8H.io.fortisnet.vpn.wire`. This assumes the supplied App ID prefix equals the Team ID. The group is a Keychain access group. No shared file container is required. An unsigned build cannot verify provisioning.

## Enroll one test phone

Use a dedicated test issuer. The initial invitation is a trust anchor. Authenticate the operator and transfer it over a trusted channel. Anyone who can replace that invitation can nominate a different gateway. Never accept an invitation from an unknown source. Only use this workflow with disposable test data.

1. In a fresh private directory with permissions 0700, prepare `ca.key`, `ca.pem`, `server.key` and `server.pem` using the sibling Node fixture `sh /absolute/path/to/fortiswire/vpn/tests/credentials.sh`. Use a fresh fixture with an explicit serverAuth extended key usage and the server.test DNS identity. The operator checks these before issuance. The fixture also creates unrelated test keys. Keep these on the operator host. Never send a private key to the phone. Use absolute paths for the following commands.
2. Run `python3 /absolute/path/to/vpn/tool/ios-enroll.py invite`. Privately transfer the contents of `invite.json` to the phone. Under **My Account → Settings → Manual device setup → Open setup**, paste the invitation and tap **Create proof**. Save the resulting JSON as `proof.json` in that issuer directory. The proof contains a public key and signature. It does not contain a private key.
3. Run `python3 /absolute/path/to/vpn/tool/ios-enroll.py issue --gateway GATEWAY_IPV4` with the literal address of the approved test server. Add `--dual` only for a gateway configured for the dual ALPN profile. The Node OS issuer consumes the challenge and issues a one-day client certificate. A failed attempt or renewal needs a fresh issuance directory and challenge.
4. The authorized gateway needs `server.pem`, `server.key`, `ca.pem` and the resulting `client-1.pem` as the exact client pin. Keep the CA private key offline. The test gateway must be configured for the phone's authorized outer address, UDP port 41202 and matching forwarding policy. This script does not deploy a server or change its firewall. Do not replace an existing device pin without coordinating the switch.
5. Paste `profile.json` into the app and choose **Install profile**. Select **Connect** and approve the iOS VPN prompt. Only the app's own extension is managed. **Disconnect** explicitly relinquishes the routes. Installing a new profile requires disconnecting first.

There is no public enrollment endpoint or account authorization in this workflow. The operator approves each issuance. The proof is compatible with the Android challenge verifier. The signed profile includes the challenge, gateway, slot, address-family policy and certificate chain. The app verifies the signed bytes, CA key, certificate trust and device public key before saving. A valid profile consumes the pending invitation. The signing key is reused for renewal. The [managed issuer](../../node-os/docs/fortiswire-managed-gateway.md) in the sibling Node OS checkout accepts the same proof and sends the gateway a certificate grant. This operator flow currently issues IPv4-only profiles. Account recovery and deployment remain outstanding.

### Remove or replace a device key

Disconnect first. Under **My Account → Settings → Manual device setup → Open setup**, select **Forget this device** and confirm. The app removes only its own packet tunnel configuration. After iOS confirms removal, the app deletes the current profile, pending invitation and tagged signing key. If cleanup fails, unlock the phone and retry. The next enrollment creates a fresh key. Backgrounding the app clears the pasted enrollment input and proof and invalidates any open removal confirmation.

Before local deletion, select **Check iOS VPN status** while disconnected, then **Show device ID for revocation**. The app verifies the installed profile and shows its slot and SHA-256 certificate fingerprint. This is the identifier the operator needs to revoke the device remotely. Backgrounding clears the display. If the phone is lost or the profile has expired, the operator needs the account inventory. Local deletion cannot revoke a gateway pin. Confirm that the old device can no longer connect before relying on the replacement. A device test must also check that the new public key differs, unrelated VPN profiles remain intact, and the replacement cannot use the old signed profile.

## Tunnel lifecycle

[Identity](Shared/Identity.swift) requests a permanent Secure Enclave P-256 signing key. Failure to access the key stops enrollment. There is no software fallback in the application. The access group is available after first unlock on the current device. Only public certificates are materialized in a temporary extension directory for OpenSSL. The extension checks the profile digest and endpoint against the saved system configuration on every attempt.

[TunnelManager](Runner/TunnelManager.swift) uses [NETunnelProviderManager](https://developer.apple.com/documentation/networkextension/netunnelprovidermanager) to save, reload, start and stop the VPN. The system configuration contains the gateway and a profile digest. Flutter receives status and public enrollment data. A connected system status alone cannot establish internet reachability.

[PacketTunnelProvider](PacketTunnel/PacketTunnelProvider.swift) runs [Wire.cpp](PacketTunnel/Wire.cpp) on a background thread. The shared C++ worker negotiates managed DTLS 1.3 over a connected UDP socket. The [OpenSSL adapter](../native/platform_key.hpp) delegates ECDSA signatures to the Apple key. The existing worker selects AES-128-GCM or ChaCha20-Poly1305 according to device policy. Multipath TCP is unused. The engine checks the chain, name, exact gateway pin, ALPN and lease. The extension checks the authenticated slot against the signed profile and waits for the worker's ready message before installing routes.

The extension requests both default routes, MTU 1420, all-domain DNS via 1.1.1.1 and full network inclusion. IPv4 uses a per-slot /32. IPv6 uses a per-slot /128. IPv4-only sessions capture and discard IPv6. The dual-stack path requires matching server support. Apple controls system exceptions. No universal leak protection is claimed. The [packet flow](https://developer.apple.com/documentation/networkextension/nepackettunnelflow) exchanges individual IP datagrams with a bounded nonblocking socket pair. No private TUN descriptor API is used. Full queues can drop packets.

A previously ready tunnel keeps its routes through every failure. Only a stop request, a killed extension or a failure before the first authenticated session removes them. The decisions live in [TunnelPolicy](Shared/TunnelPolicy.swift) as plain values. The manager and the extension apply them.

**Retries.** Ordinary retry delays are 1, 2, 4 and 8 seconds. Scheduled renewal uses a 250 ms first retry. A scheduled retry waits while no path is usable and runs once when a path returns. When the retries run out on a network failure, forwarding stays paused with routes installed. A usable path that arrives later, or a wake on a usable path, starts one more round. Each round waits 2, 4, 8, 16 and then 30 seconds before its first attempt and then retries after 2, 4 and 8 seconds. A gateway can also fall silent while the network stays up. For that case a slow timer starts the same round about every 5 minutes, with up to 1 minute of jitter. The timer has a wide leeway and does not run during sleep, so it does not keep the device awake. A path change, a wake and the timer share one ticket, so rounds never stack and the wait is never shortened. A gateway that answers and refuses, and missing or invalid credentials, never retry on their own. The tunnel stays blocked until the user disconnects.

**Network changes.** The extension compares the interface name and its addresses, not only the interface type. A move from Wi-Fi to cellular, from cellular to Wi-Fi, or from one Wi-Fi network to another renews the session on the new network after a 350 ms debounce. The old session keeps forwarding until the new one is verified. Flapping inside the debounce renews at most once. Two networks that hand out the same address look identical. The worker then detects the dead session by itself.

**Sleep and wake.** Sleep changes nothing. Routes, the session and its sockets stay. Three seconds after a wake the extension checks whether the session still answers and renews it when it does not.

**On demand.** Connect saves one connect rule for all interfaces, so the system restarts the tunnel after a reboot or a killed extension. Disconnect turns on demand off first and then stops the tunnel. Otherwise the system would restart it at once. `setReconnect` stores the preference. It is on by default. A start requested by the system that fails is answered late, after 0, 1, 2, 5, 10 and then 30 seconds, so a failing start cannot spin. The app turns on demand off after a terminal start failure, or after it has watched three starts fail in a row. A stop from Settings does not turn on demand off.

**Reboot before first unlock.** The keychain cannot be read until the first unlock. The system may try to start the tunnel, and each start fails with code 6 without any network exchange. No routes are installed in that window. The tunnel comes up after the first unlock. The app checks the profile itself before it treats code 6 as terminal.

**Outside the tunnel on purpose.** `excludeAPNs`, `excludeCellularServices` and `excludeDeviceCommunication` are set to true explicitly, which matches the system defaults. Apple push, carrier services such as calls and messages, and development device links stay outside the tunnel. Forcing them inside breaks push delivery and carrier features. `excludeLocalNetworks` is false and `enforceRoutes` is false. The saved configuration must match every one of these values or Connect is refused. The tunnel's own outer UDP also travels outside.

**Start failure codes.** The `startFailure` channel call carries 1 lease failed, 2 handshake failed, 3 setup timeout, 4 network settings failed, 5 access rejected by the gateway and 6 credentials missing or invalid. Codes 5 and 6 are terminal. A refused lease still arrives as code 1, because the lease service does not yet mark a refusal.

**Protection state.** The `protection` channel call returns `<state> wanted:<0|1> onDemand:<0|1> reconnect:<0|1>`. The state is `absent` or `idle` when the user does not want protection, `ready` when the saved configuration matches, `disabled` when the configuration exists but is switched off, `removed` when it is gone and `altered` when a saved value differs. `status` keeps its earlier values. A paused tunnel reads `recovering`.

**Limits.** A killed extension and a system stop remove the routes until the restart. Traffic can leave outside the tunnel in that gap. This is not an always-on guarantee.

**Still to confirm on a signed device.** Restart after a kill and after a reboot, and the traffic seen between attempts. Whether the system accepts a start answer held for 30 seconds. That installing the tunnel does not look like a network change. How often a wake renews the session and what it costs in battery. Resume after a long outage on Wi-Fi and on cellular. Healing after a gateway outage on a stable network, and that the slow timer costs no measurable battery. On demand with the macOS system extension.

## Verification and release gates

- Run `sh tool/test-ios-wire.sh` on macOS. It creates a disposable software SecKey, verifies the real proof and profile, rejects changed data and exchanges full-MTU packets over localhost with default and ChaCha-only builds. It does not exercise the Secure Enclave.
- Run `flutter test test/ios_vpn_test.dart` and RunnerTests on the iPhone simulator. Tests cover packaging, slot and suite ordering, retries, stale reads, address families and route settings. [LifecycleTests](RunnerTests/LifecycleTests.swift) replay network drops, handovers, sleep, stops, kills and resumed outages against a model of the extension on a virtual clock. Run them with `sh tool/test-ios-isolated.sh`.
- On signed phones verify permission cancellation, both suites, exact exit address and gateway counters, DNS behavior, blocked IPv6 on IPv4-only profiles, IPv6 forwarding on dual profiles, Wi-Fi and cellular transitions, screen lock, planned renewal, suspension, retry exhaustion and cleanup. A change in the phone's public IP can require a new gateway allowlist entry. Verify independently from another app.
- Before submission, review [App Review Guideline 5.4](https://developer.apple.com/app-store/review/guidelines/#vpn-apps), organization enrollment, privacy commitments, data practices and relevant licensing. The operator test UI is not a commercial onboarding flow.

### Guest registration in a TestFlight build

Dart finds `fortis_device_bind_v1` by name when creating a fresh device identity.
The linker can include this function and the archive step can still remove
its public name. Runner uses `STRIP_STYLE = non-global` to keep runtime lookup
working. A saved binding skips creation, so a returning tester may never see
a broken package. Test a new identity on a dedicated device and an upgrade
with an existing identity. Leave customer keychain data intact.

Run both checks before uploading. The simulator test calls the native
function with a temporary key. CI separately checks an unsigned device
archive because a debug simulator never exercises distribution stripping.

```sh
sh tool/check-ios-binding.sh build/ios/archive/Runner.xcarchive
sh tool/check-ios-binding.sh path/to/exported.ipa
```

In Settings → Logs, select a finished entry to see its request and response.
For a new phone expect accountProof, read/create/save device binding,
POST /v1/vpn/device/begin, accountProof, POST /v1/vpn/device/finish and
Save guest session. A successful HTTP exchange can still be followed by a
registration failure if the reply fails validation. If creation fails before
begin, there is no registration HTTP response. Check the archive first if
the event says “native binding unavailable”.

The log records field names, byte counts, HTTP status, duration and selected
outcomes. For example, “challenge present, policy signed” means that the
server returned a challenge string. It does not expose the challenge or
confirm that its format passed validation. Unknown error text, raw JSON,
proofs, device identities, sessions and authorization headers stay out of
the display and export.

### Managed device key regression test

On Apple Silicon, after building the macOS wire libraries, run `FW_MANAGED_PREFIX="$PWD/build/macos-wire/arm64" sh tool/test-platform-key.sh` from the app root. This exercises the shared signing bridge with the managed DTLS libraries and temporary identities. A physical device is still needed to verify the OS key store and VPN permissions.
