import 'Service/client_history.dart';
import 'Service/app_updates.dart';
import 'statistics_panel.dart';
import 'country_label.dart';

import 'dart:io' show Platform;

import 'account.dart';
import 'android_lab.dart';
import 'ios_vpn.dart';

import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';

import 'Service/preview_vpn_service.dart';
import 'Service/vpn_service.dart';
import 'advanced_connect_dialog.dart';
import 'desktop_tray.dart';
import 'discovery_dashboard.dart';
import 'link_dashboard.dart';
import 'network_globe.dart';
import 'palette.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(ClientHistory.shared.start());
  final app = Platform.isIOS
      ? const IosVpnApp()
      : Platform.isAndroid
      ? const AndroidLab()
      : FortisVpnApp(
          service: const PreviewVpnService(),
          discovery:
              Platform.isMacOS &&
              !const bool.fromEnvironment("FORTISWIRE_PREVIEW"),
          tray: DesktopTray.forCurrentPlatform(),
          controlPath: kDebugMode
              ? const String.fromEnvironment('FORTISWIRE_CONTROL')
              : '',
        );
  runApp(
    accountEnabled && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)
        ? AccountGate(
            // The public policy check never needs the signed-in session.
            createUpdates: (storage) => AppUpdates(
              () => AccountClient().request('vpn/app-update'),
              storage,
            ),
            directDistribution: const bool.hasEnvironment('FORTIS_DIRECT_DISTRIBUTION')
                ? const bool.fromEnvironment('FORTIS_DIRECT_DISTRIBUTION')
                : kDebugMode && Platform.isMacOS,
            // The tester banner is independent of live catalogue availability.
            // An explicit false is reserved for permanently sales-disabled builds.
            enablePurchases: const bool.fromEnvironment(
              'FORTIS_PAYMENTS',
              defaultValue: true,
            ),
            child: app,
          )
        : app,
  );
}

class FortisVpnApp extends StatelessWidget {
  const FortisVpnApp({
    required this.service,
    this.tray,
    this.controlPath = '',
    this.discovery = false,
    super.key,
  });
  final String controlPath;
  final bool discovery;

  final VpnService service;
  final DesktopTray? tray;

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData(
      brightness: Brightness.dark,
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
      useMaterial3: true,
    );
    final page = kDebugMode && controlPath.isNotEmpty
        ? LinkDashboard(path: controlPath, tray: tray)
        : discovery
        ? DiscoveryDashboard(tray: tray)
        : VpnDashboard(service: service, tray: tray);
    if (AccountGate.present(context)) return Theme(data: theme, child: page);
    return MaterialApp(
      title: 'FortisNet VPN',
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: page,
    );
  }
}

class VpnDashboard extends StatefulWidget {
  const VpnDashboard({required this.service, this.tray, super.key});
  final VpnService service;
  final DesktopTray? tray;

  @override
  State<VpnDashboard> createState() => _VpnDashboardState();
}

