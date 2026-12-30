# Stage 3.19 · Autonomous London certificate management

## What changes when certificates renew

The gateway proves its identity to a VPN client. The health monitor also proves its identity to the gateway, using a dedicated client credential and lease. Public API readers need neither credential. The account publisher signs ordinary app client credentials under a separate product CA. Renewing the gateway CA does not renew that product CA or the HTTPS certificates.

On 29 December 2026 the London gateway and monitor certificates were replaced in sequence. Both now expire 28 April 2027 at 02:50:28 UTC. The renewed gateway CA expires 28 December 2029 at 02:50:28 UTC. Its SHA-256 DER fingerprint is 8fa879119e563e7d36c5a9130b8f8e6f44b0c9921497a5377dff439915db415e. The existing CA subject and key were retained. The name still includes Enrollment-Test. No private issuer or gateway key was transferred. This is renewal under existing custody. A compromised key requires a separate rotation and incident response.

## The client flow

1. A direct product bind first downloads the default or preferred gateway group over HTTPS. It refuses redirects and caps the response at 20,000 bytes.
2. [VerifiedGroup](../lib/gateway_trust.dart) checks the production signature, time window, build revision floor and highest revision remembered in secure storage. The Ed25519 approval key is separate from the CA. The signed bytes are UTF-8 lines containing fortisnet.io/gateway/v1, revision, expiry, base64 CA DER, then sorted IP=base64DER pairs with no final newline. Reordering JSON keys cannot change the signed meaning.
3. Only a valid group can replace the CA and exact gateway pins on this path. A failed download, verification or secure storage write stops the bind before the free-time request. An account receipt can only prioritize members of the group.
4. Registration, challenge, device proof, entitlement and gateway checks still apply. The signed directory never grants VPN access.

**Example.** An installed build 8 can receive an approved replacement CA at the next direct bind. An unsigned response or a response older than the highest revision is rejected. A forged web response cannot authorize a new CA. Existing native profiles can retain the prior exact leaves during background credential refresh. A fresh bind may be necessary after rotation. The two legacy build paths and cached profiles were not tested on hardware. Build 7 and earlier cannot acquire the renewed root this way. Upgrade before the old root expires.

## How to check it

