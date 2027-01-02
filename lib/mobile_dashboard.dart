import 'journey_strings.dart';
import 'ip_details.dart';
import 'statistics_panel.dart';
import 'section_tabs.dart';
import 'account.dart';
import 'dashboard_notice.dart';

import 'dart:async';

import 'Service/session_origin.dart';

import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'Service/gateway_selection.dart';

import 'Service/vpn_service.dart';
import 'network_globe.dart';
import 'palette.dart';
import 'Service/node_load.dart';
import 'country_header.dart';
import 'server_search.dart';
import 'city_scroll.dart';

part 'tablet_dashboard.dart';

/// The directory is for browsing. Only a native signed profile sets the peer.
class MobileDashboard extends StatefulWidget {
  const MobileDashboard({
    super.key,
    required this.controls,
    this.notice,
    this.enrollment = const [],
    this.clearEnrollment,
    this.tablet,
    this.footer,
    this.fetch = fetchDirectory,
  });
  // The footer is also used outside the dashboard, where no route is bound.
  static VoidCallback? clientAction(BuildContext context) {
    final dashboard = context.findAncestorStateOfType<_MobileDashboardState>();
    if (dashboard == null) return null;
    return () => dashboard.openPage(MobilePage.myClient, from: context);
  }

  final Widget Function(RegisteredNode?, DateTime?, ({String? ip})?)? footer;
  final Future<DirectorySnapshot> Function() fetch;
  final VoidCallback? clearEnrollment;
  final TabletVpn? tablet;
  final List<Widget> controls, enrollment;
  final DashboardNotice? notice;

  @override
  State<MobileDashboard> createState() => _MobileDashboardState();
}

class _MobileDashboardState extends State<MobileDashboard> {
  final atlas = GlobalKey<_ServerAtlasState>();
  VoidCallback? unbind;
  // A pushed route is a sibling of the dashboard. Forward changes to the
  // existing controls instead of creating a second native tunnel owner.
  final updates = ValueNotifier<int>(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unbind ??= AccountGate.bindMobile(context, openPage);
  }

