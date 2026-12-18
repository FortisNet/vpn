[![FortisNet](assets/fortisnet-lockup-black.svg)](https://fortisnet.io)

> *People and AI agents will work across borders, services and networks.
> They need a shared foundation for identity, resources, value and
> verifiable results. FortisNet is building toward that foundation.*

# FortisNet VPN

**A high-performance VPN built for AI agents and humans.**

FortisNet VPN connects a device or an application to a gateway you choose.
[FortisWire](https://github.com/FortisNet/fortiswire/blob/main/docs/FortisWire.md)
authenticates both ends and encrypts the traffic between them.
[FortisNet Node OS](https://github.com/FortisNet/node-os) hosts the gateway.

[![Stage](https://img.shields.io/badge/stage-development-007D89)](#what-you-can-try-today)
[![Protocol](https://img.shields.io/badge/protocol-FortisWire_v1-1169A2)](#how-fortiswire-works)
[![Client](https://img.shields.io/badge/client-Flutter-02569B)](lib/main.dart)

![FortisNet VPN. A cyan fibre link runs behind a black marble shield and a glowing lock.](assets/social-preview.jpg)

## One network for agents and people

An AI agent might call several APIs, download a model and send a result back
to its owner. A person might open a private dashboard from a hotel network.
Both need to know which gateway is carrying their traffic. The operator
needs a way to admit one device and suspend it without disrupting another.

| For | What FortisNet VPN is designed to do |
| --- | --- |
| **AI agents** | Give an isolated workload a controlled network route. The Linux lab lets an authorised local process start and stop a session without handling the gateway credentials. |
| **People** | Keep device signing keys under platform control and use the phone’s VPN settings to manage the connection. |
| **Node operators** | Assign each device its own certificate pin and tunnel address. Suspend one device while other authorised devices stay online. |

The tunnel protects the connection to the gateway. The operator can still
observe traffic destinations and timing. Use HTTPS for end-to-end protection
and choose a gateway operator you trust.

## How FortisWire works

FortisWire is the C++ tunnelling protocol behind FortisNet VPN. It carries
IP packets over UDP using OpenSSL DTLS 1.2.

1. **Verify the device and gateway.** Each peer verifies the certificate chain,
   expected name and exact certificate of its counterpart. The mobile client
   asks Android Keystore or Apple’s Secure Enclave to sign the handshake.
2. **Choose the cipher.** The endpoints prefer AES-128-GCM when both report
   suitable hardware acceleration. Otherwise they use ChaCha20-Poly1305.
3. **Set up the route.** After authentication the gateway assigns a tunnel
   address. The client checks the assignment and configures the virtual
   interface, routes and DNS for the enrolled profile.
4. **Renew the session.** The client authenticates again before its time or
   packet budget expires. In the Android emulator, a single TCP connection
   stayed open through renewal with each cipher. The iOS client currently
   closes the old session before opening its replacement.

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
contribution. The standard app still uses the DTLS policy described above.
Phone, Mac and public internet speeds require separate tests.

[All seven workloads and methodology](https://github.com/FortisNet/node/blob/3c6df6e3ea6bc28f76af4a1ec0c22fe0cfa335fa/docs/benchmarks/aegis-memory/README.md) ·
[42 raw observations](https://github.com/FortisNet/node/blob/3c6df6e3ea6bc28f76af4a1ec0c22fe0cfa335fa/docs/benchmarks/aegis-memory/raw.csv)

## Connection and failover

[Follow a connection from the Flutter dashboard to the gateway](docs/connection-flow.md).
The guide includes sequence and state diagrams, the rules for choosing a
server, Android and Apple packet ownership, and tests for consecutive
failures. See the [London results](docs/gateway-handoff.md#consecutive-london-failures-17-december-2026)
for measured recovery times and limits.

## What you can try today

**Development release.** Use disposable credentials and an isolated test
gateway. Physical-device qualification, production enrollment and
independent security review remain open.

| Platform | Current support |
| --- | --- |
| [Android](DEVELOPMENT.md#local-android-test-and-renewal) | The debug app routes traffic from a disposable emulator through a Node OS gateway. Tests cover HTTPS, suspension, recovery and session renewal. |
| [iOS](ios/README.md) | Native packet tunnel extension and operator enrollment. The unsigned build and simulator checks pass. Signed iPhone routing still needs verification. |
| [Linux](DEVELOPMENT.md#direct-linux-development-client) | The isolated client exercises real routing, DNS and HTTPS through the gateway. |
| [macOS](DEVELOPMENT.md#native-macos-vpn) | Signed development app with a native packet tunnel, interactive globe and restricted London IPv4 exit. The dashboard and menu bar show 60 seconds of tunnel throughput and the current node CPU when available. Mac routing needs on-device verification. |
| [Desktop preview](DEVELOPMENT.md#offline-preview) | Explore the Flutter interface on macOS, Windows and Linux. The preview uses simulated connections and leaves system routes unchanged. |

To explore the interface on macOS from this checkout, run

```sh
flutter pub get
sh tool/build-macos-wire.sh arm64 x86_64
flutter run -d macos --dart-define=FORTISWIRE_PREVIEW=true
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
