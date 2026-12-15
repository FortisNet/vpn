[![FortisNet](assets/fortisnet-lockup-black.svg)](https://fortisnet.io)

> *People and AI agents will work across borders, services and networks.
> They need a shared foundation for identity, resources, value and
> verifiable results. FortisNet is building toward that foundation.*

# FortisNet VPN

**A high-performance VPN built for AI agents and humans.**

FortisNet VPN connects a device or an application to a gateway you choose.
[FortisWire](https://github.com/FortisNet/node/blob/vpn/docs/FortisWire.md)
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

[Protocol specification](https://github.com/FortisNet/node/blob/vpn/docs/protocol/specification.md) ·
[Threat model](https://github.com/FortisNet/node/blob/vpn/docs/security/threat-model.md) ·
[Mobile test results](https://github.com/FortisNet/node/blob/vpn/docs/benchmarks/mobile-dual/README.md)

## FortisNet Node OS and the Linux kernel

FortisNet Node OS is a Linux operating system designed to run nodes for
[FortisNet Blockchain](https://blockchain.fortisnet.io/). It handles node
installation, signed updates and recovery. An operator can run a FortisWire
gateway alongside node services.

The gateway uses networking built into the **Node OS kernel**. Linux
provides the TUN virtual interface, UDP sockets, routing, firewall rules
and optional packet offloads. The **FortisWire process runs in userspace**
and handles authentication, encryption and session renewal. It requires
neither a WireGuard driver nor a custom kernel module. The stock image
starts with the VPN gateway disabled.

[Kernel integration](https://github.com/FortisNet/node-os/blob/fortiswire/remove-wireguard/docs/fortiswire-kernel-check.md) ·
[Gateway setup and tests](https://github.com/FortisNet/node-os/blob/fortiswire/remove-wireguard/tools/fortiswire/README.md)

## Where FortisWire outperformed WireGuard

**FortisWire delivered 2.63× the throughput of native Linux WireGuard
with 43% lower estimated CPU use** in a mixed workload with 64 packets
in flight. The test alternated direction and varied packet sizes from
64 to 1,400 bytes.

| Mixed packet bursts | FortisWire | Kernel WireGuard |
| --- | ---: | ---: |
| Inner IPv4 throughput | **2.519 Gb/s** | 0.957 Gb/s |
| Estimated busy CPU cores | **1.61** | 2.81 |
| Time to deliver a whole burst at the 99th percentile | **162 µs** | 468 µs |
| Additional container memory | 7.18 MiB | **1.11 MiB** |

The Linux benchmark worker can combine up to four queued packets into
one encrypted record. That spreads the cost of encryption and framing
across several packets. The benefit depends on the workload. WireGuard
used less measured memory and sent fewer bytes for a single 64-byte packet.

These are medians of three trials on one ARM64 Linux VM with a 1,420-byte
inner MTU. CPU estimates include both endpoints and the traffic generator.
The mobile tunnel sends one packet per record. The results describe the
Linux test and cannot predict phone speeds or establish a global VPN ranking.

[All seven workloads and methodology](https://github.com/FortisNet/node/blob/vpn/docs/benchmarks/recheck/README.md) ·
[42 raw observations](https://github.com/FortisNet/node/blob/vpn/docs/benchmarks/recheck/raw.csv)

## What you can try today

**Development release.** Use disposable credentials and an isolated test
gateway. Physical-device qualification, production enrollment and
independent security review remain open.

| Platform | Current support |
| --- | --- |
| [Android](DEVELOPMENT.md#local-android-test-and-renewal) | The debug app routes traffic from a disposable emulator through a Node OS gateway. Tests cover HTTPS, suspension, recovery and session renewal. |
| [iOS](ios/README.md) | Native packet tunnel extension and operator enrollment. The unsigned build and simulator checks pass. Signed iPhone routing still needs verification. |
| [Linux](DEVELOPMENT.md#direct-linux-development-client) | The isolated client exercises real routing, DNS and HTTPS through the gateway. |
| [macOS](DEVELOPMENT.md#native-macos-vpn) | Signed development app with a native packet tunnel and restricted London IPv4 exit. Mac routing needs on-device verification. |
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
