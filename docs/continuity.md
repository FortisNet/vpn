# FortisWire continuity and rollout

Implementation notes for the [end-user audit](end-user-audit.md), 15 December 2026.
This is a historical rollout snapshot. See the [current client flow](connection-flow.md) and [gateway measurements](gateway-handoff.md) for subsequent changes.

## What changes for users

* Managed Android and Apple tunnels start a same-gateway replacement at the
  renewal signal. The incumbent can still carry traffic during authentication.
  Android parks the old adapter reader after the authenticated slot offer and
  grants the new reader. Apple uses distinct sockets and changes the packetFlow
  owner on its serial queue at readiness. The shared gateway requires both
  grants. The existing session expiry and revocation checks still apply.
  Failure after relinquishing the old reader can require a reconnect. Device
  certificate rotation is a separate operation and can still interrupt flows.
* Android preserves elapsed time and accumulates traffic across planned
  handovers. Counters from a worker that died unexpectedly can be lost.
  Android 12+ watches the best validated underlying network. Apple observes
  changes of interface type. Each waits 350 ms to suppress duplicate events.
  Reconnecting to a different exit may change the source IP and reset TCP.
* Before ranking, the app intersects the list with signed device permissions.
  A full gateway stays visible to a device with a reservation. A missing
  load sample ranks behind measured alternatives during native recovery.
  Multi-peer recovery retries a previously attempted peer only if it is
  still eligible. If the directory is unavailable or no peer qualifies,
  routes stay installed during recovery. Android caps the retry delay at
  30 seconds and stops on credential rejection or verification failure.
  The device still has to authenticate. A directory entry never authorizes a device.
* On managed Android and iOS, a new association invalidates previous exit
  proof. A fresh HTTPS request to /api/nodes must report the expected IPv4.
  A different observed address and an unavailable verifier produce different
  warnings. Foreground checks renew after about 60 seconds and retry failures
  after about 10 seconds. This requires the gateway and public exit IPv4 to
  match. Separate outbound NAT addresses need a signed mapping. This single
  path test cannot rule out leaks on other routes.
* The Android release app exposes system VPN settings for optional Always-on
  and Block connections without VPN. The user must enable them. Verify
  enrollment before enabling lockdown. Windows and Linux remain previews.
* Apple now uses the same startup MTU hint as Android, reserving 80 bytes
  and clamping to 1280–1420. Unknown links default to 1420. A 1280-byte
  outer link may still require fragmentation. This is not path MTU discovery.
  Worker and Apple adapter pressure are counted locally without retaining
  payloads. Current batching, idle timers and shipping suites are unchanged.

## Operator sequence and evidence

1. Review the [gateway profiles](../../node-os/docs/fortiswire-managed-gateway.md)
   and [health checks](../../node-os/tools/fortiswire/discovery/README.md).
   The web profile is restricted. Enable internet service explicitly only
   after checking the policy. Stage the v3 directory reader before senders.
2. Qualify the shared managed gateway first. Corrupting one grant should
   disable that slot and preserve unrelated sessions. Test each supported
   previous client and server, then reverse their versions and test rollback.
   The [CI workflow](../.github/workflows/continuity.yml) pins the matching
   Node transport revision. Update the pin with every transport release.
   Run the Linux harness separately as described in the audit.
3. From clean sibling checkouts after a reproducible build, use Python 3.11+
   to record the actual candidate files. Retain the manifest with the
   run results outside the source tree. It records hashes, not provenance
   or a signature.

```sh
python3 tool/compatibility.py --release --image "$IMAGE" --gateway "$GATEWAY" --app "$APP" > "$EVIDENCE/compatibility.json"
```

The isolated Linux handover run measured 2.57 and 2.21 ms from the park
request through a verified echo on one continuous TCP stream. These two
observations exclude candidate preparation. The separate 210-second test
verified continued delivery after the native renewal signal. Neither test
measures a full day of device traffic.

Before rollout, complete the audit's 24-hour mixed-flow soak, physical
network transitions, positive-control leak captures, certificate rollover,
energy and duplex tests. Exercise the canary through a real enrolled slot,
validate issuer capacity, then test loss of each dependency. Qualify a
separately signed opt-in image across boot, reboot and rollback. Keep
authenticated path-size probing, new idle timing and cipher default changes
behind separate interoperability and performance reviews.
