# London gateway trust and build 8

## What changes when certificates renew

The gateway proves its identity to a VPN client. The health monitor also proves its identity to the gateway, using a dedicated client credential and lease. Public API readers need neither credential. The account publisher signs ordinary app client credentials under a separate product CA. Renewing the gateway CA does not renew that product CA or the HTTPS certificates.

On 29 December 2026 the London gateway and monitor certificates were replaced in sequence. Both now expire 28 April 2027 at 02:50:28 UTC. The renewed gateway CA expires 28 December 2029 at 02:50:28 UTC. Its SHA-256 DER fingerprint is 8fa879119e563e7d36c5a9130b8f8e6f44b0c9921497a5377dff439915db415e. The existing CA subject and key were retained. The name still includes Enrollment-Test. No private issuer or gateway key was transferred. This is renewal under existing custody. A compromised key requires a separate rotation and incident response.

## The client flow

1. A direct product bind first downloads the default or preferred gateway group over HTTPS. It refuses redirects and caps the response at 20,000 bytes.
2. [VerifiedGroup](../lib/gateway_trust.dart) checks the production signature, time window, build revision floor and highest revision remembered in secure storage. The Ed25519 approval key is separate from the CA. The signed bytes are UTF-8 lines containing fortisnet.io/gateway/v1, revision, expiry, base64 CA DER, then sorted IP=base64DER pairs with no final newline. Reordering JSON keys cannot change the signed meaning.
3. Only a valid group can replace the CA and exact gateway pins on this path. A failed download, verification or secure storage write stops the bind before the free-time request. An account receipt can only prioritize members of the group.
4. Registration, challenge, device proof, entitlement and gateway checks still apply. The signed directory never grants VPN access.

**Example.** An installed build 8 can receive an approved replacement CA at the next direct bind. An unsigned response or a response older than the highest revision is rejected. A forged web response cannot authorize a new CA. Existing native profiles can retain the prior exact leaves during background credential refresh. A fresh bind may be necessary after rotation. The two legacy build paths and cached profiles were not tested on hardware. Build 7 and earlier cannot acquire the renewed root this way. Upgrade before the old root expires.

## Daily operator flow

The operator's macOS LaunchAgent io.fortisnet.london-renewal runs at login (including when the job is loaded) and at 09:10 local time. A login after 09:10 therefore still checks the current inventory. It requires this user to be logged in, the Mac online, pinned SSH access to the four configured hosts, Homebrew Python and OpenSSL, and the private approval key under ~/.fortisnet/gateway-renewal. The agent uses a private copy of [renew-london.py](../tool/renew-london.py). Keep the key out of repositories, logs, support bundles and the IPA. Secure a separate encrypted backup. Loss of this single approver would require a trust-update release. This is a single operator signing setup with no independent approval quorum.

The checker compares all three public records with the last successful local record. It compares the deployed identities with approved public-key hashes, checks the publisher's monitor policy, slot 32, both health records and expiry dates. With more than 45 days remaining on all leaves and monitor leases and more than 240 days on the CA it exits without restarting anything.

When due it stages certificates on the issuer using fixed names and key purposes. Gateway and monitor leaves last 120 days. CA renewal retains the same key and lasts 1,095 days. The operator validates the issued leaves, then signs the mixed and final inventories. Only London A is changed first. London B stays available with its existing pin. After the first successful authenticated test, the job publishes the mixed record and tests both gateways. It repeats for B, publishes the final record and updates issuer and registry files. London Caddy has its admin endpoint disabled, so publication validates and briefly restarts the web container. Existing capacity configuration stays unchanged.

A fresh check must confirm gateway, forwarding, DNS and exit after restart. A node with reported active customers is skipped by failing that run. This is a point-in-time guard. A connection can race the check. Plan a maintenance window for busy gateways. The job stops on disagreement or failure and attempts a local macOS notification. It does not automatically roll back a partially changed deployment. Only this Mac renews certificates. The independent alarm below can still run if the Mac is off.

## Independent expiry alarm and recovery

