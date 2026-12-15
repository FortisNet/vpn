# FortisNet VPN on iOS

This is an operator-provisioned development client. For a managed profile, get a private app invitation from your authenticated operator. Select **Device enrollment**, paste the invitation and choose **Enroll this device**. The app sends the invitation challenge and signed proof to the fixed enrollment host, verifies the signed response locally and saves it to Keychain. The operator must first deploy the [mobile enrollment service](../../node-os/docs/fortiswire-mobile-enrollment.md). Deployment is outstanding.

Managed profiles renew automatically at the first tunnel startup or session refresh after the signed renewal time. A fresh certificate preserves the original VPN configuration identifier and requires the same key, issuer, gateway, server certificate, slot and address policy. Expect a short reconnect. A device left offline past expiry requires a new invitation. Manual profiles do not renew automatically.

A signed physical device and an authorized FortisWire test gateway are required for a system VPN test. The simulator covers app packaging and policy. The macOS loopback harness exercises the native client and gateway without changing host routing.

## Build

Use Apple Silicon with the iOS SDK, Flutter, Python 3, OpenSSL 3 and the sibling `node` and `node-os` checkouts. From the Flutter project root run the following.

```sh
flutter pub get
sh tool/build-ios-wire.sh
flutter build ios --debug --no-codesign
```

The build script checks the sibling Node archive against its pinned SHA-256 and builds static OpenSSL 3.5.10 for ARM64 iPhone and ARM64 simulator. Rebuild after `flutter clean`. Only the packet extension links these libraries. Include the OpenSSL license and third-party notices in any distribution.

Open `ios/Runner.xcworkspace`. Both targets use iOS 15 or later, team `C7Z98WBK8H`, the packet tunnel Network Extension capability and Keychain Sharing. The native tests target iOS 17 or later.

| Target | Identifier | Role |
|---|---|---|
| Runner | `io.fortisnet.vpn` | Flutter UI, enrollment, system configuration and connection control |
| PacketTunnel | `io.fortisnet.vpn.PacketTunnel` | Device signing, DTLS, route installation and packet processing |

Use profiles authorizing both capabilities on both targets, with shared access group `C7Z98WBK8H.io.fortisnet.vpn.wire`. This assumes the supplied App ID prefix equals the Team ID. The group is a Keychain access group. No shared file container is required. An unsigned build cannot verify provisioning.

## Enroll one test phone

Use a dedicated test issuer. The initial invitation is a trust anchor. Authenticate the operator and transfer it over a trusted channel. Anyone who can replace that invitation can nominate a different gateway. Never accept an invitation from an unknown source. Only use this workflow with disposable test data.

1. In a fresh private directory with permissions 0700, prepare `ca.key`, `ca.pem`, `server.key` and `server.pem` using the sibling Node fixture `sh /absolute/path/to/fortiswire/vpn/tests/credentials.sh`. Use a fresh fixture with an explicit serverAuth extended key usage and the server.test DNS identity. The operator checks these before issuance. The fixture also creates unrelated test keys. Keep these on the operator host. Never send a private key to the phone. Use absolute paths for the following commands.
2. Run `python3 /absolute/path/to/vpn/tool/ios-enroll.py invite`. Privately transfer the contents of `invite.json` to the phone. Under **Device enrollment**, paste the invitation and tap **Create proof**. Save the resulting JSON as `proof.json` in that issuer directory. The proof contains a public key and signature. It does not contain a private key.
3. Run `python3 /absolute/path/to/vpn/tool/ios-enroll.py issue --gateway GATEWAY_IPV4` with the literal address of the approved test server. Add `--dual` only for a gateway configured for the dual ALPN profile. The Node OS issuer consumes the challenge and issues a one-day client certificate. A failed attempt or renewal needs a fresh issuance directory and challenge.
4. The authorized gateway needs `server.pem`, `server.key`, `ca.pem` and the resulting `client-1.pem` as the exact client pin. Keep the CA private key offline. The test gateway must be configured for the phone's authorized outer address, UDP port 41202 and matching forwarding policy. This script does not deploy a server or change its firewall. Do not replace an existing device pin without coordinating the switch.
5. Paste `profile.json` into the app and choose **Install profile**. Select **Connect** and approve the iOS VPN prompt. Only the app's own extension is managed. **Disconnect** explicitly relinquishes the routes. Installing a new profile requires disconnecting first.

There is no public enrollment endpoint or account authorization in this workflow. The operator approves each issuance. The proof is compatible with the Android challenge verifier. The signed profile includes the challenge, gateway, slot, address-family policy and certificate chain. The app verifies the signed bytes, CA key, certificate trust and device public key before saving. A valid profile consumes the pending invitation. The signing key is reused for renewal. The [managed issuer](../../node-os/docs/fortiswire-managed-gateway.md) in the sibling Node OS checkout accepts the same proof and sends the gateway a certificate grant. This operator flow currently issues IPv4-only profiles. Account recovery and deployment remain outstanding.

