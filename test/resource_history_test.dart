import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/resource_history.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'package:fortis_vpn/resource_sheet.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late DateTime now;
  late ResourceHistory history;

  setUp(() {
    now = DateTime.utc(2026, 12, 31, 23, 59);
    history = ResourceHistory(clock: () => now);
  });
  tearDown(() => history.dispose());

  test('one pair per minute including CPU warmup and true zero', () {
    history.record(double.nan, -1);
    expect(history.snapshot().points, isEmpty);
    history.record(null, 42);
    history.record(0, 90);
    history.record(150, 200);
    final sample = history.snapshot().points.single;
    expect(sample.cpu, 0);
    expect(sample.memory, 42);
    now = now.add(const Duration(minutes: 2));
    history.record(187, 0);
    final points = history.snapshot().points;
    expect(points.last.minute - points.first.minute, 2);
    expect(points.last.cpu, 187);
    expect(points.last.memory, 0);
  });

  test(
    'bounded to 120 minutes, ages out during sleep and rejects future points',
    () {
      for (var i = 0; i < 500; i++) {
        if (i > 0) now = now.add(const Duration(minutes: 1));
        history.record(10, i);
      }
      expect(history.snapshot().points, hasLength(120));
      expect(history.snapshot().points.first.memory, 380);
      now = now.subtract(const Duration(minutes: 1));
      expect(history.snapshot().points.last.memory, 498);
      now = now.add(const Duration(hours: 2));
      expect(history.snapshot().points, isEmpty);
    },
  );

  test('iOS combined and Android process stats survive a reconnect', () {
    final traffic = TrafficHistory(onResources: history.record);
    traffic.update(['1000000000', '1', '2', '0', '20', '0', '10']);
    traffic.update(['2000000000', '2', '3', '100000', '20', '50000', '10']);
    traffic.clear();
    expect(history.snapshot().points.single.cpu, 15);
    expect(history.snapshot().points.single.memory, 30);
    now = now.add(const Duration(minutes: 1));
    traffic.update(['1000000000', '1', '2', '0', '25'], singleProcess: true);
    traffic.update([
      '2000000000',
      '2',
      '3',
      '200000',
      '25',
    ], singleProcess: true);
    expect(history.snapshot().points.last.cpu, 20);
    expect(history.snapshot().points.last.memory, 25);
  });

  testWidgets('swipe through aligned readings, then drag the sheet down', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 610);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    for (var n = 0; n < 120; n++) {
      now = now.add(const Duration(minutes: 1));
      history.record(n.toDouble(), n * 1048576);
    }
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppStatsFooter(
            TrafficHistory(),
            resources: history,
          ),
        ),
      ),
    );
    await t.tap(find.text('CPU  —'));
    await t.pumpAndSettle();
    final center = t.getCenter(find.byType(ResourceCharts));
    final finger = await t.startGesture(center);
    await finger.moveBy(const Offset(-30, 0));
    await finger.moveTo(Offset(20, center.dy));
    await t.pump();
    expect(find.text('CPU  0.0%'), findsOneWidget);
    expect(find.text('Memory  0.0 MiB'), findsOneWidget);
    await finger.up();
    await t.pumpAndSettle();
    expect(find.text('CPU  119.0%'), findsOneWidget);
    await t.dragFrom(
      t.getTopLeft(find.byKey(const ValueKey("resource-header"))) +
          const Offset(160, 12),
      const Offset(0, 250),
    );
    await t.pumpAndSettle();
    expect(find.byType(ResourceCharts), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the same header follows the finger, snaps and handles back', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppStatsFooter(
            TrafficHistory(),
            resources: history,
          ),
        ),
      ),
    );
    final header = find.byKey(const ValueKey('resource-header'));
    void checkHandleSpacing() {
      final handle = t.getRect(find.byKey(const ValueKey('resource-handle')));
      final divider = t.getRect(
        find.descendant(of: header, matching: find.byType(VerticalDivider)),
      );
      expect(handle.top - t.getTopLeft(header).dy, 7);
      expect(divider.top - handle.bottom, 7);
    }

    double opacity() => t
        .widget<Opacity>(find.byKey(const ValueKey('resource-readings')))
        .opacity;

    checkHandleSpacing();
    expect(opacity(), 1);
    final original = t.element(header);
    final center = t.getCenter(header);
    final finger = await t.startGesture(center);
    await finger.moveBy(const Offset(0, -100));
    await t.pump();
    expect(t.getCenter(header).dy, closeTo(center.dy - 100, 1));
    expect(opacity(), closeTo(1 - 100 / 255, .001));
    expect(find.byType(BottomSheet), findsNothing);
    await finger.moveBy(const Offset(0, 30));
    await t.pump();
    expect(t.getCenter(header).dy, closeTo(center.dy - 70, 1));
    expect(opacity(), closeTo(1 - 70 / 255, .001));
    await finger.up();
    await t.pumpAndSettle();
    expect(t.element(header), same(original));
    expect(t.getTopLeft(header).dy, 541);
    checkHandleSpacing();
    expect(opacity(), 0);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.getCenter(header), center);
    expect(opacity(), 1);
    expect(find.byType(ResourceCharts), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('overlay keeps page geometry and consumes outside taps', (
    t,
  ) async {
    var taps = 0;
    const page = ValueKey('page');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GestureDetector(
            key: page,
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand(),
          ),
          bottomNavigationBar: AppStatsFooter(null, resources: history),
        ),
      ),
    );
    final bounds = t.getRect(find.byKey(page));
    final target = bounds.topLeft + const Offset(50, 40);
    await t.tap(find.byKey(const ValueKey('resource-header')));
    await t.pumpAndSettle();
    expect(t.getRect(find.byKey(page)), bounds);
    expect(find.byKey(const ValueKey('resource-backdrop')), findsOneWidget);
    await t.tapAt(target);
    await t.pumpAndSettle();
    expect(find.byType(ResourceCharts), findsNothing);
    expect(taps, 0);
    await t.tapAt(target);
    await t.pumpAndSettle();
    expect(taps, 1);
    await t.pumpWidget(const SizedBox.shrink());
  });

  for (final connected in [false, true]) {
    testWidgets(
      'both footer labels open one compact overlay, connected=$connected',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var calls = 0;
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => [++calls * 1000000000, calls * 100000, 5242880],
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final active = connected
            ? (TrafficHistory()
                ..cpuPercent = 10
                ..memoryBytes = 5242880)
            : null;
        if (connected) history.record(10, 5242880);
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              bottomNavigationBar: AppStatsFooter(active, resources: history),
            ),
          ),
        );
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        await t.pump();
        expect(history.snapshot().points.single.cpu, 10);
        for (final label in ['CPU  10.0%', 'Memory  5.0 MiB']) {
          await t.tap(find.text(label));
          await t.pumpAndSettle();
          expect(find.byType(ResourceCharts), findsOneWidget);
          expect(t.getSize(find.byType(ResourceCharts)).height, 255);
          for (final metric in ['CPU', 'Memory']) {
            expect(
              t.getSize(find.byKey(ValueKey('resource-plot-$metric'))).height,
              59.5,
            );
          }
          expect(find.text('Peak  10.0%'), findsOneWidget);
          expect(find.text('Peak  5.0 MiB'), findsOneWidget);
          now = now.add(const Duration(minutes: 1));
          history.record(8, 4194304);
          await t.pump();
          expect(find.text('CPU  8.0%'), findsOneWidget);
          expect(find.text('Memory  4.0 MiB'), findsOneWidget);
          await t.tap(find.byKey(const ValueKey('resource-header')));
          await t.pumpAndSettle();
          expect(find.byType(ResourceCharts), findsNothing);
        }
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
