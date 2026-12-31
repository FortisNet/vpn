# Stage 3.28 · Mobile and regional qualification

31 December 2026 UTC · FortisNet VPN 0.1.7 (16)

## Repeat the release check

From the VPN repo run `sh tool/qualify-fleet.sh DEFAULT_IP OTHER_IP ...` with all currently approved addresses. It reads the live directory, substitutes a documentation address for the caller, verifies the default and each regional record with the app's own code, checks freshness and requires matching CA and revision. Missing or extra peers fail the check. No sign-in, subscription or free time is used. An address change during the run requires a new snapshot.

The device list and statistics now share the same country names for previously unknown city codes. For example, Bengaluru appears under India. Searching for IN, India or Bengaluru finds the same server. A country label does not grant gateway access.

## Evidence

| Region | Exit | Median first byte | Median transfer |
| --- | --- | ---: | ---: |
| London | 138.68.172.190 | 40 ms | 145.6 Mbps |
| New York | 174.138.72.6 | 406 ms | 15.1 Mbps |
| Sydney | 170.64.234.46 | 1,526 ms | 4.0 Mbps |
| Bengaluru | 139.59.30.170 | 833 ms | 7.6 Mbps |

Three HTTPS transfers of 1,762,884 bytes per exit used the London monitor and the Fortis VPN website. The exit IP matched on every route. The measurements include connection setup and the long return path to London. Do not use these small transfers to set channel limits or predict local customer speeds. Separate origin checks fetched identical signed default bytes from each regional node. All 45 regional canary checks passed. On each idle regional gateway the live limit moved from 64 to 48 and back to 64 with the same worker PID and a connected monitor. London was unchanged.

Flutter passed 599 tests with 32 skips and direct mode passed 641 with 6 skips. Android passed 232 native tests. An API 35 ARM64 emulator launched a locally test-signed APK derived from the final bundle. Search, the four country labels, Bengaluru expansion and returning from background worked. The iOS simulator passed 78 isolated tests. The IPA passed signature, binding, embedded trust and app and tunnel extension version checks. The ARM64 AAB passed bundletool, production native checks and verification against the prior signing certificate.

## Remaining device gate

Use TestFlight and Play internal testing on physical devices. Start with a clean install and repeat over build 15. Confirm VPN permission, guest access, paid access, the actual public IP for each manually chosen city, DNS, screen lock, network changes and background return. Check that server selection cannot silently authorize another region. Repeat with an unavailable regional gateway. Each region has only one member. No physical store install, live mobile customer tunnel, forced production certificate rotation, paired failover or saturation test is claimed here. Keep London 01 available until a replacement is qualified.
