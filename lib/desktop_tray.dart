import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'Service/vpn_service.dart';
import 'traffic_chart.dart';

typedef TrayConnectionAction = Future<void> Function(String? countryCode);

class TraySnapshot {
  TraySnapshot({
    required List<VpnNode> nodes,
    required this.connected,
    required this.busy,
    required this.error,
    this.linkStatus,
    this.nodeLocation,
    this.nodeIp,
    this.traffic,
    this.cpu,
    this.appCpu = '—',
    this.appMemory = '—',
    this.packetLoss = '—',
    this.jitter = '—',
    this.linkActive = false,
    this.systemVpn = false,
    this.exitVerified,
  }) : countries =
           {for (final node in nodes) node.countryCode: node}.values.toList()
             ..sort((a, b) => a.countryCode.compareTo(b.countryCode));

  final List<VpnNode> countries;
  final VpnNode? connected;
  final bool busy;
  final String? error;

  final String? nodeLocation;
  final String? nodeIp;
  final List<Rate>? traffic;
  final int? cpu;
  final String appCpu, appMemory, packetLoss, jitter;

  Map<String, Object>? get chartPayload {
    final data = traffic;
    if (!systemVpn || !linkActive || data == null) return null;
    return {
      'download': formatRate(data.lastOrNull?.down),
      'upload': formatRate(data.lastOrNull?.up),
      'appCpu': appCpu,
      'appMemory': appMemory,
      'packetLoss': packetLoss,
      'jitter': jitter,
      'cpu': cpu == null ? '—' : '$cpu%',
      'points': [
        for (final p in trafficPoints(data)) [p.x, p.down, p.up],
      ],
    };
  }

  final String? linkStatus;
  final bool systemVpn;
  final bool? exitVerified;
  final bool linkActive;
  String get mode => systemVpn
      ? 'FortisWire'
      : linkStatus == null
      ? 'Offline preview'
      : 'Private lab';
  String get status =>
      linkStatus ??
      (busy
          ? 'Updating preview…'
          : connected == null
          ? 'Disconnected'
          : 'Simulated · ${connected!.city}');

  String get action => systemVpn
      ? (linkActive ? 'Disconnect' : 'Connect')
      : linkStatus != null
      ? (linkActive ? 'Disconnect' : 'Connect to peer')
      : connected == null
      ? 'Quick connect'
      : 'Disconnect preview';
  bool get canConnect => !busy && (linkStatus != null || countries.isNotEmpty);
}

abstract interface class DesktopTray {
  static DesktopTray? forCurrentPlatform() {
    if (Platform.isMacOS) return _MacTray();
    if (Platform.isWindows || Platform.isLinux) return _NativeMenuTray();
    return null;
  }

  Future<void> start(TrayConnectionAction onConnectionAction);
  Future<void> update(TraySnapshot snapshot);
  void dispose();
}

class _MacTray implements DesktopTray {
  static const _channel = MethodChannel('io.fortisnet.vpn/tray');

  @override
  Future<void> start(TrayConnectionAction onConnectionAction) async {
    _channel.setMethodCallHandler((call) {
      switch (call.method) {
        case 'quickConnect':
          return onConnectionAction(null);
        case 'connectCountry':
          return onConnectionAction(call.arguments as String);
        default:
          throw MissingPluginException(call.method);
      }
    });
  }

  @override
  Future<void> update(TraySnapshot snapshot) =>
      _channel.invokeMethod<void>('sync', {
        'status': snapshot.status,
        'location': snapshot.nodeLocation,
        'ip': snapshot.nodeIp,
        'chart': snapshot.chartPayload,
        'connected':
            snapshot.exitVerified ??
            (snapshot.connected != null || snapshot.linkActive),
        'mode': snapshot.mode,
        'countryCode': snapshot.connected?.countryCode,
        'action': snapshot.action,
        'enabled': snapshot.canConnect,
        'error': snapshot.error,
        'countries': [
          for (final node in snapshot.countries)
            {'code': node.countryCode, 'name': node.country, 'flag': node.flag},
        ],
      });

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(
      _channel.invokeMethod<void>('sync', {
        'mode': 'FortisWire',
        'status': 'Open VPN controls',
        'enabled': false,
      }),
    );
  }
}

class _NativeMenuTray with TrayListener, WindowListener implements DesktopTray {
  late final TrayConnectionAction _onConnectionAction;

  @override
  Future<void> start(TrayConnectionAction onConnectionAction) async {
    _onConnectionAction = onConnectionAction;
    await windowManager.ensureInitialized();
    await windowManager.setMinimumSize(const Size(850, 585));
    await trayManager.setIcon(
      Platform.isWindows ? 'assets/fortis_tray.ico' : 'assets/fortis_mark.png',
    );
    trayManager.addListener(this);
    if (Platform.isWindows) {
      windowManager.addListener(this);
      await windowManager.setPreventClose(true);
    }
  }

  @override
  Future<void> update(TraySnapshot snapshot) => trayManager.setContextMenu(
    Menu(
      items: [
        MenuItem(label: 'FortisNet VPN · ${snapshot.mode}', disabled: true),
        MenuItem(label: snapshot.status, disabled: true),
        if (snapshot.error case final error?)
          MenuItem(label: error, disabled: true),
        MenuItem.separator(),
        MenuItem(
          key: 'quick',
          label: snapshot.action,
          disabled: !snapshot.canConnect,
        ),
        if (snapshot.countries.isNotEmpty)
          MenuItem.submenu(
            label: 'Countries',
            disabled: !snapshot.canConnect,
            submenu: Menu(
              items: [
                for (final node in snapshot.countries)
                  MenuItem(
                    key: 'country:${node.countryCode}',
                    label: '${node.flag}  ${node.country}',
                  ),
              ],
            ),
          ),
        MenuItem.separator(),
        MenuItem(key: 'show', label: 'Show FortisNet VPN'),
        MenuItem(key: 'quit', label: 'Quit FortisNet VPN'),
      ],
    ),
  );

  @override
  void onTrayIconMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem item) {
    final key = item.key;
    switch (key) {
      case 'quick':
        unawaited(_onConnectionAction(null));
      case 'show':
        unawaited(windowManager.show());
      case 'quit':
        unawaited(_quit());
      default:
        if (key != null && key.startsWith('country:')) {
          unawaited(_onConnectionAction(key.substring('country:'.length)));
        }
    }
  }

  @override
  void onWindowClose() => unawaited(windowManager.hide());

  Future<void> _quit() async {
    await trayManager.destroy();
    await windowManager.destroy();
  }

  @override
  void dispose() {
    trayManager.removeListener(this);
    windowManager.removeListener(this);
  }
}
