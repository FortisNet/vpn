# Independent audit of Fortis VPN mobile continuity

Audit the current VPN working tree, including uncommitted changes. Record the
commit, diff and build mode you actually tested. Compare against the previous
implementation. Use a disposable copy for experiments. Keep the user's files
and live infrastructure unchanged. Use synthetic addresses, credentials and
traffic. Never publish personal IPs, tokens, native UUIDs or signing material.

The reported bug is that a connected user loses statistics and Original IP
after leaving the app. Independently verify which data survives. Treat a
missing observation, a disconnected tunnel and an unverified tunnel as
different states. Read docs/app-navigation.md and challenge its claims.

## Follow one session end to end

Trace Android MainActivity and FortisService, iOS TunnelManager and
PacketTunnelProvider, then lib/tunnel_status.dart, ios_vpn.dart,
android_lab.dart, mobile_dashboard.dart, tablet_dashboard.dart,
ip_details.dart, traffic_chart.dart, Service/client_history.dart,
Service/resource_history.dart, client_transfer.dart and statistics_panel.dart.
Check the top bar, footer, Visible IP popup, My Client and exported logs.
Verify that a random counter identifier has no effect on authentication,
routing, entitlement or the protection badge.

1. Record the original address with VPN off. Connect through the app, wait
   for independently verified protection, transfer known bytes both ways and
   capture counters, chart points, time, proof and the two addresses.
2. Test a short interruption, 16 seconds, 10 minutes, a quarter-hour boundary
   and over two hours. Exercise Home, lock/unlock, rapid foreground changes,
   network switch and gateway failover. Delay native status, exit proof,
   directory and origin replies across those transitions. Return stale replies
   after a different tunnel starts. No green status before fresh proof.
3. Distinguish closing a page, swiping away the app, UI process death with a
   surviving provider, force-stop, system VPN disconnect, free expiry, reboot
   and uninstall. Reopen on the same gateway with different counters. Record
   whether the service actually survived. Test both a guest and a paid user.
   Use a disposable device for destructive cases. Exercise a tunnel started
   outside the app. No automatic new bind or free-window consumption on resume.
4. Verify the pre-connect IP only comes from the same live native tunnel.
   Try missing or malformed session IDs, a lost IPC reply, account changes,
   hide-IP changes and a cold start with the VPN already active. No bypass
   requests, substitution of a gateway IP, address in persistent storage or
   leakage through logs. Check for data copied before privacy settings load.
5. Reconcile a synthetic counter sequence. Start at 10 bytes, measure 110,
   pause, resume at 910, repeat 910, then measure 920. Expect 110 measured
   bytes and 800 recovered bytes exactly once. No invented rate, CPU, loss,
   jitter, observed time or chart spike. Repeat after process recreation.
   Test decreasing counters, same or older ticks, small native elapsed time
   after long wall-clock sleep, clock changes and a new tunnel at the same IP.
6. Verify two-hour transfer and seven-day usage bounds. Check old cache
   migration, malformed files, eviction, interrupted writes, low storage,
   startup races, disabling during a write, and re-enabling. Confirm process
   CPU and memory minute samples remain RAM-only. Document unrecoverable gaps.

## Evidence and output

Run flutter analyze --no-pub, flutter test --no-pub -r expanded,
sh tool/test-direct-windows.sh, Android :app:testDebugUnitTest and
sh tool/test-ios-isolated.sh where available. Add independent regression cases
on the disposable copy. Test actual backgrounding on dedicated Android and
iPhone hardware if available. A mocked lifecycle or simulator cannot prove a
real OS kept the tunnel alive.

Return a release verdict, a matrix of expected and actual results by platform,
and findings ordered by severity with file and line, reproduction steps,
smallest safe fix and regression test. List commands, counts, skipped tests,
device and OS versions. Separate reproduced failures from code inspection,
expected privacy limits and anything untested.

## Stage 3.20 regression checks

- Drop both the first write and the first read in separate runs. Distinguish
  an empty acknowledgement from a timeout. Hang a request past three seconds,
  then deliver it after a new session has started. Check the one, two and
  four second backoff and its foreground reset. There must be no retry loop.
- Hold Android's permission dialog open, decline, change networks and start
  from system settings. Repeat with an IPv6-only address and an accepted
  in-app start. Check Android API 28 and iOS provider message 6. The initial
  protection label must remain unverified until status arrives.
- Delay the privacy setting read. Open the IP dialog during a tunnel drop,
  hide the address during a delayed reply, then unhide it. Check that the
  provider never restores a successfully erased address for that session.
- Stop the UI before and after its first automatic checkpoint. Exercise two
  gaps in one quarter hour and a query starting between them. Repeat with
  17 gaps, check bounded storage and verify the conservative merge.
- Run the Android lifecycle lab with a fresh gateway. Preserve strict
  counts alongside the application verdict. For DNS over TLS inspect any
  close retransmissions and resets. Verify that outgoing payload, new TCP
  connections, and unmatched resets still fail. Use capture_start and
  capture_end from the results for exact offline replay with the lab
  resolver list. Never upload raw packet captures.
