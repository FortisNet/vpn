import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'palette.dart';
import 'Service/node_load.dart';
import 'country_header.dart';
import 'desktop_tray.dart';
import 'Service/mac_tunnel.dart';

class DiscoveryDashboard extends StatefulWidget {
  const DiscoveryDashboard({
    super.key,
    this.tray,
    this.fetch = fetchDirectory,
    this.tunnel = const MacTunnel(),
  });
  final DesktopTray? tray;
  final MacTunnel tunnel;
  final Future<DirectorySnapshot> Function() fetch;

  @override
  State<DiscoveryDashboard> createState() => _DiscoveryDashboardState();
}

class _DiscoveryDashboardState extends State<DiscoveryDashboard> {
  DirectorySnapshot? snapshot;
  Timer? refresh;
  String? message;
  bool busy = false;
  DateTime? updated;
  RegisteredNode? selected;
  Timer? polling;
  String state = 'checking';
  String? gateway;
  String? failure;
  final collapsed = <String>{};
  bool changing = false;
  bool querying = false;
  int generation = 0;

  bool get active => gateway != null;
  String? switching;
  bool get stopping => state == 'disconnecting';
  bool get verified =>
      state == 'connected' && active && snapshot?.clientIp == gateway;
  bool get canConnect =>
      state == 'disconnected' &&
      !changing &&
      !busy &&
      selected?.vpnReady == true &&
      snapshot?.nodes.contains(selected) == true;

  String get label => switch (state) {
    'connected' =>
      verified
          ? 'VPN connected'
          : busy
          ? 'Checking exit IP…'
          : 'Exit IP unverified',
    'connecting' => 'Connecting…',
    'recovering' => 'Reconnecting…',
    'disconnecting' => 'Disconnecting…',
    'disconnected' => 'VPN disconnected',
    'checking' => 'Checking VPN…',
    _ => 'VPN status unavailable',
  };

  void scheduleStatus() {
    polling?.cancel();
    final delay = switch (state) {
      'disconnected' => 30,
      'connected' => 5,
      _ => 2,
    };
    polling = Timer.periodic(Duration(seconds: delay), (_) => poll());
  }

  void transition(String next, String? ip) {
    if (state == next && gateway == ip) return;
    final refreshIp = active || ip != null;
    setState(() {
      if (next == 'disconnected' && active && !stopping) {
        failure = 'The VPN stopped. Check the test network and retry.';
      }
      if (ip != null) failure = null;
      state = next;
      gateway = ip;
      if (refreshIp) {
        generation++;
        snapshot = null;
        busy = false;
      }
    });
    scheduleStatus();
    if (refreshIp) unawaited(load());
  }

  Future<void> poll() async {
    if (querying || changing) return;
    querying = true;
    final epoch = generation;
    final reply = await widget.tunnel.call('status');
    querying = false;
    if (!mounted || changing || epoch != generation || reply == 'busy') return;
    final parts = reply.split(' ');
    if (parts.length == 2 &&
        const {
          'connected',
          'connecting',
          'disconnecting',
          'recovering',
        }.contains(parts.first)) {
      transition(parts.first, parts.last);
    } else if (const {
      'installed',
      'unconfigured',
      'disconnected',
    }.contains(reply)) {
      transition('disconnected', null);
    } else {
      transition('unknown', gateway);
    }
  }

  Future<void> switchTo(RegisteredNode node) async {
    if (switching != null ||
        busy ||
        changing ||
        state != 'connected' ||
        node.ip == gateway) {
      return;
    }
    final before = generation;
    setState(() {
      switching = node.ip;
      failure = null;
    });
    try {
      await load();
      if (!mounted ||
          generation != before ||
          changing ||
          state != 'connected') {
        return;
      }
      if (selected?.location != node.location ||
          snapshot?.nodes.any(
                (n) =>
                    n.id == node.id &&
                    n.ip == node.ip &&
                    n.location == node.location &&
                    n.vpnReady &&
                    n.age < 30,
              ) !=
              true) {
        setState(() => failure = 'Server no longer available.');
        return;
      }
      final result = await widget.tunnel.call('switch', node.ip);
      if (!mounted || generation != before || changing || stopping) return;
      if (result == 'switched') {
        transition('connected', node.ip);
      } else {
        setState(() => failure = 'Switch failed. Checking the current exit…');
        await poll();
        if (mounted && before == generation && state == 'connected') {
          setState(() => failure = 'Switch failed. Current gateway · $gateway');
        }
      }
    } finally {
      if (mounted) setState(() => switching = null);
    }
  }