Open [VPN Admin](https://vpn.fortisnet.io/admin/) and choose **Certificates**. Refresh reads the last report. It cannot issue a certificate, change a slot or run a shell. A missing report displays an error. A report older than eight hours is stale. Look at the last result first. On a failed inspection, the table can still contain the last known dates.

The table tracks two gateway certificates, two monitor client certificates, two publisher monitor leases, the enrollment registry, the signed directory and two CAs. Dates and action thresholds use UTC. Days left counts complete 24-hour periods. History retains up to 60 entries for result changes and daily samples. No user, packet, device, private key or admin ticket is part of the report.

On 30 December 2026 the renewal scheduler moved to the issuer host. The Mac LaunchAgent was unloaded and its plist moved out of LaunchAgents. Future checks and renewals work with the Mac powered off. The issuer timer runs five minutes after boot and at 00:10, 06:10, 12:10 and 18:10 UTC with up to 120 seconds of jitter. A persistent calendar timer catches missed checks. A failed run retries after ten minutes, limited to three starts per hour. A busy node waits for the next scheduled check.

| Item | Action threshold | Action |
|---|---|---|
| Gateway, monitor, registry and monitor leases | 45 days | Reissue 120-day certificates. End the monitor lease one minute before the client certificate. |
| Signed list | Earliest gateway or CA expiry | Publish a higher signed revision after each change. |
| Gateway CA | 240 days | Renew for 1,095 days with the same approved key and subject. Verify new leaves with the old and renewed CA. |
| Product CA | 180 days | Warn the operator. Plan a separate client credential migration. No automatic replacement. |
| HTTPS and private keys | Separate lifecycle | Excluded from this job. |

**Example.** The April 28 monitor leases reach 45 days remaining just before 02:50 UTC on March 14, 2027. The first regular check after that point should run around 06:10 UTC. If both gateways are healthy and idle, their renewed certificates should last into July. The previous January deadline applied to older certificates. The product CA currently expires December 18, 2027.

## How a renewal works

```mermaid
flowchart TD
  timer[Issuer timer] --> check[Compare signed public list, approved keys, publisher and live peers]
  check --> due{Renewal due?}
  due -->|No| report[Send a private summary to VPN Admin]
  due -->|Yes| stage[Stage certificates with existing keys]
  stage --> peer[Check standby, validate bundle and drain one peer]
  peer --> idle{Idle within one minute?}
  idle -->|No| defer[Release our drain and retry later]
  defer --> report
  idle -->|Yes| install[Update monitor policy, peer certificates and monitor]
  install --> proof{Fresh authenticated health check?}
  proof -->|No| restore[Attempt to restore that peer and republish with higher revision]
  proof -->|Yes| publish[Publish, verify and reopen admissions]
  publish --> next{Both peers complete?}
  next -->|No| peer
  next -->|Yes| commit[Commit issuer and registry files and inspect again]
  commit --> report
  restore --> report
```

The [controller](../tool/renewal/controller.py) checks the three HTTPS records against the approved local record and validates the signature. Each node checks its enrolled key, CA, leaf roles, signatures and validity. The publisher must hold the exact monitor fingerprint pinned in slot 32. A fresh health sample must have successful gateway, forwarding, DNS and exit checks. Each dry check also verifies the service can sign a candidate directory without publishing it. The release build still requires more than 30 days of validity. Maintenance accepts an unexpired signed record even inside its last month.

The [Node OS receiver](../../node-os/tools/fortiswire/discovery/certificate-guard.cpp) uses the existing drain and resume commands. It never sets a channel limit. The first gateway gets new certificates while the second retains the old ones. The mixed directory contains these exact certificates. The second update replaces the other gateway and publishes the final list. Existing sessions must leave before replacement. A manual drain remains in place. If the operator changes capacity during maintenance, check the drain and revision before intervening.

The [privileged receiver](../tool/renewal/receiver.py) runs fixed operations. Issuance keeps the CA key on the issuer and private gateway keys on their nodes. Updating the publisher can briefly interrupt policy publication. Publishing currently validates and briefly restarts the web container because Caddy has its admin API disabled. The signed list does not grant subscriptions, free windows or gateway access. No app update is required for normal renewal on the supported direct binding path.

## Monitoring and failure recovery

- **Healthy** means the last inventory and health checks passed. **Renewed** additionally confirms the final issuer commit and repeat inspection.
- **Deferred** means a busy or manually drained node prevented progress. Inspect the active sessions if this repeats. Schedule maintenance before expiry for a continually busy node.
- **Failed** means the job stopped. Check the issuer journal, both authenticated health checks and public records. A failed update attempts to restore the previous peer, monitor and publisher policy, then signs the previous inventory with a higher revision. A confirmed first peer stays upgraded if the second fails.
- **Recovery** means the on-disk checkpoint cannot be replayed safely. Stop the timer and reconcile before proceeding. Never blindly clear a drain or remove the journal. If a worker crashed while a monitor was paused, restore its timer. Compare the staged directory, served pins, slot 32, issuer and publisher. Keep the healthy peer available. Repair the affected peer and monitor as a pair. If an update may have reached clients, use a revision above both the saved and served values. Resume only after fresh authenticated tests, matching records and a reviewed checkpoint.
- **Overdue or unavailable report** means the admin cannot attest to current health. Verify the timer, service logs, SSH restrictions and account-side report permissions. The [daily independent GitHub alarm](https://github.com/FortisNet/vpn/actions/workflows/london-expiry.yml) checks the public catalogue and chains at 12:37 UTC and supports manual dispatch. It cannot verify the private leases or the timer. Email delivery depends on GitHub notification preferences. No separate mail recipient was configured.

On the issuer, use these commands to inspect the schedule and invoke the normal due check. The last command can renew certificates if due.

```sh
systemctl list-timers fortis-renewal.timer
journalctl -u fortis-renewal.service -n 60 --no-pager
systemctl start fortis-renewal.service
```

For a read-only preflight, run the controller using the same service identity and encrypted credentials.

```sh
systemd-run --wait --pipe --collect -q -p User=fortis-renewal \
  -p LoadCredentialEncrypted=transport:/etc/credstore.encrypted/fortis-transport \
  -p LoadCredentialEncrypted=approval.pem:/etc/credstore.encrypted/fortis-approval \
  /usr/bin/python3 -I -u /usr/local/lib/fortis-renewal/renewal/controller.py --check
```

## Installation and security boundaries

1. Keep **one writer**. Stop any old scheduler and compare the current signed directory with independent approved records. Keep the previous public certificate files and publisher settings for recovery. The existing London deployment uses two explicitly approved gateways. Adding a new node requires enrollment, verifying its public key independently, configuring both directions of monitoring and reviewing the inventory and client group rules. A self-reported key never earns approval automatically.
2. Install the root-owned tree at `/usr/local/lib/fortis-renewal/` on issuer and publisher. Preserve the relative paths of `tool/renew-london.py`, `tool/check-gateway-trust.py` and `tool/renewal/{shared,receiver,controller}.py` below `tool/`. Python runs isolated with `-I`. The non-login issuer account `fortis-renewal` owns only its private state directory `/var/lib/fortis-renewal` with mode 0700. Seed `active.json` from the verified group once. Its `rotation.json` contains progress and public material. The privileged staging directory is `/root/renew-REVISION`.
3. Put pinned SSH host keys in root-owned `/etc/fortis-renewal/known_hosts` and destinations in `hosts.json` with keys a, b and c. Use a dedicated transport key generated on the issuer. Authorize only its public key with OpenSSH restrict, issuer source IP and a forced command. On each gateway use the fortis account with `/usr/bin/doas -n /usr/libexec/fortis/certificate-guard`. Permit exactly that binary without arguments and preserve SSH_ORIGINAL_COMMAND. On the publisher restrict the key to `/usr/bin/python3 -I /usr/local/lib/fortis-renewal/renewal/receiver.py publisher`. Create `/var/lib/fortis-renewal-report` root-owned with the admin reader group and mode 2750. Reports are atomically replaced with mode 0640. No privileged key goes to the admin application.
4. Give the controller passwordless sudo only for `/usr/bin/python3 -I /usr/local/lib/fortis-renewal/renewal/receiver.py issuer`. The root receiver resets its working directory and environment. Store the approval and transport keys with systemd-creds using the names in the [service](../tool/renewal/fortis-renewal.service). The host-bound encryption secret lives on storage that systemd reports as unencrypted. This protects against accidental disclosure of an individual encrypted file. It does not withstand issuer root compromise or loss of the complete disk. A separate trusted host or hardware-backed key would reduce this risk.
5. Install the service and [timer](../tool/renewal/fortis-renewal.timer) under `/etc/systemd/system`. Run systemd-analyze verify and daemon-reload. Run preflight, confirm all ten deadlines, check the operator report and enable the timer with `systemctl enable --now fortis-renewal.timer`. Recheck after disabling any legacy job. For a rollback, stop the timer, wait for any active job, reconcile the journal and signed list and restore the last verified service files. Never run two schedulers.
6. Preserve a separately encrypted recovery copy and escrow its password independently of the issuer and Mac. The original encrypted PKCS#8 backup is under `~/.fortisnet/recovery/` on the operator Mac. Its passphrase is held in the login Keychain. A copy on that same Mac alone is insufficient for disaster recovery. Keep private keys, host configuration and recovery files out of source control.

## Tests and release handoff

```sh
python3 -B tool/test-renew-london.py
python3 -B tool/renewal/test_controller.py
python3 -B tool/test-gateway-trust.py
python3 -I tool/check-london-expiry.py
flutter test test/gateway_trust_test.dart
```

The tests use disposable CA and approval keys, simulated transports and failure injection. They cover actual issuance, signature verification, busy peers, interruption, timer restoration, lost acknowledgements and rollback. Linux Node OS tests exercise real certificate parsing. Account tests use an isolated database and browser. A normal live check does not exercise a forced production restart or prove seamless rotation of a cached tunnel on a physical phone.

Before deploying a replacement static site, sync the latest verified public group into the website's `public/gateway-pins.json` array. Update the debug CA and independently verified build fingerprint after a CA renewal. Never publish the old site snapshot over the live approval.

## Build 8 handoff

The distribution IPA and extension passed code-signing, profile, entitlement and iOS device-binding checks. Production hosts and CA were verified inside the exported AOT payload. The tester flag is off. The live catalogue matched the generated files. OpenSSL accepted both servers and both monitor leaves at a simulated time after the January deadline and rejected all four past their new expiry. These are certificate checks, not a phone time-travel test.

Before public release, use TestFlight on a spare phone for a clean install and an upgrade with a cached profile. Verify guest registration, VPN permission, a real connection through both gateways, background renewal and retry after a stale pin. Validate that failed trust updates cannot start a new free window. Keep the exported checksums with the IPA.

## Historical Stage 3.17 release checks

The retired Mac workflow kept its SSH inventory in the operator directory in transport.json with mode 0600. Its hosts and tags maps use a and b for London, v for the issuer and c for the publisher. The identity field names the key file inside ~/.ssh. Never put the file or the private keys in a release or in version control.

The production release check verifies the signed catalogue against the app's approval key as well as checking the expected CA, server certificates and exact exported IPA. The fixture tests use fixed times so that the tests still work after the fixture expires. Never deploy the test fixture as a current catalogue.

The cached-profile audit found that the iOS and Android tunnel workers keep the installed CA and exact server certificates when renewing a credential. A JWT renewal cannot introduce a new trust root. A fresh direct bind accepts a new signed group. While a tunnel is running, the native worker retains control of it. Scheduled rotation should avoid active users. Check both the idle cached-profile upgrade and the active tunnel on a staging phone before relying on seamless rotation. A profile with both old exact pins can require a fresh bind even if the keys were retained.

## Stage 3.19 production verification, 30 December 2026 UTC

The live supervisor is fortis-init. The old /opt/fw-london startup script is obsolete. Both nodes use the canonical /var/lib/fortis/fortiswire mount. The Node OS receiver temporarily renames the gateway enable marker during replacement. If the host loses power in that interval, reconcile the certificate set before restoring the marker. See the [receiver runbook](../../node-os/tools/fortiswire/discovery/README.md) for recovery.

- The service successfully loaded host-encrypted credentials, verified a new approval signature locally, compared both live monitor pins and verified both gateway bundles. The signed public revision stayed at 1798512629. The old Mac job is unloaded.
- Both real London nodes reported 64 provisioned channels and limit 32. During a sequential idle drain drill each reported zero availability while its peer remained available. Both resumed at their prior limit and returned fresh authenticated gateway, DNS, exit and forwarding checks.
- Production admin login, ten rows, refresh and logout were verified through the public HTTPS edge. No approval or transport key is sent to the browser.
- Repeated operator checks hit the systemd rate limit during qualification. Inspect the journal and correct any actual error before running systemctl reset-failed fortis-renewal.service and starting a new check. Regular timers run six hours apart.
- Certificate replacement and rollback used temporary credentials and simulated remote responses. The compiled guard also ran against a simulated supervisor in an isolated Linux container. No real production gateway restart or forced issuance was performed.
