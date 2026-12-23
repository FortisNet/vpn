import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('hovering over each footer reading explains its calculation', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppStatsFooter(
            TrafficHistory(),
            gateway: '192.0.2.1',
          ),
        ),
      ),
    );
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    for (final (label, explanation) in [
      ('App CPU', '100% means one full core'),
      ('App Memory', '1,048,576'),
      ('Node CPU', 'all cores on the VPN server'),
    ]) {
      await mouse.moveTo(t.getCenter(find.textContaining(label)));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(
        find.textContaining(explanation, findRichText: true),
        findsOneWidget,
      );
      await mouse.moveTo(const Offset(1, 1));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
    }
    await mouse.removePointer();
  });

  testWidgets(
    'live client count expires in the open CPU dialog independently of CPU',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: AppStatsFooter(
              TrafficHistory(),
              gateway: '192.0.2.1',
              measuredAt: DateTime.now(),
              node: const RegisteredNode(
                'lon',
                'London, UK',
                '192.0.2.1',
                1,
                true,
                false,
                19,
                false,
                12,
                null,
                false,
                4,
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byIcon(Icons.info_outline));
      await t.pumpAndSettle();
      expect(find.text('Connected clients · 4'), findsOneWidget);
      await t.pump(const Duration(seconds: 20));
      await t.pump();
      expect(find.text('Connected clients · Unavailable'), findsOneWidget);
      expect(find.textContaining('19% CPU'), findsOneWidget);
      await t.tap(find.text('Close'));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
    },
  );

  for (final width in [320.0, 900.0]) {
    testWidgets(
      'changing numbers and first sample preserve footer geometry at $width',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 640);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        final history = TrafficHistory();
        Widget page(int? cpu) => MaterialApp(
          home: Scaffold(
            bottomNavigationBar: AppStatsFooter(
              history,
              gateway: '192.0.2.1',
              measuredAt: DateTime.now(),
              node: RegisteredNode(
                'lon',
                'London, UK',
                '192.0.2.1',
                1,
                true,
                false,
                cpu,
              ),
            ),
          ),
        );
        List<Rect> geometry() => [
          t.getRect(find.byType(TrafficChart)),
          t.getRect(find.byType(VerticalDivider)),
          t.getRect(find.byIcon(Icons.info_outline)),
          for (final title in [
            '↓ Download',
            'Peak up',
            'Network jitter',
            'Uploaded',
          ])
            t.getRect(find.text(title)),
        ];
        await t.pumpWidget(page(null));
        final initial = geometry();
        history
          ..update(['0', '0', '0'])
          ..update(['1000000000', '123456789012', '987654321', 'q:1000:987']);
        await t.pumpWidget(page(100));
        expect(geometry(), initial);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'switching keeps the current node and hides both IPs on request',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 610);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final history = TrafficHistory()..update(['100', '1024', '2048']);
      Widget page(bool hide) => MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppStatsFooter(
            history,
            gateway: '192.0.2.1',
            target: '192.0.2.2',
            step: ConnectionStep.switching,
            hideIp: hide,
          ),
        ),
      );
      await t.pumpWidget(page(false));
      expect(
        t.getTopLeft(find.text('IP · 192.0.2.2')).dy,
        lessThan(t.getTopLeft(find.text('IP · 192.0.2.1')).dy),
      );
      await t.pumpWidget(page(true));
      expect(find.textContaining('192.0.2.'), findsNothing);
      expect(find.text('Switching gateways'), findsOneWidget);
      expect(find.text('1.0 KiB'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'session header and four-column grid use native totals and time',
    (t) async {
      final history = TrafficHistory()
        ..update(['0', '0', '0'])
        ..update(['1000000000', '1000000', '500000'])
        ..update([
          '2000000000',
          '1048576',
          '524288',
          'since:1763900000',
          'q:31:12',
        ]);
      expect(history.connectedAt?.millisecondsSinceEpoch, 1763900000000);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: AppStatsFooter(history, gateway: '192.0.2.1'),
          ),
        ),
      );
      expect(find.textContaining('Connected at '), findsOneWidget);
      expect(find.text('Connected at —'), findsNothing);
      expect(find.text('1.0 MiB'), findsOneWidget);
      expect(find.text('512.0 KiB'), findsOneWidget);
      expect(find.text('8.00 Mbps'), findsOneWidget);
      expect(find.text('4.00 Mbps'), findsOneWidget);
      expect(find.text('388.6 kbps'), findsOneWidget);
      expect(find.text('3.1%'), findsOneWidget);
      expect(find.text('12 ms'), findsOneWidget);
      Offset at(String text) => t.getTopLeft(find.text(text));
      expect(at('Node CPU').dy, greaterThan(at('IP · 192.0.2.1').dy));
      expect(at('↓ Download').dy, greaterThan(at('Node CPU').dy));
      expect(at('↓ Download').dy, at('Uploaded').dy);
      expect(at('Peak down').dy, at('Network jitter').dy);
      expect(at('↓ Download').dx, at('Peak down').dx);
      expect(at('Uploaded').dx, at('Network jitter').dx);
      await t.tap(find.byIcon(Icons.info_outline));
      await t.pumpAndSettle();
      expect(find.textContaining('No recent CPU reading'), findsOneWidget);
      history.clear();
      expect(history.downloaded, isNull);
      expect(history.uploaded, isNull);
      expect(history.connectedAt, isNull);
    },
  );

  testWidgets('footer respects IP privacy, stale readings and peer changes', (
    t,
  ) async {
    final history = TrafficHistory();
    const node = RegisteredNode(
      'lon',
      'London, UK',
      '192.0.2.1',
      2,
      true,
      false,
      27,
    );
    Widget page(String ip, {bool hide = false}) => MaterialApp(
      home: Scaffold(
        bottomNavigationBar: AppStatsFooter(
          history,
          gateway: ip,
          node: node,
          hideIp: hide,
          measuredAt: DateTime.now().subtract(const Duration(seconds: 29)),
        ),
      ),
    );
    await t.pumpWidget(page(node.ip, hide: true));
    expect(find.byTooltip('Open node IP in browser'), findsNothing);
    expect(find.textContaining(node.ip), findsNothing);
    expect(find.textContaining('United Kingdom'), findsOneWidget);
    expect(find.text('27%'), findsNothing);
    await t.pumpWidget(page('192.0.2.3'));
    expect(find.byTooltip('Open node IP in browser'), findsOneWidget);
    expect(find.textContaining('United Kingdom'), findsNothing);
    expect(find.text('IP · 192.0.2.3'), findsOneWidget);
    expect(find.text('Node CPU'), findsOneWidget);
    expect(find.text('27%'), findsNothing);
  });

  testWidgets('Mac reads local counters without the native handler', (t) async {
    const channel = MethodChannel('fortiswire/macos');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(bottomNavigationBar: AppStatsFooter(null)),
      ),
    );
    await t.pump();
    expect(find.textContaining('MiB'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.textContaining('%'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  }, skip: !Platform.isMacOS);

  testWidgets(
    'compact footer samples only while idle and visible, then uses connected counters',
    (t) async {
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      final messenger = t.binding.defaultBinaryMessenger;
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'processMetrics');
        calls++;
        return [calls * 5000000000, calls * 125000, 5242880];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 610);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);

      Widget page(TrafficHistory? history) => MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppStatsFooter(
            history,
            gateway: '192.0.2.2',
            node: const RegisteredNode(
              'lon',
              'London, UK',
              '192.0.2.2',
              2,
              true,
              false,
              19,
            ),
            measuredAt: DateTime.now(),
          ),
        ),
      );

      await t.pumpWidget(page(null));
      await t.pump();
      expect(t.getSize(find.byType(AppStatsFooter)).height, 30);
      expect(find.text('App Memory  5.0 MiB'), findsOneWidget);
      expect(t.getTopLeft(find.text('App CPU  —')).dx, 12);
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(find.text('App CPU  2.5%'), findsOneWidget);
      for (final metric in ['App CPU  2.5%', 'App Memory  5.0 MiB']) {
        final text = t.widget<Text>(find.text(metric));
        expect(text.data, metric);
        expect(text.style?.fontWeight, FontWeight.w400);
        expect(text.style?.fontSize, 11);
        expect(text.style?.color, const Color(0xff8a949d));
      }
      if (Platform.isMacOS) {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await t.pump(const Duration(seconds: 5));
        await t.pump();
        expect(calls, 3);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      expect(
        t.getCenter(find.text('App CPU  2.5%')).dy,
        t.getCenter(find.text('App Memory  5.0 MiB')).dy,
      );
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump(const Duration(seconds: 15));
      expect(calls, Platform.isMacOS ? 3 : 2);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      expect(find.text('App CPU  —'), findsOneWidget);
      final history = TrafficHistory()
        ..update(['0', '0', '0', '0', '1048576', '0', '1048576'])
        ..update([
          '1000000000',
          '10',
          '100',
          '50000',
          '1048576',
          '50000',
          '2097152',
        ]);
      await t.pumpWidget(page(history));
      await t.pump(const Duration(seconds: 10));
      expect(calls, Platform.isMacOS ? 4 : 3);
      expect(find.text('App CPU  10.0%'), findsOneWidget);
      expect(find.text('App Memory  3.0 MiB'), findsOneWidget);
      expect(find.text('App CPU'), findsNothing);
      expect(find.text('App memory'), findsNothing);
      expect(find.byType(TrafficChart), findsOneWidget);
      expect(find.textContaining('London, United Kingdom'), findsOneWidget);
      expect(find.text('IP · 192.0.2.2'), findsOneWidget);
      expect(find.text('19%'), findsOneWidget);
      expect(find.text('Node CPU'), findsOneWidget);
      expect(find.text('Packet loss'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
