# Node OS IPv4 exit mode for vpn

> Historical planning document. The previous tunnel and enrollment design is retired. See [current FortisWire diagnostics](DEVELOPMENT.md#fortiswire-diagnostics) and the [qualification plan](https://github.com/FortisNet/fortiswire/blob/main/docs/security/fortiswire-qualification.md).

This document tracks an opt-in, full-tunnel IPv4 exit for `vpn`. New installations and upgrades default to HTTPS-only WireGuard access in the server implementation. Exit mode reuses `fortis-wg0`, the existing UDP endpoint, server keys, device enrollment, and peer leases. The first release uses dedicated exit nodes and grants exit access to every active lease on an enabled node. Nodes that serve HTTPS-only devices should keep exit mode disabled. Supporting both kinds of peer on one exit node would require a separate per-lease authorization policy.

## Implementation status

The Node and Node OS changes for IPv4 exit mode are implemented, pushed, and
on `develop` in both repositories. Each branch includes the latest merged
HTTPS changes from `main`. Review for `main` and release are pending.
[Node develop at `ac6af4c`](https://github.com/FortisNet/node/commit/ac6af4c24926779eb8bc4867d796e3b923856f96) ·
[Node OS develop at `78b9311`](https://github.com/FortisNet/node-os/commit/78b9311f1edfc62c9ae57bb45d9bab640a2be59c)

| Area | Status |
| --- | --- |
| Node OS configuration and forwarding | Implemented in `e782c62` for dedicated native Node OS VMs. The operator enables IPv4 forwarding and selects the uplink and one or two public IPv4 DNS resolvers. Node OS reports exit readiness, applies lease-scoped forwarding and NAT, filters disallowed destinations, and restores HTTPS-only access when exit mode is disabled. Docker deployments use the HTTPS-only profile. |
| Node enrollment API | Implemented in `d8a7321`. A ready exit supplies an optional `exitProfile` with `allowedIps: ["0.0.0.0/0"]` and `dns`. The top-level `allowedIps` remains the private HTTPS route. The OpenAPI contract covers the optional profile. |
| Server verification | Node OS passed local `make verify` and Node passed local `make lean-verify`. The isolated IPv4 exit smoke scenario covers the native firewall rules, NAT, DNS, lease expiry on an established connection, revocation, disabling exit mode, and firewall recovery. |
| App and staging | Pending. `vpn` still needs to consume `exitProfile` and qualify routing, DNS, IPv6 blocking, and disconnect behavior on its supported platforms. Real public IPv4 egress still needs a staging check. |

## Remaining work and rollout plan

1. **Review the server changes for `main`.** Open both PRs from
   `develop` and run the full verification gates on the reviewed versions.
   Run the WireGuard smoke test
   in HTTPS-only and `--ipv4-exit` modes with the matching Node and Node OS
   builds. Confirm that the default stays HTTPS-only and that a ready exit
   returns the optional profile on enrollment, retry, and delegated renewal.
2. **Integrate full-tunnel connections in `vpn`.** Extend
   [WireGuard enrollment](lib/Service/wireguard_enrollment.dart) to validate
   the optional `exitProfile`. Test absent, valid, and malformed profiles.
   Require a valid profile when the user requests an internet VPN and
   preserve the private HTTPS route for HTTPS-only use. Connect the
   [VPN service interface](lib/Service/vpn_service.dart) to a real platform
   backend. Verify that the backend routes IPv4 and DNS through the tunnel,
   keeps the WireGuard UDP endpoint reachable on the underlying network,
   blocks direct IPv6 during the session, and prevents direct traffic after
   an unexpected disconnect or lease expiry. Test delegated renewal,
   operator-managed expiry, revocation, Wi-Fi changes, and sleep and resume
   on each platform selected for release.
3. **Qualify a dedicated staging VM.** Build a Node OS disk image with
   the matching signed Node release. Enable the exit on a staging VM and
   use a controlled public responder to verify that the client reaches the
   internet from the VM's public uplink IPv4 address. Check DNS resolution,
   large transfers across the deployment's MTU, and blocked access to
   metadata and management addresses. Repeat expiry, revocation, firewall
   reload, and exit disable with an open connection. Confirm the host
   returns to HTTPS-only access when exit mode is disabled.
4. **Release the paired builds and enable the exit on dedicated hosts.**
   Publish the signed Node and Node OS releases after review and staging
   pass. Keep exit mode disabled by default. Enable it on the dedicated VM
   pilot after checking the configured uplink, DNS resolvers, and readiness
   in `fortis wireguard status`. Use `fortis wireguard set EXIT_IPV4 0` to
   withdraw exit access and restore HTTPS-only service if the pilot needs
   to be rolled back.

## Related HTTPS work

The inbound HTTPS change merged into `main` in both server repositories.
It sets a TLS 1.3 minimum and a preference
for `X25519MLKEM768` with classical fallback for TLS 1.3 clients. Local tests
confirmed TLS 1.2 rejection. Hybrid-only enforcement and ML-DSA authentication
through Merkle Tree Certificates remain pending.
[Node PR #17](https://github.com/FortisNet/node/pull/17) ·
[Node OS PR #34](https://github.com/FortisNet/node-os/pull/34)

## HTTPS-only baseline

- The helper installs each device's assigned `/32` as that peer's server-side `AllowedIPs`. The enrollment response advertises the node's private HTTPS `/32` to the client. [WireGuard helper](../node-os/orchestrator/wireguard.cpp) · [Lease handling](../node-os/orchestrator/wireguard_leases.cpp)
- The helper's nftables `vpn_forward` chain drops forwarded packets entering or leaving `fortis-wg0`. The native host firewall also has a default-drop forward chain. Both must allow the intended traffic. [Host firewall](../node-os/image/files/nftables.nft) · [nftables verdict semantics](https://netfilter.org/projects/nftables/manpage.html)
- Peer verdict maps enforce lease deadlines and per-peer and aggregate traffic limits in the kernel. The smoke test already pauses the helper across a deadline to prove that private HTTPS access expires even while a peer remains installed. [WireGuard smoke test](../node-os/tests/wireguard_smoke.py)

## 1. Add host configuration and lifecycle handling

The IPv4 exit implementation requires the native Node OS firewall in a VM.
The container configuration notes below describe considerations for any future
Docker exit support.

- Add `FORTIS_NATIVE_WIREGUARD_EXIT_IPV4` with default `0`. Require an explicit `FORTIS_NATIVE_WIREGUARD_EXIT_UPLINK` and one or more reachable IPv4 DNS resolvers when enabled. Validate settings through the existing `Options`, supervisor configuration, and `fortis wireguard set` paths. Document first-boot and Docker settings, including how to identify the uplink in the namespace that owns `fortis-wg0`. Reject loopback, the WireGuard interface itself, and unresolved uplinks.
- Enable `net.ipv4.ip_forward` in that namespace through host startup configuration or the container runtime's namespace sysctl. Check the effective value when the helper starts or reloads. Keep forwarding configuration under the deployment's control because other services can depend on it. Confirm the selected image and runtime provide conntrack, nftables NAT and masquerading. In Docker, also account for the outer host's container forwarding policy and any second layer of NAT. [Linux forwarding settings](https://docs.kernel.org/networking/ip-sysctl.html#ip-forward)
- Report whether exit mode is configured and ready in operator status. Advertise an exit profile only after forwarding and firewall setup succeeds. If setup fails, keep forwarding closed and report why. Treat mode and uplink changes as policy reconfiguration, using the existing restart and lease restoration path if needed. On disable, remove forward allowances and NAT for the tunnel while retaining the HTTPS-only behavior. Check recovery after a firewall reload or helper restart and ensure that missing rules cannot leave an open forwarding path.

## 2. Build the IPv4 forwarding path

1. In the helper's `SetupFirewall()`, admit IPv4 packets entering `fortis-wg0` only when they are headed through the configured uplink to an allowed destination and their source matches an active lease in `peer_in`. For return traffic, require the reverse interface pair and conntrack state `established` or `related`, then check the destination against `peer_out`. Run the lease and bandwidth checks on every packet, including packets in connections established before expiry. Keep the explicit drops for other forwarded traffic involving `fortis-wg0`.
2. Add a `wireguard_forward` hook to the default-drop native host forward chain, following the existing input/output hook pattern. Populate it together with the helper's rules and require the same interface scope and return-state constraints. Use a design where a missing helper table leaves the host's hook closed to tunnel traffic. For example, require an internal packet mark set only by a successful helper lease check, and reserve that mark separately from the WireGuard socket's `FWMARK`. Clear the reserved mark before classifying forwarded tunnel traffic and require it in the later host hook. Integrate the new hook with teardown and firewall reconciliation. For container deployments that lack the native host chain, install an equivalent independent forwarding guard in the tunnel namespace or keep exit mode unavailable there.
3. Restrict exit destinations to public IPv4. Block the tunnel subnet, private and link-local ranges, loopback, multicast and other non-public destinations, cloud metadata, and any deployment-specific management networks, including internal networks that use public address space. Apply destination checks after any destination NAT that could redirect a public-looking address to a private service. Keep the existing host input policy for tunneled HTTPS. Preserve related ICMP needed for path MTU discovery and verify that large transfers work on the deployment's uplink.
4. Add an IPv4 `postrouting` source NAT rule scoped to packets from `fortis-wg0`, the allocated tunnel subnet, and the selected uplink. Use masquerading for an uplink with a dynamic address. Keep the server-side WireGuard `AllowedIPs` as each peer's assigned `/32`; `0.0.0.0/0` belongs in the **client** profile. [WireGuard cryptokey routing](https://www.wireguard.com/#cryptokey-routing)
5. Reuse the per-direction lease verdict maps and aggregate counters. Check that renewals update deadlines for HTTPS and forwarded traffic together and that revoke, block, restart, and address reuse preserve isolation. Clear or isolate old conntrack entries on lease address reuse so state from an old subscriber cannot be delivered to a new one. Review the existing peer and aggregate byte limits and outer UDP packet limits before throughput testing. Keep HTTPS-only defaults in place and document any exit-node tuning. [WireGuard operating guide](../node-os/docs/wireguard.md)

## 3. Supply the client profile

Keep the existing `POST /api/v1/wireguard/peers` authentication, approval or delegated enrollment, renewal, and response fields. A backwards-compatible design is to add an optional `exitProfile` containing `allowedIps: ["0.0.0.0/0"]` and a list of IPv4 DNS resolver addresses. Leave the top-level `allowedIps` as the private HTTPS `/32` for existing clients. `vpn` should require the exit profile for an internet VPN connection and use its route and DNS settings. Apply the same profile on successful enrollment retries and renewals. Update the OpenAPI contract and regenerate the published API description. Verify both HTTPS-only and exit responses through the node API. [Lease JSON](../node-os/orchestrator/wireguard_leases.cpp) · [Enrollment handler](../node/src/operations/operations_routes.cpp) · [OpenAPI contract](../node/contracts/openapi.base.yaml)

Resolve the WireGuard endpoint before applying the default route and keep its UDP transport on the underlying network using the platform VPN API or policy routing. Use DNS through the tunnel and block direct IPv6 during the IPv4-only session. Use the platform's traffic-blocking controls during unexpected disconnects, including lease expiry, so the device cannot silently fall back to its regular internet connection. Renew before expiry where delegated renewal is available, and handle operator-managed expiry as a disconnect. Verify routing, DNS, and blocking on each supported OS, including Wi-Fi changes and sleep/resume.

## 4. Extend the WireGuard smoke test

Keep the existing HTTPS-only scenario and add an exit-enabled scenario in [`wireguard_smoke.py`](../node-os/tests/wireguard_smoke.py). Exercise the signed release and real enrollment endpoint in both scenarios.

1. Put a controlled HTTP responder behind a separate test uplink. Use an isolated test network with a destination address allowed by the production egress policy and no path from the client to that responder except through the node. Keep the WireGuard endpoint reachable on the client underlay. Avoid depending on a third-party public IP service for the automated test. If the test uses a simulated internet destination, confirm actual public egress separately on a staging exit with a controlled public responder.
2. In HTTPS-only mode, verify the legacy response and working tunneled HTTPS. Deliberately add a route to the responder through the tunnel and confirm that the node blocks it. This tests server enforcement even if a client installs wider routes.
3. In exit mode, apply the returned full-tunnel route and verify that the responder receives a request and sees the node's test uplink IP as the source. Run the responder outside the node so a successful request proves forwarding, not local host access. Check that disallowed destinations and unsolicited inbound connections remain blocked, and that a private HTTPS health check still works. Add a DNS responder check if the scenario supplies a controlled resolver.
4. Use a short lease and open a TCP stream to the responder. Exchange flushed application data before the deadline, then pause the WireGuard helper with `SIGSTOP`. Wait for the advertised `expiresAtMs` plus a small scheduling margin. Confirm the peer still exists in `wg show`, a new request fails, and sending fresh data over the existing stream receives no response. This catches an `established` shortcut in either forwarding path. Resume the helper in `finally`, verify peer removal and continued public node health, and check that a newly authorized lease can use the exit again.
5. Check explicit revocation and exit-mode disable with an open connection, and verify recovery after firewall reload. In the native firewall configuration, exercise both nftables tables. Keep fixture cleanup in `finally` and print routing, rule counters and responder diagnostics on failure, with keys and tokens omitted.

## Client technology

Use Flutter and Dart for UI, server selection, HTTPS enrollment and connection state. Expose a small native plugin API for connect, disconnect and status events. Each native backend should own the tunnel lifecycle, platform permissions, routing, secure key storage and traffic-blocking behavior. The native WireGuard backend moves packets independently of the Flutter UI, so Flutter is outside the throughput-critical path. C++ is useful for Windows service integration if needed. A C++ client would still need platform-specific VPN integrations. [Flutter platform channels](https://docs.flutter.dev/platform-integration/platform-channels) · [WireGuard embedding guide](https://www.wireguard.com/embedding/)

| Platform | Tunnel integration |
| --- | --- |
| Android | Kotlin plugin plus Android `VpnService` and the WireGuard Android tunnel library. |
| iOS and macOS | Swift plugin plus an entitled Network Extension packet tunnel using WireGuardKit. |
| Windows | Native plugin communicating with a privileged service using WireGuard's embeddable tunnel service. |
| Linux | NetworkManager D-Bus using the kernel WireGuard interface on supported distributions. Validate dependency and privilege handling when selecting the supported distributions. |

[Android VpnService](https://developer.android.com/reference/android/net/VpnService.html) · [Apple packet tunnel provider](https://developer.apple.com/documentation/networkextension/nepackettunnelprovider) · [NetworkManager WireGuard settings](https://networkmanager.dev/docs/api/latest/settings-wireguard.html)
