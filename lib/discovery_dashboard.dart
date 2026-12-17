import 'diagnostics.dart';
import 'account.dart';

import 'dart:async';
import 'dart:io' show HttpException, SocketException;

import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';
import 'traffic_chart.dart';
import 'network_globe.dart';
import 'Service/vpn_service.dart';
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
  int? _activation;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final version = AccountGate.activationVersion(context);
    if (_activation != null && _activation != version) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || active || changing) return;
        generation++;
        busy = false;
        unawaited(load());
      });
    }
    _activation = version;
  }

  final history = TrafficHistory();
  String search = '';
  Timer? refresh;
  void scheduleRefresh() {
    refresh?.cancel();
    refresh = Timer.periodic(
      state == 'connected'
          ? const Duration(seconds: 15)
          : directoryRefreshInterval,
      (_) => load(),
    );
  }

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
    diagnostics.tunnelState(next);
    final refreshIp = active || ip != null;
    final afterDisconnect = stopping && next == 'disconnected';
    _update(() {
      if (next == 'disconnected' && active && !stopping) {
        failure = 'The VPN stopped. Check the test network and retry.';
      }
      if (ip != null) failure = null;
      history.clear();
      state = next;
      gateway = ip;
      if (refreshIp) {
        generation++;
        snapshot = null;
        message = null;
        updated = null;
        busy = false;
      }
    });
    scheduleStatus();
    scheduleRefresh();
    if (refreshIp && !stopping) {
      unawaited(load(afterDisconnect: afterDisconnect));
    }
  }

  Future<void> poll() async {
    if (querying || changing) return;
    querying = true;
    final epoch = generation;
    final reply = await widget.tunnel.call('status');
    querying = false;
    if (!mounted || changing || epoch != generation || reply == 'busy') return;
    final parts = reply.split(' ');
    if (parts.first == 'connected' && parts.length >= 2) {
      transition('connected', parts[1]);
      _update(() => history.update(parts.sublist(2)));
    } else if (parts.length == 2 &&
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
    if (!AccountGate.allowConnection(context)) return;
    if (switching != null ||
        busy ||
        changing ||
        state != 'connected' ||
        node.ip == gateway) {
      return;
    }
    final before = generation;
    _update(() {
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
        _update(() => failure = 'Server no longer available.');
        return;
      }
      final result = await widget.tunnel.call('switch', node.ip);
      if (!mounted || generation != before || changing || stopping) return;
      if (result == 'switched') {
        transition('connected', node.ip);
      } else {
        _update(() => failure = 'Switch failed. Checking the current exit…');
        await poll();
        if (mounted && before == generation && state == 'connected') {
          _update(() => failure = 'Switch failed. Current gateway · $gateway');
        }
      }
    } finally {
      if (mounted) _update(() => switching = null);
    }
  }

  Future<void> connectCountry(String country) async {
    if (!AccountGate.allowConnection(context)) return;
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
    _update(() {
      selected = best;
      failure = best == null
          ? 'No current CPU samples for $country. Select a server directly.'
          : null;
    });
    if (best != null) await change(true);
  }

  Future<void> change(bool start) async {
    if (start && !AccountGate.allowConnection(context)) return;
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
    _update(() {
      changing = true;
      failure = null;
    });
    final response = await widget.tunnel.call(
      start ? 'connect' : 'disconnect',
      start ? ip : null,
    );
    if (!mounted) return;
    _update(() => changing = false);
    if (response == 'connecting' || response == 'disconnecting') {
      transition(response, ip);
      return;
    }
    _update(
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
    scheduleRefresh();
  }

  @override
  void dispose() {
    refresh?.cancel();
    polling?.cancel();
    widget.tunnel.listen(null);
    widget.tray?.dispose();
    super.dispose();
  }

  Future<void> load({bool afterDisconnect = false}) async {
    if (busy || stopping) return;
    final epoch = generation;
    _update(() => busy = true);
    DirectorySnapshot? next;
    String? error;
    final elapsed = Stopwatch()..start();
    try {
      try {
        next = await widget.fetch();
      } catch (error) {
        // macOS may report disconnected before the normal DNS route is usable.
        // Only give a fast network failure one extra chance on the new path.
        if (!afterDisconnect ||
            elapsed.elapsed >= const Duration(seconds: 2) ||
            (error is! SocketException &&
                error is! HttpException &&
                error is! TimeoutException)) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
        if (!mounted || epoch != generation) return;
        next = await widget.fetch();
      }
    } on DirectoryRestricted {
      error = 'Directory access restricted by the server. Refresh to retry.';
    } catch (_) {
      error =
          'Could not reach the node directory. Check your network and refresh.';
    }
    if (!mounted || epoch != generation) return;
    _update(() {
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
      message = next?.profileUnavailable == true
          ? 'Your device profile is unavailable or expired. Open My Account and choose Activate this device.'
          : error;
      updated = DateTime.now();
      busy = false;
    });
  }

  int? get cpu {
    final current = selected;
    return current != null &&
            current.ip == gateway &&
            updated != null &&
            current.age + DateTime.now().difference(updated!).inSeconds < 30
        ? current.cpuPercent
        : null;
  }

  // A hidden macOS window can stop receiving Flutter frames. Publish from
  // state changes so the menu bar keeps updating while the window is hidden.
  void _update(VoidCallback changeState) {
    setState(changeState);
    final tray = widget.tray;
    if (tray == null) return;
    final node = active && selected?.ip != gateway ? null : selected;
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
          nodeLocation: node?.location,
          nodeIp: gateway ?? node?.ip,
          traffic: state == 'connected'
              ? List.unmodifiable(history.samples)
              : null,
          cpu: cpu,
          appCpu: history.appCpu,
          appMemory: history.appMemory,
          packetLoss: history.packetLoss,
          jitter: history.jitter,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = snapshot;
    const muted = TextStyle(color: Palette.secondary);
    final nodes = data?.nodes ?? const <RegisteredNode>[];
    final filtered = nodes.where(
      (n) =>
          '${n.country} ${n.location} ${n.ip}'.toLowerCase().contains(search),
    );
    final pins = nodes.map(directoryMarker).whereType<VpnNode>().toList();
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            SizedBox(
              width: 354,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (context
                              .findAncestorWidgetOfExactType<AccountGate>() !=
                          null)
                        const Expanded(
                          child: Text(
                            'Servers',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 21,
                            ),
                          ),
                        )
                      else ...[
                        Image.asset(
                          'assets/fortis_mark.png',
                          width: 30,
                          height: 30,
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Fortis VPN',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 21,
                              ),
                            ),
                          ),
                        ),
                      ],
                      TextButton.icon(
                        onPressed: busy || stopping ? null : load,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Refresh'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    onChanged: (v) =>
                        setState(() => search = v.trim().toLowerCase()),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Search countries, cities or IP',
                      prefixIcon: const Icon(Icons.search),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (nodes.isNotEmpty && filtered.isEmpty)
                    const Text('No matching servers', style: muted),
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
                        for (final group in byCountry(filtered).entries) ...[
                          CountryHeader(
                            name: group.key,
                            nodes: group.value,
                            desktop: true,
                            expanded: !collapsed.contains(group.key),
                            onToggle: () {
                              _update(() {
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
                                        : () => _update(() {
                                            selected = n;
                                            failure = null;
                                          }),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.location_on_outlined,
                                            color: selected?.id == n.id
                                                ? Palette.accent
                                                : Palette.secondary,
                                            size: 18,
                                          ),
                                          const SizedBox(width: 9),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  n.location,
                                                  style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                Text(n.ip, style: muted),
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

                                          Flexible(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Column(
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
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                  Text(
                                                    n.loadLabel,
                                                    style: const TextStyle(
                                                      color: Palette.secondary,
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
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

                  const Divider(),
                  Row(
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        color: verified ? Palette.accent : Palette.muted,
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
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
                          minimumSize: const Size(132, 44),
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
                ],
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Palette.map,
                  border: Border.all(color: Palette.line),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Network globe',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Text('Your Mac’s public IP', style: muted),
                            if (AccountGate.hideIp(context))
                              const Text('••••••••')
                            else
                              CopyableValue(
                                data?.clientIp,
                                label: 'public IP',
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    Expanded(
                      child: RepaintBoundary(
                        child: NetworkGlobe(
                          nodes: pins,
                          selected: pins
                              .where((p) => p.id == selected?.id)
                              .firstOrNull,
                          onSelect: (pin) {
                            final node = nodes.firstWhere(
                              (n) => n.id == pin.id,
                            );
                            if (active || changing || !node.vpnReady) return;
                            _update(() {
                              selected = node;
                              failure = null;
                              collapsed.remove(node.country);
                            });
                          },
                        ),
                      ),
                    ),
                    if (state == 'connected')
                      TrafficChart(history, cpu)
                    else
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Palette.surface,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Text(
                          'Connect routes Mac internet traffic and DNS through the selected node. This test gateway blocks IPv6. Disconnect to restore normal routing.',
                          style: muted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