### Remove or replace a device key

Disconnect first. Under **Device enrollment**, select **Forget this device** and confirm. The app removes only its own packet tunnel configuration. After iOS confirms removal, the app deletes the current profile, pending invitation and tagged signing key. If cleanup fails, unlock the phone and retry. The next enrollment creates a fresh key. Backgrounding the app clears the pasted enrollment input and proof and invalidates any open removal confirmation.

Before local deletion, select **Check iOS VPN status** while disconnected, then **Show device ID for revocation**. The app verifies the installed profile and shows its slot and SHA-256 certificate fingerprint. This is the identifier the operator needs to revoke the device remotely. Backgrounding clears the display. If the phone is lost or the profile has expired, the operator needs the account inventory. Local deletion cannot revoke a gateway pin. Confirm that the old device can no longer connect before relying on the replacement. A device test must also check that the new public key differs, unrelated VPN profiles remain intact, and the replacement cannot use the old signed profile.

## Tunnel lifecycle

[Identity](Shared/Identity.swift) requests a permanent Secure Enclave P-256 signing key. Failure to access the key stops enrollment. There is no software fallback in the application. The access group is available after first unlock on the current device. Only public certificates are materialized in a temporary extension directory for OpenSSL. The extension checks the profile digest and endpoint against the saved system configuration on every attempt.

[TunnelManager](Runner/TunnelManager.swift) uses [NETunnelProviderManager](https://developer.apple.com/documentation/networkextension/netunnelprovidermanager) to save, reload, start and stop the VPN. The system configuration contains the gateway and a profile digest. Flutter receives status and public enrollment data. A connected system status alone cannot establish internet reachability.

[PacketTunnelProvider](PacketTunnel/PacketTunnelProvider.swift) runs [Wire.cpp](PacketTunnel/Wire.cpp) on a background thread. The shared C++ worker negotiates DTLS over a connected UDP socket. The [OpenSSL adapter](../native/platform_key.hpp) delegates ECDSA signatures to the Apple key. The existing worker selects AES-128-GCM or ChaCha20-Poly1305 according to device policy. Multipath TCP is unused. The engine checks the chain, name, exact gateway pin, ALPN and lease. The extension checks the authenticated slot against the signed profile and waits for the worker's ready message before installing routes.

The extension requests both default routes, MTU 1420, all-domain DNS via 1.1.1.1 and full network inclusion. IPv4 uses a per-slot /32. IPv6 uses a per-slot /128. IPv4-only sessions capture and discard IPv6. The dual-stack path requires matching server support. Apple controls system exceptions. No universal leak protection is claimed. The [packet flow](https://developer.apple.com/documentation/networkextension/nepackettunnelflow) exchanges individual IP datagrams with a bounded nonblocking socket pair. No private TUN descriptor API is used. Full queues can drop packets.

A previously ready tunnel retains settings during reauthentication. The extension observes the network path on its packet processing queue. After observing a usable path it defers an already scheduled retry while the path is unsatisfied. A restored path resumes that retry once. Path changes cannot initiate a connection or reset the retry budget. Verify the callbacks with a signed extension on physical Wi-Fi and cellular networks. Ordinary retry delays are 1, 2, 4 and 8 seconds. Scheduled renewal uses a 250 ms first retry. The current iOS worker closes the old association before starting the next. A read completing from a retired session cannot submit packets to its successor. After exhaustion, the provider stays in reassertion with packet forwarding paused until explicit disconnect. Initial authentication failure installs no routes. OS termination or revocation can remove routes. This is not an always-on guarantee.

## Verification and release gates

- Run `sh tool/test-ios-wire.sh` on macOS. It creates a disposable software SecKey, verifies the real proof and profile, rejects changed data and exchanges full-MTU packets over localhost with default and ChaCha-only builds. It does not exercise the Secure Enclave.
- Run `flutter test test/ios_vpn_test.dart` and RunnerTests on the iPhone simulator. Tests cover packaging, slot and suite ordering, retries, stale reads, address families and route settings.
- On signed phones verify permission cancellation, both suites, exact exit address and gateway counters, DNS behavior, blocked IPv6 on IPv4-only profiles, IPv6 forwarding on dual profiles, Wi-Fi and cellular transitions, screen lock, planned renewal, suspension, retry exhaustion and cleanup. A change in the phone's public IP can require a new gateway allowlist entry. Verify independently from another app.
- Before submission, review [App Review Guideline 5.4](https://developer.apple.com/app-store/review/guidelines/#vpn-apps), organization enrollment, privacy commitments, data practices and relevant licensing. The operator test UI is not a commercial onboarding flow.
