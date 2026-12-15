# FortisWire cipher evaluation

15 December 2026 · Apple M3 Max · ARM AES and PMULL available · Apple clang 21 · OpenSSL 3.6.2 · libaegis 0.9.1

Keep the existing [cipher policy](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/cipher_policy.hpp). Prioritize AEGIS-128L for a future ARM transport experiment. Benchmark x86 gateways separately before choosing a variant. No AEGIS library is linked into the VPN.

## Relative speed

Each cell compares the time for one encryption plus one authenticated decryption against AES-128-GCM. Higher is faster. The last row is a large-message control outside the VPN packet range.
| Bytes | AES-128-GCM | ChaCha20-Poly1305 | AEGIS-128L | AEGIS-128X2 | AEGIS-128X4 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 64 | 1.00× | 0.30× | 1.65× | 1.09× | 0.47× |
| 256 | 1.00× | 0.29× | 1.80× | 1.32× | 0.63× |
| 512 | 1.00× | 0.29× | 1.60× | 1.32× | 0.67× |
| 1280 | 1.00× | 0.23× | 1.62× | 1.53× | 0.89× |
| 1420 | 1.00× | 0.19× | 1.59× | 1.49× | 0.88× |
| 16384 | 1.00× | 0.21× | 1.66× | 1.92× | 1.50× |

At 1420 bytes the median encrypt and decrypt times were 216.2 and 211.9 ns for AES-GCM, 117.7 and 151.0 ns for AEGIS-128L. Saving roughly 159 ns across the two operations excludes packet handling, DTLS, handshakes, copies, and networking. It cannot predict tunnel throughput, battery life or server capacity.

The [harness](../tool/benchmark-aead.cpp) measures single-thread elapsed time on warm buffers. Each cipher uses a fresh disposable key per round, a new counter nonce per encryption, 13 bytes of associated data and a 16-byte tag. OpenSSL reuses keyed EVP contexts. libaegis uses its detached one-shot API with default mitigations. These API costs matter for short messages. Decryption reuses 16 previously sealed records. Round trips and altered tags are checked outside timing. One warm-up round precedes seven shuffled rounds. The table divides the sum of the AES direction medians by the corresponding sum for each cipher. See [420 raw measurements](aead-m3-max.csv).

## Reproduce from the VPN checkout

Use a clean build directory. On Linux set ssl to the OpenSSL installation prefix and use the system library search path if appropriate.

```sh
set -eu
mkdir -p build/aead
cd build/aead
git clone --depth 1 --branch 0.9.1 https://github.com/aegis-aead/libaegis.git src
test "$(git -C src rev-parse HEAD)" = fb173f3ea32e16c1c93c43035804ba6daf3adc59
cmake -S src -B lib -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
cmake --build lib -j4
ssl=$(brew --prefix openssl@3)
c++ -O3 -std=c++20 -Isrc/src/include -I"$ssl/include" ../../tool/benchmark-aead.cpp lib/libaegis.a -L"$ssl/lib" -lcrypto -o bench
./bench > results.csv
python3 ../../tool/report-aead.py results.csv
```

## Transport decision

