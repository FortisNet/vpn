# FortisNet VPN release checklist

Development status on 14 December 2026. No platform is approved for public distribution. The stock Node OS image starts no VPN gateway. The [protocol qualification plan](../node/docs/security/fortiswire-qualification.md) tracks the separate protocol and gateway tests.

## Priorities in order

1. **Device enrollment and revocation.** The private test issuer accepts one proof per challenge for ten minutes. iOS supports local identity removal. Before exposing enrollment, require authenticated accounts, account limits, durable single-use invitations, issuer key isolation, device replacement and server-side revocation. Test concurrent issuance, expired authorization, issuer restart and rejection of old credentials during renewal.
2. **Gateway and internet routing.** Package an opt-in supervised service for Node OS. Verify isolation between clients, management endpoints and provider metadata. Test real internet traffic on two independent exits. Validate DNS, IPv4 and IPv6 from another application and observe the actual exit address. Exercise restart, overload, planned renewal and immediate termination of revoked sessions.
3. **Mobile release clients.** Android currently has a debug service only. Replace emulator provisioning with authenticated enrollment before enabling release variants. On signed iPhones verify Secure Enclave creation, removal and re-enrollment, system consent, routing and DNS. On both platforms test Wi-Fi and cellular handovers, sleep, failed reconnects, VPN permission withdrawal and OS termination. Record where traffic can leave outside the tunnel.
4. **Desktop integration.** Replace the offline preview with platform VPN adapters, protected key storage and route restoration. Keep simulated sessions visibly separate from system VPN status. Test abrupt termination and restoration of preexisting routes and resolvers.
5. **Release evidence.** Run sustained traffic and renewal tests with both cipher suites. Record battery, throughput, latency, CPU and memory on physical hardware. Complete independent security review, privacy disclosures, licensing, signed builds and a tested rollback before rollout.

## Local checks

Run from this checkout with the prerequisites in [DEVELOPMENT.md](DEVELOPMENT.md) and [the iOS guide](ios/README.md).

```sh
flutter analyze
flutter test
sh tool/test-native.sh
sh tool/test-ios-wire.sh
sh ../node-os/tools/fortiswire/test-issue-device.sh
(cd ../node && FW_FLUTTER_TEST=1 sh vpn/point/linux-test.sh)
```

The native and isolated Linux suites exercise the conditional tests skipped in a plain Flutter run. Loopback uses software signing keys. The simulator cannot prove physical device routing, Secure Enclave behavior or store provisioning.