  Future<void> connectCountry(String country) async {
    if (changing || busy || state != 'disconnected') return;
    final before = generation;
    await load();
    if (!mounted ||
        before != generation ||
        active ||
        changing ||
        snapshot == null) {
      return;
    }
    final best = leastBusy(snapshot!.nodes, country);
    setState(() {
      selected = best;
      failure = best == null
          ? 'No current CPU samples for $country. Select a server directly.'
          : null;
    });
    if (best != null) await change(true);
  }

  Future<void> change(bool start) async {
    if (changing || (start ? !canConnect : !active || stopping)) return;
    if (start &&
        DateTime.now().difference(updated!).inSeconds + selected!.age >= 30) {
      final node = selected!;
      final before = generation;
      await load();
      if (!mounted ||
          before != generation ||
          !canConnect ||
          node.id != selected!.id ||
          node.ip != selected!.ip) {
        return;
      }
    }
    final ip = start ? selected!.ip : gateway!;
    setState(() {
      changing = true;
      failure = null;
    });
    final response = await widget.tunnel.call(
      start ? 'connect' : 'disconnect',
      start ? ip : null,
    );
    if (!mounted) return;
    setState(() => changing = false);
    if (response == 'connecting' || response == 'disconnecting') {
      transition(response, ip);
      return;
    }
    setState(
      () => failure = switch (response) {
        'wrongGateway' => 'The signed profile is for a different gateway.',
        'denied' => 'macOS did not allow the VPN configuration.',
        'enrollmentFailed' =>
          'Enrollment failed. Check the approved network and test slots.',
        'busy' => 'macOS is busy. Try again.',
        _ => 'Could not change the VPN. Check macOS VPN settings.',
      },
    );
    await poll();
  }

  @override
  void initState() {
    super.initState();
    unawaited(widget.tray?.start((_) => change(!active)));
    unawaited(load());
    unawaited(poll());
    widget.tunnel.listen(poll);
    scheduleStatus();
    refresh = Timer.periodic(directoryRefreshInterval, (_) => load());
  }