[libaegis](https://github.com/aegis-aead/libaegis/tree/fb173f3ea32e16c1c93c43035804ba6daf3adc59) dispatches implementations within each algorithm. The X4 implementation can use VAES with AVX-512F or AVX2. X2 can use VAES with AVX2. ARM AES implementations exist for all three variants. CPU capability alone cannot choose the negotiated algorithm. An x86 gateway using X4 would require its ARM client to use X4 too.

[FortisWire sessions](https://github.com/FortisNet/fortiswire/blob/main/vpn/include/session.hpp) pin DTLS 1.2. The [AEGIS suites proposal](https://datatracker.ietf.org/doc/draft-denis-tls-aegis/) targets DTLS 1.3. Require reviewed transport support, interoperability and downgrade tests, key usage and nonce limits, then full duplex measurements on mixed client and gateway hardware before enabling any new suite. Keep ChaCha20-Poly1305 for peers without efficient AES-GCM. Avoid a second encryption layer over the current records.

## Native worker experiment

The isolated test now chooses AEGIS-128L by default when both experimental endpoints can use hardware AES. The shipping app continues to use the two DTLS 1.2 suites. Run the following from this checkout alongside the matching FortisWire checkout on an AES-capable Mac.

```sh
FW_TEST_AEGIS=yes FW_BENCH_CAP=4 sh tool/test-ios-wire.sh >first.log
FW_TEST_AEGIS=yes FW_AEGIS_FIRST=yes FW_BENCH_CAP=4 sh tool/test-ios-wire.sh >reverse.log
python3 tool/report-handoff.py --aegis first.log
python3 tool/report-handoff.py --aegis reverse.log
```

The experiment uses the existing authenticated handshake and applies AEGIS once to each application record. The [wire description](https://github.com/FortisNet/fortiswire/blob/main/docs/protocol/specification.md#isolated-aegis-128l-experiment) explains the private extension, key separation, limits and fallback. The worker tests include disposable Apple signing keys, full-size packets, IPv4 and IPv6, cancellation, two overlapping pinned exits, rollback and exclusive adapter transfer. The Apple test harness expects the local control byte L. No production UI claims an AEGIS connection.

Use the [same burst methodology](packet-benchmark.md) as the cap experiment. A, L and C identify AES-GCM, AEGIS-128L and ChaCha20-Poly1305 respectively. Throughput includes both directions for duplex. CPU time includes both workers and the harness. These are short local runs with different record implementations. Some initial samples overlapped other build activity. Do not use them as a service speed guarantee.

The [initial experiment](handoff-samples/aegis-first.csv) used an extra socket peek for each receive. The revised code stops peeking after authenticating the first peer record. Compare [AES first](handoff-samples/aegis.csv) and [AEGIS first](handoff-samples/aegis-reverse.csv) separately to expose scheduling effects.

### Final repeat with AEGIS first

| Cipher | Direction | Sizes | Cap | Mbit/s | CPU s/GiB | p95 µs | p99 µs |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| AES | upload | mixed | 4 | 876.8 | 17.3 | 61.8 | 65.7 |
| AES | upload | bulk | 4 | 1529.2 | 9.8 | 69.8 | 91.6 |
| AES | duplex | mixed | 4 | 1057.2 | 18.9 | 102.4 | 107.9 |
| AES | duplex | bulk | 4 | 1902.5 | 10.6 | 104.4 | 110.0 |
| AEGIS-128L | upload | mixed | 4 | 915.9 | 16.2 | 58.5 | 61.2 |
| AEGIS-128L | upload | bulk | 4 | 1630.5 | 9.0 | 60.6 | 66.9 |
| AEGIS-128L | duplex | mixed | 4 | 1102.2 | 18.3 | 99.6 | 107.1 |
| AEGIS-128L | duplex | bulk | 4 | 2014.1 | 10.0 | 99.9 | 108.7 |
| ChaCha | upload | mixed | 4 | 798.1 | 19.4 | 66.1 | 75.5 |
| ChaCha | upload | bulk | 4 | 1294.6 | 11.6 | 98.1 | 112.5 |
| ChaCha | duplex | mixed | 4 | 942.0 | 20.8 | 138.8 | 182.3 |
| ChaCha | duplex | bulk | 4 | 1662.3 | 11.7 | 132.9 | 174.4 |

The AEGIS-first repeat showed 4.3% higher mixed duplex throughput and 5.9% higher bulk duplex throughput than AES-GCM. The corresponding process CPU seconds per GiB fell by about 3% and 6%. The AES-first pass had much higher variability, including a mixed duplex increase of 21% and worse AEGIS p99 for bulk duplex. Repeat on idle physical devices and real gateways before choosing a release default.
