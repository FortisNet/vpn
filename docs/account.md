# FortisNet Account in Fortis VPN

Enable the opt-in client with `--dart-define=FORTIS_ACCOUNT=true` on Android, iOS and macOS. Supply the trusted public issuer using FORTISWIRE_ISSUER_SPKI on Android and iOS and the existing Issuer.spki resource on macOS. A build without a trusted issuer can check UI behavior only.

1. Read the disclosure and continue. Open the account portal in the system browser. Approve only the code shown on your device within five minutes.
2. Finish sign-in in the app. Use the same FortisNet account on every device. A VPN session is scoped to this service.
3. Purchase or restore a store subscription, or refresh an existing entitlement. Web payment methods are managed separately on the account website.
4. Activate the device while disconnected. The platform signs a one-use challenge with its VPN key. Only the public key and proof leave the device.
5. Open VPN controls, choose a gateway and connect. The gateway requires both a valid certificate and current lease. Controls remain reachable for offline disconnect.
6. Three devices can reserve access simultaneously. A local disconnect can leave a reservation for up to 15 minutes. Release a connection from the account screen to free it earlier. Activate again before reuse. For a lost device, revoke the key in the browser and sign out other sessions.

Implementation starts in lib/account.dart and the native ManagedDevice and Identity classes. The sibling account-page/docs/architecture.md defines the signing transcripts and access rules. See account-page/docs/operations.md for store configuration, test boundaries and remaining release gates.

## London test on macOS

The account-enabled release is built with both FORTIS_ACCOUNT=true and FORTISWIRE_ISSUER_SPKI set to the same trusted public value as build/macos-wire/issuer.spki. Preserve this build configuration when updating the app. Use a signed release with the embedded packet-tunnel extension.

1. On the approved network select **Continue and sign in**. Copy the code, choose **Open FortisNet sign-in**, use the passkey for the approved account and enter the code within five minutes.
2. Choose **Finish sign-in** in the app. The account should show London and a test expiry. No store purchase is required. **Activate this device** while disconnected. The Mac signs a fresh challenge. It reuses an existing signed profile if available or requests a new issuer slot.
3. Select **United Kingdom → London** and **Connect**. Only approve the system VPN dialog if ready to change the default route. Wait for the exit check to report 138.68.172.190. Disconnect and verify the previous public IP returns.
4. For a failed activation retry using the same app and key. Avoid deleting the key or revoking it while troubleshooting. This issuer has finite slots. Switching public networks may require the operator to update the restricted directory and gateway allowlists.

The London deployment is IPv4-only and blocks tunneled IPv6. It is a test gateway. A successful sign-in or device activation does not prove that traffic is flowing through it.