class _VpnDashboardState extends State<VpnDashboard> {
  final _search = TextEditingController();
  final _countryScroll = ScrollController();
  final _expanded = <String>{};
  final _countryKeys = <String, GlobalKey>{};
  List<VpnNode> _nodes = const [];
  VpnNode? _browsed;
  VpnNode? _connected;
  bool _loading = true;
  bool _busy = false;
  bool _trayReady = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_startTray());
  }

  @override
  void dispose() {
    widget.tray?.dispose();
    _countryScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final nodes = await widget.service.loadNodes();
      if (!mounted) return;
      setState(() {
        _nodes = nodes;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load nodes.';
      });
    }
    await _updateTray();
  }

  VpnNode? _fastest({String? countryCode}) {
    VpnNode? fastest;
    for (final node in _nodes) {
      if (countryCode != null && node.countryCode != countryCode) continue;
      if (fastest == null || node.latencyMs < fastest.latencyMs) fastest = node;
    }
    return fastest;
  }

  Future<void> _startTray() async {
    final tray = widget.tray;
    if (tray == null) return;
    try {
      await tray.start(_onTrayConnection);
      if (!mounted) {
        tray.dispose();
        return;
      }
      _trayReady = true;
      await _updateTray();
    } catch (error) {
      debugPrint('Desktop tray initialization failed: $error');
    }
  }

  Future<void> _updateTray() async {
    if (!_trayReady || !mounted) return;
    try {
      await widget.tray?.update(
        TraySnapshot(
          nodes: _nodes,
          connected: _connected,
          busy: _busy,
          error: _error,
        ),
      );
    } catch (error) {
      debugPrint('Desktop tray update failed: $error');
    }
  }

  void _select(VpnNode node, {bool fromMap = false}) {
    setState(() {
      _browsed = node;
      _expanded.add(node.countryCode);
      if (fromMap) _search.clear();
    });
    if (fromMap) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _browsed?.id != node.id) return;
        final country = _countryKeys[node.countryCode]?.currentContext;
        if (country != null) {
          Scrollable.ensureVisible(
            country,
            duration: const Duration(milliseconds: 220),
            alignment: .15,
          );
        }
      });
    }
  }

  Future<void> _toggleConnection() =>
      _changeConnection(_connected == null ? (_browsed ?? _fastest()) : null);

  Future<void> _onTrayConnection(String? countryCode) async {
    if (countryCode == null && _connected != null) {
      await _changeConnection(null);
      return;
    }
    final node = _fastest(countryCode: countryCode);
    if (node != null) await _changeConnection(node);
  }

  Future<void> _changeConnection(VpnNode? next) async {
    if (_busy || _connected?.id == next?.id) return;
    if (next != null) _select(next);
    setState(() {
      _busy = true;
      _error = null;
    });
    unawaited(_updateTray());
    try {
      if (_connected != null) {
        await widget.service.disconnect();
        if (!mounted) return;
        setState(() => _connected = null);
      }
      if (next != null) {
        await widget.service.connect(next);
        if (mounted) setState(() => _connected = next);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not change the preview connection.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _browsed = null;
        });
        await _updateTray();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final search = _search.text.trim().toLowerCase();
    final countries = <String, List<VpnNode>>{};
    for (final node in _nodes) {
      if (search.isEmpty ||
          [
            node.country,
            node.city,
            node.id,
          ].any((name) => name.toLowerCase().contains(search))) {
        (countries[node.countryCode] ??= []).add(node);
      }
    }
    final buttonLabel = _busy
        ? (_connected == null ? 'Simulating…' : 'Disconnecting…')
        : (_connected == null ? 'Simulate connection' : 'Disconnect preview');

    return Scaffold(
      body: Column(
        children: [
          const _Header(),
          Expanded(
            child: Row(
              children: [
                SizedBox(
                  width: 308,
                  child: ColoredBox(
                    color: Palette.sidebar,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Locations',
                                style: TextStyle(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                '${{for (final node in _nodes) node.countryCode}.length} countries · ${_nodes.length} sample nodes',
                                style: const TextStyle(
                                  color: Palette.secondary,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 17),
                              TextField(
                                controller: _search,
                                onChanged: (_) => setState(() {}),
                                style: const TextStyle(fontSize: 13),
                                decoration: InputDecoration(
                                  hintText: 'Search countries or cities',
                                  hintStyle: const TextStyle(
                                    color: Palette.secondary,
                                  ),
                                  prefixIcon: const Icon(
                                    Icons.search,
                                    size: 18,
                                    color: Palette.secondary,
                                  ),
                                  suffixIcon: search.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Clear search',
                                          icon: const Icon(
                                            Icons.close,
                                            size: 17,
                                          ),
                                          onPressed: () =>
                                              setState(_search.clear),
                                        ),
                                  filled: true,
                                  fillColor: Palette.background,
                                  isDense: true,
                                  enabledBorder: _searchBorder(Palette.line),
                                  focusedBorder: _searchBorder(Palette.accent),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: _loading
                              ? const Center(child: CircularProgressIndicator())
                              : countries.isEmpty
                              ? Center(
                                  child: Text(
                                    search.isEmpty
                                        ? 'No nodes available'
                                        : 'No matching locations',
                                    style: const TextStyle(
                                      color: Palette.secondary,
                                    ),
                                  ),
                                )
                              : Scrollbar(
                                  controller: _countryScroll,
                                  child: SingleChildScrollView(
                                    controller: _countryScroll,
                                    padding: const EdgeInsets.fromLTRB(
                                      13,
                                      0,
                                      13,
                                      12,
                                    ),
                                    child: Column(
                                      children: [
                                        for (final entry in countries.entries)
                                          _CountryGroup(
                                            key: _countryKeys.putIfAbsent(
                                              entry.key,
                                              GlobalKey.new,
                                            ),
                                            nodes: entry.value,
                                            expanded:
                                                search.isNotEmpty ||
                                                _expanded.contains(entry.key),
                                            onToggle: search.isEmpty
                                                ? () => setState(() {
                                                    if (!_expanded.remove(
                                                      entry.key,
                                                    )) {
                                                      _expanded.add(entry.key);
                                                    }
                                                  })
                                                : null,
                                            selected: _connected,
                                            connected: _connected,
                                            onSelect: _select,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                        _ConnectionPanel(
                          onApproved: () {
                            if (mounted &&
                                !_busy &&
                                _connected == null &&
                                widget.service is PreviewVpnService) {
                              unawaited(_toggleConnection());
                            }
                          },
                          testAccess:
                              kDebugMode &&
                                  widget.service is PreviewVpnService &&
                                  !_busy &&
                                  _connected == null &&
                                  _nodes.isNotEmpty
                              ? (widget.service as PreviewVpnService).canConnect
                              : null,
                          connected: _connected,
                          error: _error,
                          buttonLabel: buttonLabel,
                          onPressed: _busy || _nodes.isEmpty
                              ? null
                              : _toggleConnection,
                        ),
                      ],
                    ),
                  ),
                ),
                const VerticalDivider(width: 1, color: Palette.line),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 19, 20, 20),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Palette.line),
                        gradient: const RadialGradient(
                          center: Alignment(0, -.07),
                          radius: 1.1,
                          colors: [
                            Color(0xff142935),
                            Palette.map,
                            Color(0xff0d1821),
                          ],
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 17, 20, 17),
                        child: StatisticsPanel(
                          globe: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: 4),
                              const Text(
                                'Drag to rotate · Select a marker to view its node',
                                style: TextStyle(
                                  color: Palette.secondary,
                                  fontSize: 12,
                                ),
                              ),
                              Expanded(
                                child: NetworkGlobe(
                                  nodes: _nodes,
                                  selected: _connected,
                                  onSelect: (node) => inspectLocation(
                                    context,
                                    node,
                                    const [],
                                    () => _select(node, fromMap: true),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              _NodeDetails(node: _connected ?? _browsed),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static OutlineInputBorder _searchBorder(Color color) => OutlineInputBorder(
    borderSide: BorderSide(color: color),
    borderRadius: BorderRadius.circular(9),
  );
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Palette.line)),
      ),
      child: Row(
        children: [
          Image.asset(
            'assets/fortis_mark.png',
            width: 29,
            height: 29,
            excludeFromSemantics: true,
          ),
          const SizedBox(width: 10),
          const Text(
            'FortisNet VPN',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              letterSpacing: .15,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xff282721),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xff4b4030)),
            ),
            child: const Text(
              'Offline preview',
              style: TextStyle(
                color: Palette.muted,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CountryGroup extends StatelessWidget {
  const _CountryGroup({
    super.key,
    required this.nodes,
    required this.expanded,
    required this.onToggle,
    required this.selected,
    required this.connected,
    required this.onSelect,
  });

  final List<VpnNode> nodes;
  final bool expanded;
  final VoidCallback? onToggle;
  final VpnNode? selected;
  final VpnNode? connected;
  final ValueChanged<VpnNode> onSelect;

  @override
  Widget build(BuildContext context) {
    final country = nodes.first;
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Material(
        color: expanded ? const Color(0xff182a35) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Semantics(
              button: onToggle != null,
              expanded: onToggle != null ? expanded : null,
              child: InkWell(
                onTap: onToggle,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      _Flag(node: country),
                      const SizedBox(width: 10),
                      Expanded(
                        child: CountryLabel(
                          country.country,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '${nodes.length}',
                        style: const TextStyle(
                          color: Palette.secondary,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        color: Palette.secondary,
                        size: 17,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (expanded)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                child: Column(
                  children: [
                    for (final node in nodes)
                      Semantics(
                        button: true,
                        selected: selected?.id == node.id,
                        child: Material(
                          color: selected?.id == node.id
                              ? const Color(0xff23444c)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () => onSelect(node),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(13, 8, 9, 8),
                              child: Row(
                                children: [
                                  Icon(
                                    connected?.id == node.id
                                        ? Icons.check_circle_outline
                                        : Icons.place_outlined,
                                    size: 15,
                                    color:
                                        selected?.id == node.id ||
                                            connected?.id == node.id
                                        ? Palette.accent
                                        : Palette.secondary,
                                  ),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          node.city,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        Text(
                                          node.id,
                                          style: const TextStyle(
                                            color: Palette.secondary,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    '${node.latencyMs} ms',
                                    style: const TextStyle(
                                      color: Palette.secondary,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Flag extends StatelessWidget {
  const _Flag({required this.node});
  final VpnNode node;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        width: 34,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xff1d313c),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(node.flag, style: const TextStyle(fontSize: 17, height: 1)),
      ),
    );
  }
}

class _NodeDetails extends StatelessWidget {
  const _NodeDetails({required this.node});

  final VpnNode? node;

  @override
  Widget build(BuildContext context) {
    final current = node;
    return Container(
      constraints: const BoxConstraints(minHeight: 63),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: Palette.surface,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Palette.line),
      ),
      child: current == null
          ? const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Select a node to see its details',
                style: TextStyle(color: Palette.secondary),
              ),
            )
          : Row(
              children: [
                _Flag(node: current),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        current.city,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${current.country} · ${current.id}',
                        style: const TextStyle(
                          color: Palette.secondary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                const Text(
                  'Sample latency',
                  style: TextStyle(color: Palette.secondary, fontSize: 11),
                ),
                const SizedBox(width: 8),
                Text(
                  '${current.latencyMs} ms',
                  style: const TextStyle(
                    color: Palette.accent,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
    );
  }
}

class _ConnectionPanel extends StatelessWidget {
  final VoidCallback onApproved;
  final bool Function(String)? testAccess;
  const _ConnectionPanel({
    required this.onApproved,
    required this.testAccess,
    required this.connected,
    required this.error,
    required this.buttonLabel,
    required this.onPressed,
  });

  final VpnNode? connected;
  final String? error;
  final String buttonLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 13, 18, 16),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Palette.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                connected == null
                    ? Icons.shield_outlined
                    : Icons.verified_user_outlined,
                size: 17,
                color: connected == null ? Palette.muted : Palette.accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  connected == null
                      ? 'Disconnected'
                      : 'Simulated · ${connected!.city}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            error ?? 'This preview does not route traffic.',
            style: const TextStyle(color: Palette.secondary, fontSize: 11),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: onPressed,
                  icon: Icon(
                    connected == null
                        ? Icons.power_settings_new
                        : Icons.stop_circle_outlined,
                    size: 17,
                  ),
                  label: Text(buttonLabel),
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                    minimumSize: const Size(0, 38),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                tooltip: 'Advanced Connect',
                icon: const Icon(Icons.tune, size: 18),
                onPressed: () async {
                  final approved = await showDialog<bool>(
                    context: context,
                    builder: (_) =>
                        AdvancedConnectDialog(canConnect: testAccess),
                  );
                  if (approved == true &&
                      context.mounted &&
                      testAccess != null) {
                    onApproved();
                  }
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
