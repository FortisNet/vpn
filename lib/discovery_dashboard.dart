import 'diagnostics.dart';
import 'account.dart';

import 'dart:async';
import 'dart:io' show HttpException, SocketException;

import 'package:material_ui/material_ui.dart';

import 'connection_header.dart';

import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException;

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
    this.verify = verifyExit,
    this.tunnel = const MacTunnel(),
  });
  final DesktopTray? tray;
  final Future<ExitEvidence> Function(String?) verify;
  final MacTunnel tunnel;
  final Future<DirectorySnapshot> Function() fetch;

  @override
  State<DiscoveryDashboard> createState() => _DiscoveryDashboardState();
}

class _DiscoveryDashboardState extends State<DiscoveryDashboard>
    with WidgetsBindingObserver {
  final gate = DirectoryRefreshGate();
  bool foreground = true;
  Timer? expiry;
  final warmup = DirectoryWarmup();
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground && !changing) {
      if (active) {
        unawaited(checkExit());
      } else {
        unawaited(load());
      }
    }
  }

  Future<void> restore() async {
    final saved = await cachedDirectory();
    if (mounted && snapshot == null && saved.isNotEmpty) {
      _update(() => snapshot = DirectorySnapshot('', saved));
    }
  }

  Future<void> checkExit() async {
    if (busy || !active || stopping) return;
    final epoch = generation;
    final evidence = await widget.verify(gateway);
    if (!mounted || epoch != generation || snapshot == null || busy) return;
    if (evidence == ExitEvidence.matched) AccountGate.verifiedExit(context);
    _update(
      () => snapshot = DirectorySnapshot(
        evidence == ExitEvidence.matched ? gateway! : '',
        snapshot!.nodes,
        profileUnavailable: snapshot!.profileUnavailable,
      ),
    );
  }

  DirectorySnapshot? snapshot;
  int? _activation;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (hiddenAtWidth != MediaQuery.sizeOf(context).width) hiddenAtWidth = null;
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
          ? const Duration(seconds: 60)
          : directoryRefreshInterval,
      (_) {
        if (state == 'connected') {
          unawaited(checkExit());
        } else if (foreground && !active && !changing) {
          unawaited(load());
        }
      },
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
  // Match the compact content width in MainFlutterWindow. A full-screen
  // window cannot resize, so a manual hide lasts until the width changes.
  static const compactWidth = 408.0;
  double? hiddenAtWidth;
  Future<void> setGlobe(bool show, {bool initial = false}) async {
    if (!initial) {
      final width = MediaQuery.sizeOf(context).width;
      setState(() => hiddenAtWidth = show ? null : width);
    }
    try {
      await const MethodChannel('io.fortisnet.vpn/window')
          .invokeMethod<void>('globe', show);
    } on MissingPluginException {
      // In widget tests the Flutter view has a fixed size.
    }
  }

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
      selected?.canRecheck == true &&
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
        snapshot = snapshot == null
            ? null
            : DirectorySnapshot('', [
                for (final n in snapshot!.nodes) n.savedCopy,
              ]);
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
    final reply = await widget.tunnel
        .call('status')
        .timeout(const Duration(seconds: 3), onTimeout: () => 'unknown');
    querying = false;
    if (!mounted || changing || epoch != generation || reply == 'busy') return;
    final parts = reply.split(' ');
    if (parts.first == 'connected' && parts.length >= 2) {
      transition('connected', parts[1]);
      _update(() => history.update(parts.sublist(2)));
      if (foreground && gate.update(history.degraded)) unawaited(load());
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

  Future<void> connectCountry(String? country) async {
    if (!AccountGate.allowConnection(
      context,
      resume: () async {
        await directoryLoad;
        if (mounted && foreground && !active) connectCountry(country);
      },
    )) {
      return;
    }
    if (changing || busy || state != 'disconnected') return;
    final before = generation;
    await load(country: country);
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
          ? country == null
                ? 'No current server measurements. Select a server directly.'
                : 'No current CPU samples for $country. Select a server directly.'
          : null;
    });
    if (best != null) await change(true);
  }

  Future<void> change(bool start) async {
    final wanted = selected;
    if (start &&
        !AccountGate.allowConnection(
          context,
          preferred: wanted?.ip,
          resume: () async {
            await directoryLoad;
            if (!mounted || !foreground || active || wanted == null) return;
            await load(country: wanted.country);
            if (mounted &&
                foreground &&
                selected?.id == wanted.id &&
                selected?.ip == wanted.ip &&
                canConnect) {
              await change(true);
            }
          },
        )) {
      return;
    }
    if (changing || (start ? !canConnect : !active || stopping)) return;
    if (start &&
        !AccountGate.hasDirectAccess(context) &&
        (selected!.saved ||
            updated == null ||
            DateTime.now().difference(updated!).inSeconds + selected!.age >=
                selected!.lifetime)) {
      final node = selected!;
      final before = generation;
      await load(country: node.country);
      if (!mounted ||
          selected?.vpnReady != true ||
          before != generation ||
          !canConnect ||
          node.id != selected!.id ||
          node.ip != selected!.ip ||
          node.location != selected!.location) {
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
    unawaited(setGlobe(false, initial: true));
    WidgetsBinding.instance.addObserver(this);
    if (widget.fetch == fetchDirectory) unawaited(restore());
    unawaited(widget.tray?.start((_) => change(!active)));
    // Reopening a window on a live tunnel should only fetch its group.
    unawaited(
      poll().then((_) {
        if (mounted && !active && !busy && !changing) unawaited(load());
      }),
    );
    widget.tunnel.listen(poll);
    scheduleStatus();
    scheduleRefresh();
  }

  @override
  void dispose() {
    warmup.cancel();
    refresh?.cancel();
    polling?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    expiry?.cancel();
    widget.tunnel.listen(null);
    widget.tray?.dispose();
    super.dispose();
  }

  Future<void>? directoryLoad;
  Future<void> load({bool afterDisconnect = false, String? country}) {
    if (busy || stopping) return Future.value();
    return directoryLoad = fetchListing(afterDisconnect, country);
  }

  Future<void> fetchListing(bool afterDisconnect, String? country) async {
    final epoch = generation;
    _update(() => busy = true);
    DirectorySnapshot? next;
    String? error;
    final elapsed = Stopwatch()..start();
    try {
      try {
        next = await directoryView(
          widget.fetch,
          snapshot?.nodes ?? [],
          country: country,
          gateway: gateway,
        );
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
        next = await directoryView(
          widget.fetch,
          snapshot?.nodes ?? [],
          country: country,
          gateway: gateway,
        );
      }
    } on DirectoryRestricted {
      error = 'Directory access restricted by the server. Refresh to retry.';
    } catch (_) {
      error =
          'Could not reach the node directory. Check your network and refresh.';
    }
    if (!mounted || epoch != generation) return;
    if (active &&
        state == 'connected' &&
        next?.clientIp == gateway &&
        foreground) {
      AccountGate.verifiedExit(context);
    }
    if (next != null) {
      warmup.observe(next, () {
        if (mounted && foreground && generation == epoch) {
          unawaited(load(country: country));
        }
      });
    }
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
      expiry?.cancel();
      snapshot =
          next ??
          (widget.fetch == fetchDirectory && snapshot != null
              ? DirectorySnapshot('', [
                  for (final n in snapshot!.nodes) n.savedCopy,
                ])
              : null);
      if (next != null) scheduleExpiry(epoch, 0);
      message = next?.profileUnavailable == true
          ? 'Your device profile is unavailable or expired. Open My Account and choose Activate this device.'
          : error;
      updated = DateTime.now();
      busy = false;
    });
  }

  void scheduleExpiry(int epoch, int elapsed) {
    final next = nextDirectoryExpiry(snapshot!.nodes, elapsed);
    if (next == null) return;
    expiry = Timer(Duration(seconds: next - elapsed), () {
      if (!mounted || generation != epoch || snapshot == null) return;
      _update(() {
        final data = snapshot!;
        snapshot = DirectorySnapshot(
          data.clientIp,
          expireDirectory(data.nodes, next),
          profileUnavailable: data.profileUnavailable,
        );
        selected = snapshot!.nodes
            .where((n) => n.ip == selected?.ip)
            .firstOrNull;
        scheduleExpiry(epoch, next);
      });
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
    final width = MediaQuery.sizeOf(context).width;
    final wide = width > compactWidth && hiddenAtWidth != width;
    final details = wide && width >= 720;
    // Keep the country list steady while the map slides into view.
    final sidebar = wide ? compactWidth - 32 : width - 32;
    final panelWidth = width - compactWidth;
    final gap = (panelWidth * .10).clamp(0.0, 18.0);
    const minMap = 244.0;
    final mapWidth = panelWidth - gap;
    final pins = wide
        ? nodes.map(directoryMarker).whereType<VpnNode>().toList()
        : const <VpnNode>[];
    final ready =
        state == 'disconnected' &&
        !busy &&
        (nodes.any((n) => n.canRecheck) ||
            (data?.profileUnavailable == true &&
                context.findAncestorWidgetOfExactType<AccountGate>() != null));
    final quick = selected == null || nodes.length == 1;
    final ip = data?.clientIp;
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            SizedBox(
              width: sidebar,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConnectionHeader(
                    status: label,
                    verified: verified,
                    disconnected: state == 'disconnected',
                    publicIp: ip == '' ? null : ip,
                    hideIp: AccountGate.hideIp(context),
                    expanded: wide,
                    onToggle: () => setGlobe(!wide),
                    action: changing
                        ? 'Please wait…'
                        : stopping
                        ? 'Disconnecting…'
                        : active
                        ? 'Disconnect'
                        : quick
                        ? 'Quick Connect'
                        : 'Connect',
                    onPressed: changing || stopping
                        ? null
                        : active
                        ? () => change(false)
                        : canConnect
                        ? () => change(true)
                        : ready && selected == null
                        ? () => connectCountry(null)
                        : null,
                  ),
                  if (failure != null || selected != null && !active && !quick)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        failure ?? 'Selected · ${selected!.city}',
                        style: TextStyle(
                          color: failure != null
                              ? Palette.muted
                              : Palette.accent,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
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
                        if (!details && state == 'connected')
                          TrafficChart(history, cpu),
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
                            expanded: !collapsed.contains(group.key),
                            onToggle: () {
                              _update(() {
                                if (!collapsed.add(group.key)) {
                                  collapsed.remove(group.key);
                                }
                              });
                              if (!collapsed.contains(group.key)) {
                                unawaited(load(country: group.key));
                              }
                            },
                            onConnect:
                                !changing &&
                                    !busy &&
                                    state == 'disconnected' &&
                                    group.value.any((s) => s.canRecheck)
                                ? () => connectCountry(group.key)
                                : null,
                          ),
                          if (!collapsed.contains(group.key))
                            for (final n in group.value)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Material(
                                  color: selected?.id == n.id
                                      ? Palette.surface
                                      : Palette.sidebar,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(9),
                                    side: BorderSide(
                                      color: selected?.id == n.id
                                          ? Palette.accent
                                          : Palette.line,
                                    ),
                                  ),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(9),
                                    onTap: !n.canRecheck || active || changing
                                        ? null
                                        : () => _update(() {
                                            selected = n;
                                            failure = null;
                                          }),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.location_on_outlined,
                                            color: selected?.id == n.id
                                                ? Palette.accent
                                                : Palette.secondary,
                                            size: 15,
                                          ),
                                          const SizedBox(width: 7),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  n.city,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                Text(
                                                  n.ip,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color: Palette.secondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (state == 'connected' &&
                                              n.canRecheck &&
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
                                                        : n.saved
                                                        ? 'Saved'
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
                ],
              ),
            ),
            if (wide) ...[
              SizedBox(width: gap),
              Expanded(
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.center,
                    minWidth: minMap,
                    maxWidth: mapWidth.clamp(minMap, double.infinity),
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
                          if (mapWidth >= minMap)
                            const Text(
                              'Network globe',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          Expanded(
                            child: RepaintBoundary(
                              child: NetworkGlobe(
                                showControls: mapWidth >= minMap,
                                nodes: pins,
                                selected: pins
                                    .where((p) => p.id == selected?.id)
                                    .firstOrNull,
                                onSelect: (pin) {
                                  final node = nodes.firstWhere(
                                    (n) => n.id == pin.id,
                                  );
                                  if (active || changing || !node.canRecheck) {
                                    return;
                                  }
                                  _update(() {
                                    selected = node;
                                    failure = null;
                                    collapsed.remove(node.country);
                                  });
                                },
                              ),
                            ),
                          ),
                          if (details && state == 'connected')
                            TrafficChart(history, cpu)
                          else if (details)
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
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