  @override
  void didUpdateWidget(MobileDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) updates.value++;
    });
  }

  Future<void> openPage(MobilePage page, {BuildContext? from}) async {
    if (!mounted) return;
    final stats = page != MobilePage.enrollment;
    AccountGate.leaveDashboard(context);
    final strings = JourneyStrings.of(context);
    await Navigator.of(from ?? context).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(arguments: page),
        builder: (route) => Scaffold(
          appBar: AppBar(
            title: Text(
              strings.localize(stats ? 'Statistics' : 'Manual device setup'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          body: SafeArea(
            child: ListenableBuilder(
              listenable: Listenable.merge([updates, directory]),
              builder: (_, _) {
                if (!mounted) return const SizedBox.shrink();
                if (!stats) {
                  return ListView(
                    padding: const EdgeInsets.all(18),
                    children: [
                      Text(
                        strings.localize(
                          'Manual setup with an invitation or a signed profile. Free access does not require manual enrollment.',
                        ),
                      ),
                      const SizedBox(height: 16),
                      ...widget.enrollment,
                    ],
                  );
                }
                final nodes = directory.value.$1;
                final connected = widget.tablet?.connected(nodes);
                final points = nodes
                    .map(directoryMarker)
                    .whereType<VpnNode>()
                    .toList();
                return StatisticsPanel(
                  startOnClient: page == MobilePage.myClient,
                  protection: AccountGate.protectionIndicator(context),
                  gateway: AccountGate.hideIp(context) ? null : connected?.ip,
                  globe: NetworkGlobe(
                    nodes: points,
                    selected: points
                        .where((p) => p.id == connected?.id)
                        .firstOrNull,
                    onSelect: (point) =>
                        inspectLocation(route, point, nodes, () {
                          if (!route.mounted ||
                              !mounted ||
                              ModalRoute.of(route)?.isCurrent != true) {
                            return;
                          }
                          atlas.currentState?.selectPoint(point);
                          Navigator.pop(route);
                        }),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    if (mounted && !stats) widget.clearEnrollment?.call();
  }

  final checking = ValueNotifier<({String? ip})?>(null);
  final directory = ValueNotifier<(List<RegisteredNode>, DateTime?)>((
    const [],
    null,
  ));

  @override
  void dispose() {
    unbind?.call();
    updates.dispose();
    checking.dispose();
    directory.dispose();
    super.dispose();
  }

  static final _theme = ThemeData(
    useMaterial3: true,
    cardTheme: AppTheme.cards,
    bottomSheetTheme: AppTheme.sheets,
    colorScheme: const ColorScheme.dark(
      primary: Palette.accent,
      onPrimary: Palette.darkInk,
      surface: Palette.sidebar,
      onSurface: Palette.text,
    ),
    scaffoldBackgroundColor: Palette.background,
    dividerColor: Palette.line,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(180, 48)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final mobileMenu = AccountGate.present(context);
    final tablet = widget.tablet;
    final footer = widget.footer;
    final page = Scaffold(
      bottomNavigationBar: footer == null
          ? AccountGate.mobileTimer(context)
          : ValueListenableBuilder(
              valueListenable: directory,
              builder: (_, snapshot, _) => ValueListenableBuilder(
                valueListenable: checking,
                builder: (_, attempt, _) => footer(
                  snapshot.$1.where((n) => n.ip == tablet?.gateway).firstOrNull,
                  snapshot.$2,
                  attempt,
                ),
              ),
            ),
      body: SafeArea(
        child: _DashboardBody(
          notice: widget.notice,
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 720;
              final panel = Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...widget.controls,
                  if (!mobileMenu && widget.enrollment.isNotEmpty)
                    ExpansionTile(
                      title: const Text('Manual device setup'),
                      children: widget.enrollment,
                    ),
                ],
              );
              if (wide &&
                  tablet != null &&
                  // Use actual space after safe areas, account banners and footer.
                  box.maxHeight >= 520 &&
                  MediaQuery.sizeOf(context).shortestSide > 600 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 19.6) {
                return ServerAtlas(
                  key: atlas,
                  fetch: widget.fetch,
                  tablet: tablet,
                  devicePanel: panel,
                  directory: directory,
                  checking: checking,
                );
              }
              final map = ServerAtlas(
                key: atlas,
                fetch: widget.fetch,
                separateStatistics: mobileMenu,
                phone: tablet,
                directory: directory,
                checking: checking,
              );
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1000),
                    child: wide && !mobileMenu
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: map),
                              const SizedBox(width: 24),
                              Expanded(child: panel),
                            ],
                          )
                        : Column(
                            children: [map, const SizedBox(height: 18), panel],
                          ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    if (AccountGate.present(context)) return Theme(data: _theme, child: page);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme,
      home: page,
    );
  }
}

/// Reserve space above both dashboard layouts. At large text sizes the
/// notice scrolls independently so the connection controls stay reachable.
class _DashboardBody extends StatelessWidget {
  const _DashboardBody({required this.notice, required this.child});
  final DashboardNotice? notice;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Column(
      children: [
        if (notice case final card?)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 1036,
              maxHeight: box.maxHeight * .4,
            ),
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: card,
            ),
          ),
        Expanded(child: child),
      ],
    ),
  );
}

class ServerAtlas extends StatefulWidget {
  const ServerAtlas({
    super.key,
    this.fetch = fetchDirectory,
    this.withheld = listingWithheld,
    this.tablet,
    this.devicePanel,
    this.separateStatistics = false,
    this.phone,
    this.directory,
    this.checking,
  });
  final ValueNotifier<({String? ip})?>? checking;
  final ValueNotifier<(List<RegisteredNode>, DateTime?)>? directory;
  final TabletVpn? tablet;
  final Widget? devicePanel;
  final bool separateStatistics;
  final TabletVpn? phone;
  final Future<DirectorySnapshot> Function() fetch;

  /// Asked before every load the user did not request.
  final Future<bool> Function() withheld;
  @override
  State<ServerAtlas> createState() => _ServerAtlasState();
}

class _ServerAtlasState extends State<ServerAtlas> with WidgetsBindingObserver {
  List<RegisteredNode> servers = const [];
  RegisteredNode? explicitChoice;
  final search = TextEditingController();
  final collapsedMatches = <String>{};
  final expanded = <String>{};
  final statsRefresh = CountryStatsRefresh();
  final _city = CityScroll();
  TabletVpn? get vpn => widget.tablet ?? widget.phone;

  bool recheck = false;
  final gate = DirectoryRefreshGate();
  final warmup = DirectoryWarmup();
  bool received = false;
  Future<void> restore() async {
    final saved = await cachedDirectory();
    if (!mounted || received || servers.isNotEmpty || saved.isEmpty || fresh) {
      return;
    }
    setState(() {
      servers = saved;
      widget.directory?.value = (servers, null);
      recheck = true;
    });
  }

  VoidCallback? nodeAction(RegisteredNode node) {
    final session = vpn;
    if (session == null || AccountGate.waiting(context)) return null;
    if (session.busy || checkingSwitch != null) return null;
    if (session.active) {
      if (!session.canSwitch(node, servers) && !_regionalChoice(node) ||
          (!loading && !fresh && !recheck)) {
        return null;
      }
    } else if (!node.canRecheck || (!loading && !fresh && !recheck)) {
      return null;
    }
    return () => connectCountry(node.country, node);
  }

  bool _regionalChoice(RegisteredNode node) =>
      AccountGate.hasDirectAccess(context) &&
      vpn?.verified == true &&
      vpn?.switchTo != null &&
      vpn?.gateway != null &&
      node.ip != vpn?.gateway &&
      node.canRecheck;

  // Cached rows are hints, never evidence that the installed ticket covers
  // this country. Refresh before deciding whether to reuse or bind.
  bool _resolving = false;
  Future<void> connectCountry(
    String country, [
    RegisteredNode? exact,
    bool freeStart = false,
    bool automatic = false,
  ]) async {
    if (_resolving || checkingSwitch != null) return;
    var target = exact ?? leastBusy(servers, country);
    final originAtTap = vpn?.gateway;
    final regional = AccountGate.hasDirectAccess(context);
    final live = vpn?.active == true;
    if (regional && live ||
        !live &&
            AccountGate.present(context) &&
            (automatic ||
                target == null ||
                target.saved ||
                !fresh ||
                target.needsBinding) &&
            country.isNotEmpty &&
            widget.fetch == fetchDirectory) {
      _resolving = true;
      try {
        if (loading) await inFlight;
        bool current() =>
            mounted &&
            foreground &&
            vpn?.gateway == originAtTap &&
            (vpn?.active == true) == live;
        // Retry discovery only. Never replay a bind or change the user's
        // chosen country because a heartbeat disappeared near its deadline.
        target = await resolveMobileTarget(
          requested: exact,
          country: automatic ? null : country,
          current: current,
          load: () async {
            await refresh(background: true, full: true);
            return fresh ? servers : const <RegisteredNode>[];
          },
        );
        if (!current()) return;
        if (target == null) {
          setState(() => note = 'No available gateway. Refresh and retry.');
          return;
        }
        country = target.country;
        if (exact != null) exact = target;
      } finally {
        _resolving = false;
      }
    }
    if (!mounted) return;
    final resolved = target;
    final newRegion = resolved?.needsBinding == true;
    if (live && newRegion && resolved != null && originAtTap != null) {
      if (!_regionalChoice(resolved) || vpn?.busy != false) return;
      setState(() {
        checkingSwitch = resolved.id;
        note = 'Switching gateways…';
      });
      final changed = await AccountGate.switchRegion(
        context,
        originAtTap,
        resolved.ip,
        () =>
            mounted &&
            foreground &&
            vpn?.active == true &&
            vpn?.gateway == originAtTap &&
            checkingSwitch == resolved.id,
      );
      if (!mounted) return;
      setState(() {
        checkingSwitch = null;
        note = changed
            ? 'Gateway switched'
            : 'Could not switch gateways. Check your connection and retry.';
      });
      if (foreground) {
        if (!changed) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(JourneyStrings.of(context).localize(note!))),
          );
        }
        unawaited(refresh(background: true, full: true));
      }
      return;
    }
    if (live && newRegion) return;
    if (live && exact == null && resolved != null) {
      await connectCountry(country, resolved);
      return;
    }
    if (!AccountGate.allowConnection(
      context,
      preferred: target?.ip,
      profileMissing: (profileMissing || newRegion) && vpn?.active == false,
      freeStart: freeStart,
      resume: vpn?.active == true
          ? null
          : () async {
              if (loading) await inFlight;
              if (mounted && foreground && (profileMissing || newRegion)) {
                await refresh(background: true);
                if (profileMissing ||
                    (newRegion &&
                        !servers.any(
                          (n) => n.ip == target?.ip && !n.needsBinding,
                        ))) {
                  if (mounted) {
                    setState(
                      () => note =
                          'Could not restore access. Retry from My Account.',
                    );
                  }
                  return;
                }
              }
              if (mounted && foreground && vpn?.active == false) {
                final refreshed = newRegion
                    ? servers.where((n) => n.ip == target?.ip).firstOrNull
                    : exact;
                connectCountry(country, refreshed);
              }
            },
    )) {
      return;
    }
    final origin = vpn?.gateway;
    final switching = vpn?.active == true;
    bool eligible() =>
        vpn?.active == switching &&
        (!switching ||
            (exact != null &&
                vpn?.gateway == origin &&
                vpn?.canSwitch(exact, servers) == true));
    if (checkingSwitch != null ||
        _waitingForList ||
        (!loading && !fresh && !recheck) ||
        !foreground ||
        vpn?.busy != false ||
        !eligible()) {
      return;
    }
    // Pins and device authorization are enforced again by the native service.
    // A saved row can suggest an address but cannot add an authorized gateway.
    if (!switching &&
        exact != null &&
        exact.canRecheck &&
        AccountGate.hasDirectAccess(context)) {
      if (explicitChoice != null) setState(() => explicitChoice = null);
      _connect(exact.ip);
      return;
    }
    // A foreground refresh often starts just before a return switch. Join
    // that check instead of dropping the tap or trusting a cached address.
    var request = loading ? epoch : epoch + 1;
    final otherCountry =
        loading && _loadingCountry != null && _loadingCountry != country;
    _waitingForList = true;
    if (switching) setState(() => checkingSwitch = exact!.id);
    final checking = widget.checking;
    checking?.value = (ip: exact?.ip);
    try {
      await refresh(background: true, country: country);
      if (otherCountry &&
          mounted &&
          foreground &&
          epoch == request &&
          eligible()) {
        request++;
        await refresh(background: true, country: country);
      }
    } finally {
      _waitingForList = false;
      if (mounted) checking?.value = null;
    }
    if (!mounted || epoch != request) return;
    if (switching) setState(() => checkingSwitch = null);
    if (!foreground || !fresh || vpn?.busy != false || !eligible()) return;
    final best = exact == null
        ? leastBusy(servers, country)
        : resolveTarget(servers, exact);
    if (best == null || !best.vpnReady) {
      setState(
        () => note = exact != null
            ? 'This server is no longer available.'
            : 'No available gateway in $country. Refresh and retry.',
      );
      return;
    }
    if (explicitChoice != null) setState(() => explicitChoice = null);
    if (switching) {
      if (best.age < 30) {
        vpn!.switchTo!(best.ip);
      } else {
        setState(() => note = 'Waiting for a fresh server check-in.');
      }
    } else {
      _connect(best.ip);
    }
  }

  bool profileMissing = false;
  String? checkingSwitch, _loadingCountry;
  bool _waitingForList = false;
  Future<void>? inFlight;
  bool loading = false, fresh = false;
  String? note, clientIp;
  late final _origin = SessionOrigin(() {
    if (mounted) setState(() {});
  });
  String? get originIp => _origin.address;
  bool _hidden = true, _privacyReady = false;

  void _connect(String ip) {
    final current = vpn!;
    _origin.prepare(
      !_hidden && current.statusKnown && !current.active ? clientIp : null,
    );
    current.connect(ip);
    // A rejected tap can return without a status transition. Only an
    // accepted start enters the preparing or active state in the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && vpn?.busy != true && vpn?.active != true) {
        _origin.cancelAttempt();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hidden = AccountGate.hideIp(context);
    _privacyReady = AccountGate.privacyLoaded(context);
    _syncOrigin();
  }

  void _syncOrigin() {
    final current = vpn;
    if (!_privacyReady || current == null) {
      _origin.reset();
      return;
    }
    if (_hidden) _origin.cancelAttempt();
    if (!current.statusKnown || !foreground) {
      if (_hidden) {
        _origin.reset();
      } else {
        _origin.suspend();
      }
      return;
    }
    if (!current.active) {
      if (!current.busy) _origin.reset();
      return;
    }
    final id = current.counterSession;
    if (id != null) {
      _origin.observe(id, current.sessionOrigin, hidden: _hidden);
    } else {
      _origin.suspend();
    }
  }

  Timer? expiry, polling;
  bool foreground = true;
  int epoch = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    polling = Timer.periodic(directoryRefreshInterval, (_) {
      if (foreground && vpn?.active != true && vpn?.busy != true) {
        unawaited(refresh(background: true, automatic: true));
      }
    });
    if (widget.fetch == fetchDirectory) unawaited(restore());
    unawaited(refresh(automatic: true));
  }

  @override
  void didUpdateWidget(ServerAtlas oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.tablet ?? oldWidget.phone;
    _syncOrigin();
    if (old?.gateway == vpn?.gateway &&
        old?.active == vpn?.active &&
        old?.counterSession == vpn?.counterSession) {
      if (foreground &&
          vpn?.active == true &&
          gate.update(vpn?.degraded == true)) {
        unawaited(refresh(background: true, automatic: true));
      }
      return;
    }
    gate.update(false);
    explicitChoice = null;
    epoch++;
    checkingSwitch = null;
    loading = fresh = recheck = false;
    expiry?.cancel();
    clientIp = null;
    if (foreground) unawaited(refresh(automatic: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      _syncOrigin();
      unawaited(refresh(automatic: true));
    } else {
      _origin.suspend();
      epoch++;
      offlineRetry?.cancel();
      expiry?.cancel();
      statsRefresh.cancel();
      setState(() {
        clientIp = null;
        checkingSwitch = null;
        recheck = fresh = loading = false;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _origin.reset();
    search.dispose();
    statsRefresh.cancel();
    warmup.cancel();
    offlineRetry?.cancel();
    polling?.cancel();
    expiry?.cancel();
    super.dispose();
  }

  Timer? offlineRetry;
  int retrySeconds = 3;

  // A failed cold read should recover without requiring a manual Refresh.
  // Never retry a withheld or restricted listing, or trigger Connect here.
  void retryEmptyDirectory() {
    if (vpn?.active == true ||
        servers.isNotEmpty ||
        note != 'Directory unavailable') {
      return;
    }
    offlineRetry = Timer(Duration(seconds: retrySeconds), () {
      if (mounted && foreground && !loading && vpn?.active != true) {
        unawaited(refresh(automatic: true));
      }
    });
    retrySeconds = (retrySeconds * 2).clamp(3, 60);
  }

  Future<void> refresh({
    bool background = false,
    String? country,
    bool automatic = false,
    bool full = false,
  }) {
    if (!foreground) return Future.value();
    if (loading) return inFlight!;
    offlineRetry?.cancel();
    _loadingCountry = country;
    return inFlight = fetchView(background, country, automatic, full);
  }

  Future<void> fetchView(
    bool background,
    String? country,
    bool automatic,
    bool full,
  ) async {
    final request = ++epoch;
    var listingWasWithheld = false;
    statsRefresh.cancel();
    setState(() {
      recheck = false;
      loading = true;
      if (!background) {
        fresh = false;
        clientIp = null;
      }
      note = null;
    });
    try {
      if (vpn?.active == true &&
          vpn?.gateway == null &&
          country == null &&
          widget.fetch == fetchDirectory) {
        return;
      }
      if (automatic) {
        final withheld = await widget.withheld();
        if (!mounted || request != epoch) return;
        // A tap that joined this load asked for the list.
        if (withheld && !_waitingForList) throw DirectoryWithheld();
      }
      final result = await directoryView(
        widget.fetch,
        servers,
        country: country,
        gateway:
            !full &&
                vpn?.active == true &&
                !AccountGate.hasDirectAccess(context)
            ? vpn?.gateway
            : null,
      );
      if (!mounted || request != epoch) return;
      expiry?.cancel();
      clientIp = result.clientIp;
      if (vpn?.statusKnown == true &&
          vpn?.active == false &&
          vpn?.busy == false) {
        _origin.cancelAttempt();
      }
      warmup.observe(result, () {
        if (mounted && foreground && request == epoch) {
          unawaited(
            refresh(background: true, country: country, automatic: true),
          );
        }
      });
      received = true;
      profileMissing = result.profileUnavailable;
      servers = result
          .forAccess(
            free: AccountGate.requiresFreeCapacity(context),
            reconnect: AccountGate.hasDirectAccess(context),
          )
          .nodes;
      widget.directory?.value = (servers, DateTime.now());
      expanded.retainAll(servers.map((s) => s.country));
      statsRefresh.schedule(servers, expanded, (country) {
        if (mounted &&
            foreground &&
            vpn?.active != true &&
            vpn?.busy != true &&
            !loading) {
          unawaited(
            refresh(background: true, country: country, automatic: true),
          );
        }
      });
      if (explicitChoice case final requested?) {
        explicitChoice = resolveTarget(servers, requested);
      }
      fresh = servers.any((s) => !s.saved);
      recheck = servers.any((s) => s.saved);
      note = fresh
          ? null
          : servers.isEmpty
          ? 'No VPN servers are currently available.'
          : 'No current gateways in this group.';
      if (fresh) {
        retrySeconds = 3;
        scheduleExpiry(0);
      }
    } on DirectoryWithheld {
      if (request == epoch) {
        // Preserve the stale-directory checks even when saved rows need no caption.
        listingWasWithheld = true;
        servers = [for (final n in servers) n.savedCopy];
        note = servers.isEmpty
            ? 'Not connected. Refresh to load servers.'
            : null;
      }
    } on DirectoryRestricted {
      if (request == epoch) note = 'Restricted directory';
    } on FormatException catch (error) {
      if (request == epoch) {
        note = error.message == 'Stale directory'
            ? 'Check automatic date and time, then refresh.'
            : 'Directory unavailable';
      }
    } catch (_) {
      if (request == epoch) note = 'Directory unavailable';
    } finally {
      if (mounted && request == epoch) {
        setState(() {
          if (listingWasWithheld || note != null) {
            if (note != null && servers.isNotEmpty) {
              note = '$note · Saved list';
            }
            fresh = false;
            recheck = servers.any((n) => n.saved);
            clientIp = null;
            expiry?.cancel();
          }
          loading = false;
        });
        retryEmptyDirectory();
      }
    }
  }

  // Each heartbeat has its own deadline. One stale node must not disable the others.
  void scheduleExpiry(int elapsed) {
    final next = nextDirectoryExpiry(servers, elapsed);
    if (next == null) return;
    expiry = Timer(Duration(seconds: next - elapsed), () {
      if (!mounted) return;
      setState(() {
        servers = expireDirectory(servers, next);
        widget.directory?.value = (servers, widget.directory?.value.$2);
        recheck = servers.any((n) => n.saved);
        fresh = servers.any((n) => !n.saved);
        if (fresh) scheduleExpiry(next);
      });
    });
  }

  bool isOpen(String country, ServerSearch filter) => filter.active
      ? !collapsedMatches.contains(country)
      : expanded.contains(country);

  void selectPoint(VpnNode point) {
    final node = servers.where((server) => server.id == point.id).firstOrNull;
    if (node == null) return;
    unawaited(refresh(background: true, country: point.country));
    setState(() {
      search.clear();
      collapsedMatches.clear();
      expanded.add(point.country);
      if (AccountGate.present(context) && vpn?.active == false) {
        explicitChoice = node;
      } else {
        _city.reveal(point.id);
      }
    });
  }

  // Avoid inventing coordinates for locations the directory does not geocode.
  @override
  Widget build(BuildContext context) {
    final primary = AccountGate.primaryAction(context);
    final points = widget.separateStatistics
        ? const <VpnNode>[]
        : servers.map(directoryMarker).whereType<VpnNode>().toList();
    final connected = vpn?.connected(servers);
    if (widget.tablet case final vpn?) {
      final best =
          explicitChoice ??
          leastBusy(servers) ??
          servers.where((s) => s.canRecheck).firstOrNull;
      final free = AccountGate.freePeriod(context) != null;
      return _TabletDashboard(
        vpn: vpn,
        selectedCity: explicitChoice?.city,
        onSelect: selectPoint,
        clearSelection: () => setState(() => explicitChoice = null),
        quick:
            AccountGate.waiting(context) ||
                vpn.busy ||
                vpn.active ||
                (primary == null &&
                    !profileMissing &&
                    (best == null || (!loading && !fresh && !recheck)))
            ? null
            : () => connectCountry(
                best?.country ?? servers.firstOrNull?.country ?? '',
                explicitChoice,
                free,
                explicitChoice == null,
              ),
        connectCountry: connectCountry,
        regional: _regionalChoice,
        canCheck:
            !AccountGate.waiting(context) &&
            checkingSwitch == null &&
            (loading || fresh || recheck),
        checkingSwitch: checkingSwitch,
        connectNode: (s) => connectCountry(s.country, s),
        connected: connected,
        device: widget.devicePanel!,
        servers: servers,
        points: points,
        clientIp: AccountGate.hideIp(context) ? null : clientIp,
        originIp: AccountGate.hideIp(context) ? null : originIp,
        note: loading && servers.isEmpty ? 'Fetching servers…' : note,
        fresh: fresh,
        expanded: expanded,
        expandCountry: (c) => unawaited(refresh(background: true, country: c)),
        refresh: loading ? null : refresh,
      );
    }
    final filter = ServerSearch(
      search.text,
      hideIp: AccountGate.hideIp(context),
    );
    final visible = servers.where(filter.matches).toList();
    final focus = points.where((p) => p.id == connected?.id).firstOrNull;
    final strings = JourneyStrings.of(context);
    final phone = widget.phone;
    final consumer = AccountGate.present(context);
    final period = AccountGate.freePeriod(context);
    final choice =
        explicitChoice ??
        leastBusy(servers) ??
        servers.where((s) => s.canRecheck).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (consumer && phone != null) ...[
          if (phone.active)
            FilledButton(
              onPressed: phone.busy ? null : phone.disconnect,
              child: Text(strings.disconnect),
            ),
          if (phone.showDashboardStatus)
            Semantics(
              liveRegion: true,
              child: Text(
                strings.localize(phone.message ?? 'Checking protection…'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          if ((clientIp != null || (phone.active && originIp != null)) &&
              !AccountGate.hideIp(context))
            IpDetailsButton(
              visible: clientIp,
              origin: originIp,
              disconnected: phone.statusKnown && !phone.active,
              verified:
                  phone.active && phone.verified && phone.gateway == clientIp,
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      '${strings.localize('Visible IP')} · ${clientIp ?? '—'}',
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.info_outline,
                    size: 17,
                    color: Palette.secondary,
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          if (!phone.active)
            FilledButton(
              onPressed: phone.busy || AccountGate.waiting(context)
                  ? null
                  : primary == null &&
                        !profileMissing &&
                        (choice == null || (!loading && !fresh && !recheck))
                  ? null
                  : () => connectCountry(
                      choice?.country ?? servers.firstOrNull?.country ?? '',
                      explicitChoice,
                      period != null,
                      explicitChoice == null,
                    ),
              child: Text(
                primary != null
                    ? strings.localize(primary)
                    : explicitChoice == null
                    ? strings.automatic
                    : strings.connectTo(explicitChoice!.city),
              ),
            ),
          if (explicitChoice != null && !phone.active)
            TextButton(
              onPressed: () => setState(() => explicitChoice = null),
              child: Text(strings.localize('Use automatic selection')),
            ),
        ],
        if (!widget.separateStatistics) ...[
          if (!consumer)
            Row(
              children: [
                Image.asset('assets/fortis_mark.png', width: 28, height: 28),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'FortisNet VPN',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          SizedBox(
            height: (MediaQuery.sizeOf(context).height * .30).clamp(180, 320),
            child: StatisticsPanel(
              gateway: AccountGate.hideIp(context) ? null : connected?.ip,
              globe: NetworkGlobe(
                nodes: points,
                selected: focus,
                onSelect: (point) => inspectLocation(
                  context,
                  point,
                  servers,
                  () => selectPoint(point),
                ),
              ),
            ),
          ),
        ],
        SizedBox(height: AppTheme.cardGap(context)),
        Row(
          key: const ValueKey('server-search-row'),
          children: [
            Expanded(
              child: ServerSearchField(
                controller: search,
                onChanged: () => setState(collapsedMatches.clear),
              ),
            ),
            IconButton(
              tooltip: strings.localize('Refresh'),
              onPressed: loading ? null : refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        SizedBox(height: AppTheme.cardGap(context)),
        if (note != null)
          Text(
            consumer && note == 'Directory unavailable' && servers.isEmpty
                ? strings.localize(
                    'No servers available. Check your connection and tap Refresh.',
                  )
                : note!,
            style: const TextStyle(color: Palette.secondary),
          ),
        if (visible.isEmpty && servers.isNotEmpty)
          Text(strings.localize('No matching servers')),
        for (final group in byCountry(visible).entries) ...[
          CountryHeader(
            name: group.key,
            switching: vpn?.active == true,
            search: filter,
            selected: connected?.country == group.key,
            nodes: servers.where((s) => s.country == group.key).toList(),
            fresh: fresh,
            expanded: isOpen(group.key, filter),
            onToggle: () {
              if (filter.active) {
                setState(() {
                  if (!collapsedMatches.add(group.key)) {
                    collapsedMatches.remove(group.key);
                  }
                });
                return;
              }
              setState(() {
                if (!expanded.add(group.key)) expanded.remove(group.key);
              });
              if (expanded.contains(group.key)) {
                unawaited(refresh(background: true, country: group.key));
              }
            },
            onConnect:
                !AccountGate.waiting(context) &&
                    (loading || fresh || recheck) &&
                    group.value.any((s) => s.canRecheck) &&
                    (vpn?.active == false ||
                        (connected?.country != group.key &&
                            group.value.any(_regionalChoice))) &&
                    vpn?.busy == false
                ? () => connectCountry(group.key)
                : null,
          ),
          if (isOpen(group.key, filter))
            for (final s in group.value)
              CountryNodeRow(
                key: _city.keyFor(s.id),
                last: s == group.value.last,
                child: Material(
                  color: s.id == connected?.id
                      ? Palette.selectedNode
                      : Palette.sidebar,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                    side: BorderSide(
                      color: s.id == connected?.id
                          ? Palette.accent
                          : Palette.line,
                    ),
                  ),
                  child: ListTile(
                    onTap: nodeAction(s),
                    selected: s.id == connected?.id,
                    dense: true,
                    minVerticalPadding: 4,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    title: filter.label(
                      s.city,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: filter.label(
                      filter.hideIp ? '' : s.ip,
                      suffix: filter.hideIp
                          ? (fresh ? s.loadLabel : strings.localize('Saved'))
                          : fresh
                          ? ' · ${s.loadLabel}'
                          : '',
                      semanticsLabel: fresh
                          ? s.loadLabel
                          : strings.localize('Saved'),
                      style: const TextStyle(
                        color: Palette.secondary,
                        fontSize: 12,
                      ),
                    ),
                    trailing:
                        vpn != null &&
                            !vpn!.active &&
                            s.canRecheck &&
                            (fresh || recheck)
                        ? TextButton(
                            onPressed: nodeAction(s),
                            child: Text(strings.localize('Connect')),
                          )
                        : vpn?.canSwitch(s, servers) == true ||
                              _regionalChoice(s)
                        ? TextButton(
                            onPressed: nodeAction(s),
                            child: Text(
                              checkingSwitch == s.id ? 'Checking…' : 'Switch',
                            ),
                          )
                        : Text(
                            !fresh || s.saved
                                ? 'Saved'
                                : s.vpnReady
                                ? 'Listed'
                                : 'Discovery',
                            style: TextStyle(
                              color: fresh ? Palette.accent : Palette.secondary,
                            ),
                          ),
                  ),
                ),
              ),
        ],
        if (!consumer)
          const Text(
            'Your enrolled profile determines the VPN server.',
            style: TextStyle(color: Palette.secondary, fontSize: 12),
          ),
      ],
    );
  }
}
