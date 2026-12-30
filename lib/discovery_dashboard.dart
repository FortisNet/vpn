import 'app_stats_footer.dart';
import 'statistics_panel.dart';
import 'diagnostics.dart';
import 'account.dart';
import 'journey_strings.dart';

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
import 'Service/gateway_selection.dart';
import 'palette.dart';
import 'Service/node_load.dart';
import 'country_header.dart';
import 'city_scroll.dart';
import 'city_card.dart';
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
  static const _searchBorder = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
    borderSide: BorderSide(color: Palette.line),
  );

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
    if (!mounted || busy || !active || stopping) return;
    final epoch = generation;
    final evidence = await widget.verify(gateway);
    if (!mounted || epoch != generation || snapshot == null || busy) return;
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
  VoidCallback? _unbindDirectory;

  void _refreshDirectory() {
    if (mounted) unawaited(load());
  }

  @override
  void reassemble() {
    super.reassemble();
    _unbindDirectory ??= AccountGate.bindDirectory(context, _refreshDirectory);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _unbindDirectory ??= AccountGate.bindDirectory(context, _refreshDirectory);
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
  final _search = TextEditingController();
  final _list = ScrollController();
  final _city = CityScroll();
  String search = '';

  void _focusCity(VpnNode pin, List<RegisteredNode> nodes) {
    final city =
        nodes
            .where(
              (n) =>
                  n.country == pin.country &&
                  n.city.toLowerCase() == pin.city.toLowerCase(),
            )
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    if (city.isEmpty) return;
    _update(() {
      _search.clear();
      search = '';
      expanded.add(pin.country);
      _city.reveal(city.first.id, _list);
    });
    unawaited(load(country: pin.country));
  }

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

  bool _profileBlocked = false;
  String? message;
  bool busy = false;
  String? _loadingCountry;
  DateTime? updated;
  String? startingIp;
  List<RegisteredNode> get entries => snapshot?.nodes ?? const [];
  RegisteredNode? get peer =>
      entries.where((node) => node.ip == gateway).firstOrNull;

  Timer? polling;
  String state = 'checking';
  String? originIp;
  String? gateway;
  String? failure;
  final expanded = <String>{};
  final statsRefresh = CountryStatsRefresh();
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
  bool choosing = false, switchingPath = false;
  ConnectionStep? get progress {
    if (stopping || (changing && active)) return null;
    if (switching != null && state == 'connected' && switching != gateway) {
      return switchingPath ? ConnectionStep.switching : ConnectionStep.checking;
    }
    if (state == 'connecting') return ConnectionStep.handshake;
    if (state == 'recovering') return ConnectionStep.recovering;
    if (state == 'connected' && busy && !verified) return ConnectionStep.verifying;
    if (state == 'disconnected') {
      if (changing) return ConnectionStep.preparing;
      if (choosing) return ConnectionStep.checking;
    }
    return null;
  }
  bool get stopping => state == 'disconnecting';
  bool get verified =>
      state == 'connected' && active && snapshot?.clientIp == gateway;
  bool get canStart =>
      state == 'disconnected' && !changing && !choosing && !busy;
  bool get hasCandidates => entries.any((node) => node.canRecheck);

  Future<void> quickConnect() {
    if (entries.length == 1 && entries.single.canRecheck) {
      return connectNode(entries.single);
    }
    return connectCountry(null);
  }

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
      if (next == 'connected' && state == 'connecting') history.established();
      if (next == 'disconnected') originIp = null;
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
      if (peer?.location != node.location ||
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
      _update(() => switchingPath = true);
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
      if (mounted) {
        _update(() {
          switchingPath = false;
          switching = null;
        });
      }
    }
  }

  Widget cityCard(RegisteredNode node, RegisteredNode? connected, String? location) {
    final connect = state == 'disconnected' && node.canRecheck;
    final canSwitch =
        state == 'connected' &&
        node.canRecheck &&
        gateway != node.ip &&
        location == node.location;
    return CityCard(
      key: ValueKey(node.id),
      node: node,
      selected: connected?.id == node.id,
      action: connect
          ? 'Connect'
          : canSwitch
          ? (switching == node.ip ? 'Switching…' : 'Switch')
          : null,
      onTap: (busy && !connect) || choosing || changing || switching != null
          ? null
          : connect
          ? () => connectNode(node)
          : canSwitch
          ? () => switchTo(node)
          : null,
    );
  }

  Future<void> checkAvailability(String? country) async {
    _update(() => choosing = true);
    try {
      if (busy) {
        final needsScope = _loadingCountry != null && _loadingCountry != country;
        await directoryLoad;
        if (!mounted || !foreground || active || !needsScope) return;
      }
      await load(country: country);
    } finally {
      if (mounted) _update(() => choosing = false);
    }
  }

  Future<void> connectCountry(String? country, {bool resumed = false}) async {
    if (choosing || changing || state != 'disconnected') return;
    final missing = snapshot?.profileUnavailable == true;
    if (resumed && missing) {
      _update(() => _profileBlocked = true);
      return;
    }
    if (!AccountGate.allowConnection(
      context,
      freeStart: AccountGate.freePeriod(context) != null,
      profileMissing: missing,
      resume: () async {
        await directoryLoad;
        if (mounted && foreground && !active) {
          await connectCountry(country, resumed: true);
        }
      },
    )) {
      return;
    }
    final before = generation;
    await checkAvailability(country);
    if (!mounted ||
        !foreground ||
        before != generation ||
        active ||
        changing ||
        snapshot == null) {
      return;
    }
    if (snapshot!.profileUnavailable) {
      if (!missing && !resumed && AccountGate.present(context)) {
        await connectCountry(country);
        return;
      }
      _update(() {
        failure = null;
        _profileBlocked = true;
      });
      return;
    }
    final best = leastBusy(snapshot!.nodes, country);
    if (best == null) {
      _update(() => failure = 'No available gateway. Refresh the server list and retry.');
      return;
    }
    await connectNode(best);
  }

  Future<void> connectNode(RegisteredNode wanted) async {
    if (choosing || changing || state != 'disconnected') return;
    final before = generation;
    if (busy) {
      await checkAvailability(wanted.country);
      if (!mounted || !foreground || before != generation || !canStart) return;
      if (resolveTarget(entries, wanted)?.vpnReady != true) {
        _update(() => failure = 'Server no longer available. Choose another server.');
        return;
      }
    }
    if (!AccountGate.allowConnection(
      context,
      preferred: wanted.ip,
      resume: () async {
        await directoryLoad;
        if (!mounted || !foreground || active) return;
        await load(country: wanted.country);
        if (mounted && foreground && canStart && resolveTarget(entries, wanted)?.vpnReady == true) {
          await connectNode(wanted);
        }
      },
    )) {
      return;
    }
    final node = resolveTarget(entries, wanted);
    if (!canStart || node == null) return;
    if (!AccountGate.hasDirectAccess(context) &&
        (node.saved || updated == null ||
            DateTime.now().difference(updated!).inSeconds + node.age >= node.lifetime)) {
      await checkAvailability(node.country);
      if (!mounted || !foreground || before != generation || !canStart ||
          resolveTarget(entries, node)?.vpnReady != true) {
        return;
      }
    }
    await _requestTunnel(target: node.ip);
  }

  Future<void> disconnect() => _requestTunnel(target: null);

  Future<void> _requestTunnel({required String? target}) async {
    final start = target != null;
    if (changing || (start ? !canStart : !active || stopping)) return;
    final ip = target ?? gateway!;
    _update(() {
      changing = true;
      startingIp = target;
      failure = null;
    });
    final response = await widget.tunnel.call(
      start ? 'connect' : 'disconnect',
      start ? ip : null,
    );
    if (!mounted) return;
    _update(() {
      changing = false;
      startingIp = null;
    });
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
    unawaited(widget.tray?.start((_) => active ? disconnect() : quickConnect()));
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
    _search.dispose();
    _list.dispose();
    _unbindDirectory?.call();
    statsRefresh.cancel();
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
    _update(() {
      busy = true;
      _loadingCountry = country;
    });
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
    } on FormatException catch (e) {
      error = e.message == 'Stale directory'
          ? 'Check automatic date and time, then refresh.'
          : 'The directory response could not be verified.';
    } catch (_) {
      error =
          'Could not reach the node directory. Check your network and refresh.';
    }
    if (!mounted || epoch != generation) return;
    next = next?.forAccess(
      free: AccountGate.requiresFreeCapacity(context),
      reconnect: AccountGate.hasDirectAccess(context),
    );
    if (next != null) {
      warmup.observe(next, () {
        if (mounted && foreground && generation == epoch) {
          unawaited(load(country: country));
        }
      });
    }
    _update(() {
      expiry?.cancel();
      if (state == 'disconnected' && next != null && !AccountGate.hideIp(context)) {
        originIp = next.clientIp;
      }
      snapshot =
          next ??
          (widget.fetch == fetchDirectory && snapshot != null
              ? DirectorySnapshot('', [
                  for (final n in snapshot!.nodes) n.savedCopy,
                ])
              : null);
      if (next != null) {
        expanded.retainAll(next.nodes.map((n) => n.country));
        scheduleExpiry(epoch, 0);
      }
      message = error;
      if (next?.profileUnavailable != true) _profileBlocked = false;
      statsRefresh.schedule(next?.nodes ?? [], expanded, (country) {
        if (mounted && foreground && !active && !changing && !busy) {
          unawaited(load(country: country));
        }
      });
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
        scheduleExpiry(epoch, next);
      });
    });
  }

  int? get cpu {
    final current = peer;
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
    final node = peer;
    unawaited(
      tray.update(
        TraySnapshot(
          nodes: const [],
          connected: null,
          systemVpn: true,
          busy: changing || stopping || (!active && (!canStart || !hasCandidates)),
          linkActive: active,
          exitVerified: verified,
          linkStatus: label,
          error: failure,
          nodeLocation: node?.location,
          nodeIp: gateway ?? node?.ip,
          traffic: verified ? List.unmodifiable(history.samples) : null,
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
    AccountGate.reportProtection(context, verified, disconnected: state == 'disconnected');
    final data = snapshot;
    const muted = TextStyle(color: Palette.secondary);
    final nodes = data?.nodes ?? const <RegisteredNode>[];
    final connected = connectedNode(nodes, gateway: gateway, verified: verified);
    final current = peer;
    final primary = AccountGate.primaryAction(context);
    final period = AccountGate.freePeriod(context);
    final notice = AccountGate.notice(context);
    // Give one actionable explanation. Account notices win when the
    // connection button is already handling access or billing.
    final warning = _profileBlocked && data?.profileUnavailable == true
        ? 'Could not read your device profile. Check activation in My Account.'
        : failure ??
              message ??
              (data != null && nodes.isEmpty
                  ? 'No nodes have checked in during the last 90 seconds.'
                  : null);
    final accountNotice = primary != null || warning == null ? notice : null;
    final filtered = nodes.where(
      (n) =>
          '${n.country} ${n.location} ${n.ip}'.toLowerCase().contains(search),
    );
    final width = MediaQuery.sizeOf(context).width;
    final wide = width > compactWidth && hiddenAtWidth != width;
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
        !choosing &&
        (nodes.any((n) => n.canRecheck) || data?.profileUnavailable == true);
    final ip = data?.clientIp;
    return Scaffold(
      bottomNavigationBar: AppStatsFooter(
        verified ? history : null,
        step: progress,
        target: switching ?? gateway ?? startingIp,
        gateway: gateway,
        node: current,
        readHealth: widget.fetch == fetchDirectory ? fetchGatewayHealth : null,
        measuredAt: updated,
        hideIp: AccountGate.hideIp(context),
      ),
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
                    status: state == 'disconnected' && AccountGate.present(context)
                        ? null
                        : label,
                    verified: verified,
                    disconnected: state == 'disconnected',
                    publicIp: ip == '' ? null : ip,
                    originIp: originIp,
                    hideIp: AccountGate.hideIp(context),
                    expanded: wide,
                    onToggle: () => setGlobe(!wide),
                    action: changing
                        ? 'Please wait…'
                        : stopping
                        ? 'Disconnecting…'
                        : active
                        ? 'Disconnect'
                        : primary ??
                              (period != null
                                  ? 'Try $period free'
                                  : 'Quick Connect'),
                    onPressed: changing || choosing || stopping
                        ? null
                        : active
                        ? disconnect
                        : AccountGate.waiting(context)
                        ? null
                        : ready || primary != null
                        ? quickConnect
                        : null,
                  ),
                  if (period != null)
                    Text(JourneyStrings.of(context).trialDetails(period)),
                  if (context.findAncestorWidgetOfExactType<AccountGate>() ==
                      null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: busy || stopping ? null : load,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Refresh'),
                      ),
                    ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _search,
                    onChanged: (v) =>
                        setState(() => search = v.trim().toLowerCase()),
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Search countries, cities or IP',
                      prefixIcon: Icon(Icons.search),
                      enabledBorder: _searchBorder,
                      focusedBorder: _searchBorder,
                    ),
                  ),
                  SizedBox(
                    height: 10,
                    child: Center(
                      child: busy && _loadingCountry == null
                          ? const LinearProgressIndicator(minHeight: 2)
                          : null,
                    ),
                  ),
                  if (nodes.isNotEmpty && filtered.isEmpty)
                    const Text('No matching servers', style: muted),
                  Expanded(
                    child: ListView(
                      controller: _list,
                      children: [
                        for (final group in byCountry(filtered).entries) ...[
                          CountryHeader(
                            name: group.key,
                            selected: connected?.country == group.key,
                            nodes: group.value,
                            expanded: expanded.contains(group.key),
                            onToggle: () {
                              _update(() {
                                if (!expanded.add(group.key)) {
                                  expanded.remove(group.key);
                                }
                              });
                              if (expanded.contains(group.key)) {
                                unawaited(load(country: group.key));
                              }
                            },
                            onConnect:
                                !changing &&
                                    !choosing &&
                                    state == 'disconnected' &&
                                    (data?.profileUnavailable == true ||
                                        group.value.any((s) => s.canRecheck))
                                ? () => connectCountry(group.key)
                                : null,
                          ),
                          if (expanded.contains(group.key))
                            for (final n in group.value)
                              CountryNodeRow(
                                key: _city.keyFor(n.id),
                                last: n == group.value.last,
                                child: cityCard(n, connected, current?.location),
                              ),
                        ],
                      ],
                    ),
                  ),
                  if (warning != null || accountNotice != null)
                    _SidebarNotice(
                      warning: accountNotice == null ? warning : null,
                      accountNotice: accountNotice,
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
                      child: StatisticsPanel(
                        gateway: connected?.ip,
                        showTabs: mapWidth >= minMap,
                        globe: RepaintBoundary(
                          child: NetworkGlobe(
                            showControls: mapWidth >= minMap,
                            nodes: pins,
                            selected: pins.where((p) => p.id == connected?.id).firstOrNull,
                            onSelect: (pin) => inspectLocation(
                              context, pin, nodes, () => _focusCity(pin, nodes),
                            ),
                          ),
                        ),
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

class _SidebarNotice extends StatelessWidget {
  const _SidebarNotice({required this.warning, required this.accountNotice});

  final String? warning;
  final String? accountNotice;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Palette.muted, fontSize: 12, height: 1.35);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: Palette.sidebar,
        border: Border.all(color: Palette.line),
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, color: Palette.muted, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .2,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (warning case final text?)
                      Semantics(
                        liveRegion: true,
                        child: Text(text, style: style),
                      ),
                    if (accountNotice case final text?)
                      TextButton(
                        onPressed: () => AccountGate.showNotice(context),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          text,
                          style: style.copyWith(
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
