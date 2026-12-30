import 'dart:async';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/fortiswire.dart';
import 'package:fortis_vpn/Service/preview_vpn_service.dart';
import 'package:fortis_vpn/desktop_tray.dart';
import 'package:fortis_vpn/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a denied test key never starts a preview', (tester) async {
    tester.view.physicalSize = const Size(1120, 730);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      FortisVpnApp(service: PreviewVpnService(canConnect: (_) => false)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Advanced Connect'));
    await tester.pumpAndSettle();
    expect(find.text('FortisWire diagnostics'), findsOneWidget);
    expect(find.textContaining('No VPN tunnel is active'), findsOneWidget);
    final field = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, 'sample');
    await tester.tap(find.text('Connect preview'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Test access denied'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.text('Disconnected'), findsWidgets);
  });

  testWidgets('approved test key starts a simulated connection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 730);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final tray = _FakeTray();
    final path = Platform.environment['FORTISWIRE_PREVIEW_LIBRARY'];
    final native = path == null ? null : DynamicLibrary.open(path);
    await tester.pumpWidget(
      FortisVpnApp(
        service: PreviewVpnService(
          canConnect: (key) => native == null
              ? key == 'any test'
              : FortisWire.canConnect(key, library: native),
        ),
        tray: tray,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Advanced Connect'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'any test',
    );
    await tester.tap(find.text('Connect preview'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Disconnect preview'), findsOneWidget);
    expect(tray.snapshot.status, contains('Simulated'));
  });

  testWidgets('tray and dashboard share the same preview connection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 730);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final tray = _FakeTray();
    await tester.pumpWidget(
      FortisVpnApp(service: const PreviewVpnService(), tray: tray),
    );
    await tester.pumpAndSettle();

    expect(tray.snapshot.countries.length, 10);
    expect(tray.snapshot.status, 'Disconnected');
    unawaited(tray.action(null));
    await tester.pump();
    expect(tray.snapshot.canConnect, isFalse);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(tray.snapshot.connected?.id, 'UK-LON-01');

    unawaited(tray.action('CA'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(tray.snapshot.connected?.id, 'CA-YUL-01');
    expect(find.text('Simulated · Montréal'), findsOneWidget);

    await tester.tap(find.text('Disconnect preview'));
    await tester.pumpAndSettle();
    expect(tray.snapshot.status, 'Disconnected');
  });

  testWidgets(
    'expands and searches country nodes, then simulates a connection',
    (tester) async {
      tester.view.physicalSize = const Size(1120, 730);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const FortisVpnApp(service: PreviewVpnService()));
      await tester.pumpAndSettle();

      final canada = find.text('Canada');
      await tester.ensureVisible(canada);
      await tester.tap(canada);
      await tester.pumpAndSettle();
      expect(find.text('Toronto'), findsOneWidget);
      await tester.tap(canada);
      await tester.pumpAndSettle();
      expect(find.text('Toronto'), findsNothing);

      await tester.enterText(find.byType(TextField), 'Tokyo');
      await tester.pumpAndSettle();
      expect(find.text('Japan'), findsOneWidget);
      await tester.tap(find.text('JP-TYO-01'));
      await tester.pumpAndSettle();
      expect(find.text('Japan · JP-TYO-01'), findsOneWidget);

      await tester.tap(find.text('Simulate connection'));
      await tester.pumpAndSettle();
      expect(find.text('Simulated · Tokyo'), findsOneWidget);
      await tester.tap(find.text('Disconnect preview'));
      await tester.pumpAndSettle();
      expect(find.text('Disconnected'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('globe marker selects its country and updates node details', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(850, 585);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const FortisVpnApp(service: PreviewVpnService()));
    await tester.pumpAndSettle();

    final newYork = find.byKey(const ValueKey('globe-node-US-NYC-01'));
    expect(newYork, findsOneWidget);
    await tester.tap(newYork);
    await tester.pumpAndSettle();
    expect(find.text('US-NYC-01'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('San Francisco'), findsNothing);
    await tester.tap(newYork);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show in servers'));
    await tester.pumpAndSettle();

    expect(find.text('United States · US-NYC-01'), findsOneWidget);
    expect(find.text('San Francisco'), findsOneWidget);
    await tester.tap(find.byTooltip('Rotate east'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Reset globe view'));
    await tester.pumpAndSettle();
    expect(newYork, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _FakeTray implements DesktopTray {
  late TrayConnectionAction action;
  late TraySnapshot snapshot;

  @override
  Future<void> start(TrayConnectionAction onConnectionAction) async {
    action = onConnectionAction;
  }

  @override
  Future<void> update(TraySnapshot snapshot) async => this.snapshot = snapshot;

  @override
  void dispose() {}
}