  @override
  void dispose() {
    refresh?.cancel();
    polling?.cancel();
    widget.tunnel.listen(null);
    widget.tray?.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (busy) return;
    final epoch = generation;
    setState(() => busy = true);
    DirectorySnapshot? next;
    String? error;
    try {
      next = await widget.fetch();
    } on DirectoryRestricted {
      error =
          'This test directory is restricted. Retry from the approved network.';
    } catch (_) {
      error =
          'Could not reach the node directory. Check your network and refresh.';
    }
    if (!mounted || epoch != generation) return;
    setState(() {
      final prior = selected;
      if (active) {
        selected = next?.nodes.where((n) => n.ip == gateway).firstOrNull;
      } else {
        selected = next?.nodes
            .where((n) => n.id == prior?.id && n.ip == prior?.ip && n.vpnReady)
            .firstOrNull;
        if (prior == null &&
            next?.nodes.length == 1 &&
            next!.nodes.single.vpnReady) {
          selected = next.nodes.single;
        }
      }
      snapshot = next;
      message = error;
      updated = DateTime.now();
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = snapshot;
    final tray = widget.tray;
    if (tray != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          tray.update(
            TraySnapshot(
              nodes: const [],
              connected: null,
              systemVpn: true,
              busy: changing || stopping || (!active && !canConnect),
              linkActive: active,
              exitVerified: verified,
              linkStatus: label,
              error: failure,
            ),
          ),
        );
      });
    }
    const muted = TextStyle(color: Palette.secondary);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 18),
            child: Column(
              children: [
                Row(
                  children: [
                    Image.asset(
                      'assets/fortis_mark.png',
                      width: 32,
                      height: 32,
                    ),
                    const SizedBox(width: 12),
                    const Text(
                      'Fortis VPN',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    Icon(
                      Icons.shield_outlined,
                      color: verified ? Palette.accent : Palette.muted,
                      size: 19,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      style: TextStyle(
                        color: verified ? Palette.accent : Palette.muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Palette.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Palette.line),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Your Mac’s public IP', style: muted),
                            const SizedBox(height: 8),
                            SelectableText(
                              data?.clientIp ?? '—',
                              style: const TextStyle(
                                fontSize: 30,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text(
                            'vpn.fortisnet.io',
                            style: TextStyle(color: Palette.accent),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            data == null
                                ? 'Test directory'
                                : 'Updated ${updated.toString().substring(11, 19)} · Every 2 minutes',
                            style: muted,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text(
                      'Registered nodes',
                      style: TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: busy ? null : load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ListView(
                    children: [
                      if (busy) const LinearProgressIndicator(minHeight: 2),
                      if (message != null)
                        Text(
                          message!,
                          style: const TextStyle(color: Palette.muted),
                        ),
                      if (data != null && data.nodes.isEmpty)
                        const Text(
                          'No nodes have checked in during the last 90 seconds.',
                          style: muted,
                        ),
                      for (final group in byCountry(
                        data?.nodes ?? const <RegisteredNode>[],
                      ).entries) ...[
                        CountryHeader(
                          name: group.key,
                          nodes: group.value,
                          desktop: true,
                          expanded: !collapsed.contains(group.key),
                          onToggle: () {
                            setState(() {
                              if (!collapsed.add(group.key)) {
                                collapsed.remove(group.key);
                              }
                            });
                            if (!collapsed.contains(group.key)) {
                              unawaited(load());
                            }
                          },
                          onConnect:
                              !changing &&
                                  !busy &&
                                  state == 'disconnected' &&
                                  group.value.any((s) => s.vpnReady)
                              ? () => connectCountry(group.key)
                              : null,
                        ),
                        if (!collapsed.contains(group.key))
                          for (final n in group.value)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Material(
                                color: selected?.id == n.id
                                    ? Palette.surface
                                    : Palette.sidebar,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(
                                    color: selected?.id == n.id
                                        ? Palette.accent
                                        : Palette.line,
                                  ),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: !n.vpnReady || active || changing
                                      ? null
                                      : () => setState(() {
                                          selected = n;
                                          failure = null;
                                        }),
                                  child: Padding(
                                    padding: const EdgeInsets.all(18),
                                    child: Row(
                                      children: [
                                        Icon(
                                          selected?.id == n.id
                                              ? Icons.radio_button_checked
                                              : Icons.radio_button_off,
                                          color: Palette.accent,
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                n.location,
                                                style: const TextStyle(
                                                  fontSize: 17,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              const SizedBox(height: 5),
                                              Text(n.id, style: muted),
                                            ],
                                          ),
                                        ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              const Text(
                                                'Node IP',
                                                style: muted,
                                              ),
                                              const SizedBox(height: 5),
                                              Text(
                                                n.ip,
                                                style: const TextStyle(
                                                  fontSize: 17,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (state == 'connected' &&
                                            n.vpnReady &&
                                            gateway != n.ip &&
                                            selected?.location == n.location)
                                          TextButton(
                                            onPressed:
                                                switching != null ||
                                                    busy ||
                                                    changing
                                                ? null
                                                : () => switchTo(n),
                                            child: Text(
                                              switching == n.ip
                                                  ? 'Switching…'
                                                  : 'Switch',
                                            ),
                                          ),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          children: [
                                            Text(
                                              n.vpnReady
                                                  ? 'FortisWire'
                                                  : 'Discovery only',
                                              style: TextStyle(
                                                color: n.vpnReady
                                                    ? Palette.accent
                                                    : Palette.muted,
                                              ),
                                            ),
                                            const SizedBox(height: 5),
                                            Text(
                                              '${n.loadLabel} · ${n.age}s at refresh',
                                              style: muted,
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        failure ??
                            (active
                                ? verified
                                      ? 'Verified exit · $gateway'
                                      : 'Expected exit · $gateway'
                                : null) ??
                            (selected == null
                                ? 'Select a test node'
                                : 'Selected · ${selected!.location}'),
                        style: TextStyle(
                          color: failure != null
                              ? Palette.muted
                              : Palette.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(158, 46),
                        backgroundColor: Palette.accent,
                        foregroundColor: Palette.darkInk,
                      ),
                      onPressed:
                          changing || stopping || (!active && !canConnect)
                          ? null
                          : () => change(!active),
                      icon: const Icon(Icons.power_settings_new),
                      label: Text(
                        changing
                            ? 'Please wait…'
                            : stopping
                            ? 'Disconnecting…'
                            : active
                            ? 'Disconnect'
                            : 'Connect',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text(
                  'Connect routes Mac internet traffic and DNS through the selected node. This test gateway blocks IPv6. Disconnect to restore normal routing.',
                  style: muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
