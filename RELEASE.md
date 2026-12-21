# FortisNet VPN release checklist

**Local qualification only through audit four.** The consumer helper defaults to `FORTIS_ENV=tester` with billing off. `FORTIS_ENV=review` builds for isolated store sandbox verification. Both require an independently authenticated CA pin. Neither mode provisions a host or installs a certificate. The service names are reserved configuration values. Use a fresh device profile per environment. Never install one over a customer build. The store bundle identifier is shared. The build script writes the same artifact path for both variants, so archive and identify each output before starting the next job.

The script copies mobile sources to a fresh directory, scopes service URLs, credential aliases and cache names, and resolves previously cached Flutter dependencies offline. The CI signing fixture only validates packaging. Raw Flutter launches still use the normal service endpoints. Do not launch one for isolated tests. See the [fourth audit qualification record](docs/customer-journey-qualification.md).

Development status on 14 December 2026. No platform is approved for public distribution. The stock Node OS image starts no VPN gateway. The [protocol qualification plan](https://github.com/FortisNet/fortiswire/blob/main/docs/security/fortiswire-qualification.md) tracks the separate protocol and gateway tests.

## Priorities in order

1. **Device enrollment and revocation.** The [operator issuer](../node-os/docs/fortiswire-managed-gateway.md) in the sibling Node OS checkout binds SSH accounts to slots, signs a single-use device proof and supports remote revocation by certificate digest. Both mobile clients can display the verified digest before local removal. The [mobile enrollment flow](../node-os/docs/fortiswire-mobile-enrollment.md) uses an operator-issued invitation and proof of possession on iOS and Android. It checks for certificate renewal on tunnel startup and reconnect. Release requires a deployed HTTPS service, protected signing infrastructure, verified account recovery, real-time renewal testing and monitored retry of unconfirmed revocations.
2. **Gateway and internet routing.** The opt-in PID 1 launch path, IPv4 policy and registry have isolated Docker tests. Package the service in a signed image, verify reboot and rollback with persistent revocations, and qualify isolation from other clients, management and cloud metadata. Exercise independent exits, actual exit addresses, DNS, IPv6 behavior, mobile source address changes, overload and planned renewal.
3. **Mobile release clients.** The unsigned ARM64 Android bundle includes the managed service. Emulator provisioning is isolated in debug. Qualify the signed app and managed Keystore path on physical phones. On signed iPhones verify Secure Enclave creation, removal and re-enrollment, system consent, routing and DNS. On both platforms test Wi-Fi and cellular handovers, sleep, failed reconnects, VPN permission withdrawal and OS termination. Record where traffic can leave outside the tunnel.
4. **Desktop integration.** Replace the offline preview with platform VPN adapters, protected key storage and route restoration. Keep simulated sessions visibly separate from system VPN status. Test abrupt termination and restoration of preexisting routes and resolvers.
5. **Release evidence.** Run sustained traffic and renewal tests with both cipher suites. Record battery, throughput, latency, CPU and memory on physical hardware. Complete independent security review, privacy disclosures, licensing, signed builds and a tested rollback before rollout.

## Qualification evidence from 14 December 2026

| Check | What ran | Limit |
| --- | --- | --- |
| App enrollment | Isolated HTTPS reached nginx, Gunicorn, the issuer and gateway through two restricted SSH hops. Administrative requests and replay after revocation failed. | Disposable credentials. The public service has not been deployed. |
| Device renewal | Swift and JVM tests used fresh P-256 keys and profiles from the operator issuer. The issuer clock advanced to the renewal boundary. Both clients matched the new certificate to the gateway fingerprint. | No physical keystore test or elapsed 24-hour run. |
| Gateway enforcement | The restricted SSH test rotated a pin. A separate isolated Node OS userspace test used a renewed certificate for public DNS and HTTPS, checked alternate DNS denial and removed the route after revocation. | A separate temporary DigitalOcean test confirmed internet traffic and revocation with the listener running. The client ran in Linux. |
| Gateway reboot | Two offline QEMU boots preserved a revocation and accepted a replacement. | Fixture package signature and startup job. Cloud rollback remains open. |
| Android release | The ARM64 bundle passed static checks. A fresh API 35 emulator launched the optimized APK and showed enrollment without Connect. | Temporary signing key. No live issuer or physical device. |
| Android managed roaming | With a Keystore credential the emulator recovered TCP on its original TUN after a 50-second outage. The gateway observed a new outer IPv4 peer, authenticated a fresh session and removed the route on revocation. | Private Docker relay with controlled address change. Physical Wi-Fi and carrier handovers, iOS roaming and public enrollment remain open. |
| Android recovery | A disposable API 35 emulator used AES-128-GCM and verified HTTPS. An independent app reached TCP port 80, failed during gateway suspension and separately during 50 seconds of airplane mode, then recovered on the original TUN in both tests. | Emulator file provisioning. This run does not test managed HTTPS enrollment. |
| Apple transport | The macOS loopback harness exercised both suites with IPv4 and dual-stack packets. The iOS application and extension built without code signing. | System VPN consent, hardware-backed keys and physical routing require signed installation. |

## Local checks

Run from this checkout with the prerequisites in [DEVELOPMENT.md](DEVELOPMENT.md) and [the iOS guide](ios/README.md).

```sh
flutter analyze
flutter test
sh tool/test-native.sh
sh tool/test-ios-wire.sh
sh tool/build-android-wire.sh
sh tool/build-consumer.sh appbundle "$FW_TEST_CA_PEM" "$FW_TEST_CA_SHA256"
python3 -B tool/check-android-release.py
sh tool/fortiswire-android.sh --release-smoke
(cd android && ./gradlew :app:testDebugUnitTest)
(cd ../node-os && python3 -B -m unittest discover -s tools/fortiswire -p 'test_*.py')
sh ../node-os/tools/fortiswire/test-issue-device.sh
(cd ../fortiswire && FW_FLUTTER_TEST=1 sh vpn/point/linux-test.sh)
```

The native and isolated Linux suites exercise the conditional tests skipped in a plain Flutter run. Loopback uses software signing keys. The simulator cannot prove physical device routing, Secure Enclave behavior or store provisioning.