[London gateway expiry](https://github.com/FortisNet/vpn/actions/workflows/london-expiry.yml) runs daily at 12:37 UTC and on manual dispatch. It checks the signed public list, both London member URLs, server chains and deadlines without any operator credentials. It fails within 45 days of list or server expiry or 240 days of CA expiry. An unreachable or inconsistent catalogue also fails. Inspect the Actions log and run the operator check below. The alarm cannot see private monitor leases or prove the live VPN handshake. Failed-run notifications depend on the operator’s GitHub Actions notification settings. Check those settings when transferring ownership of the schedule.

The operator backup is an encrypted PKCS#8 file at `~/.fortisnet/recovery/london-approval.pk8.pem` with owner-only permissions. The random password is stored separately in the login Keychain under **FortisNet London approval backup**. Keep an offline copy of the encrypted file and escrow the password separately. A local copy alone only covers accidental loss of the original key. Never put either in Git or an issue. To check a recovered copy, use the interactive password prompt and compare the public output with the approver in the client before restoring anything.

```sh
openssl pkey -in ~/.fortisnet/recovery/london-approval.pk8.pem -pubout
```

## Verify or investigate

```sh
launchctl print gui/$(id -u)/io.fortisnet.london-renewal
tail -20 ~/.fortisnet/gateway-renewal/renew.log
tail -20 ~/.fortisnet/gateway-renewal/errors.log
python3 -I tool/renew-london.py
python3 -B tool/test-renew-london.py
python3 -B tool/test-gateway-trust.py
flutter test test/gateway_trust_test.dart
```

The check without --apply does not write to the servers. The [installer](../tool/install-london-renewal.py) is for the provisioned operator Mac only. To replace the installed script, wait for any current job to finish, unload the existing LaunchAgent and rerun the installer. It starts a due check immediately.

On failure preserve the healthy peer. Check monitor timers, the actual slot pin and publisher fingerprint, then compare the live peer, monitor and served records. The local renew-TIMESTAMP/before.json contains the previous public certificates and monitor policies. The corresponding issuer directory under /root contains the staged files and Caddy backups. Keep that directory private. Repair or restore the affected peer and its monitor as one pair. Restore only valid uncompromised certificates. If any signed update reached clients, publish a corrected signed inventory with a higher revision. Never lower the saved revision to hide disagreement. Confirm fresh tunnel results before changing the remaining gateway. Reconcile active.json only after checking the deployed records against independent evidence.

London serves its pin record through a dedicated Caddy rule. Sync the latest approved group into the website's public/gateway-pins.json array before deploying a replacement static site. Update the debug CA and independent expected build fingerprint after any CA renewal. The separate product CA was observed to expire 18 December 2027. Schedule its own migration well in advance. The operator job does not rotate the approval key, the product CA, or private gateway keys.

## Build 8 handoff

The distribution IPA and extension passed code-signing, profile, entitlement and iOS device-binding checks. Production hosts and CA were verified inside the exported AOT payload. The tester flag is off. The live catalogue matched the generated files. OpenSSL accepted both servers and both monitor leaves at a simulated time after the January deadline and rejected all four past their new expiry. These are certificate checks, not a phone time-travel test.

Before public release, use TestFlight on a spare phone for a clean install and an upgrade with a cached profile. Verify guest registration, VPN permission, a real connection through both gateways, background renewal and retry after a stale pin. Validate that failed trust updates cannot start a new free window. Keep the exported checksums with the IPA.

## Stage 3.17 release checks

Keep the SSH inventory in the operator directory in transport.json with mode 0600. Its hosts and tags maps use a and b for London, v for the issuer and c for the publisher. The identity field names the key file inside ~/.ssh. Never put the file or the private keys in a release or in version control.

The production release check verifies the signed catalogue against the app's approval key as well as checking the expected CA, server certificates and exact exported IPA. The fixture tests use fixed times so that the tests still work after the fixture expires. Never deploy the test fixture as a current catalogue.

The cached-profile audit found that the iOS and Android tunnel workers keep the installed CA and exact server certificates when renewing a credential. A JWT renewal cannot introduce a new trust root. A fresh direct bind accepts a new signed group. While a tunnel is running, the native worker retains control of it. Scheduled rotation should avoid active users. Check both the idle cached-profile upgrade and the active tunnel on a staging phone before relying on seamless rotation. A profile with both old exact pins can require a fresh bind even if the keys were retained.
