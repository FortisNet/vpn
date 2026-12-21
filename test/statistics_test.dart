import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/client_history.dart';
import 'package:fortis_vpn/Service/network_statistics.dart';
import 'package:fortis_vpn/statistics_panel.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:material_ui/material_ui.dart';

String report({int checks = 2, String period = '1d'}) => jsonEncode({
  'version': 2,
  'period': period,
  'sampledAt': 1800000000,
  'start': 1799999100,
  'width': 900,
  'groups': {
    for (final code in ['world', 'GB', 'PL'])
      code: {
        'first': 1799999100,
        'attempts': 3,
        'checks': checks,
        'availability': 50,
        'nodes': 1,
        'cpu': code == 'GB' ? 30 : 20,
        'points': [
          [1, 50, 20, 25],
        ],
      },
  },
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File file;
  late bool enabled;
  late DateTime now;
  late ClientHistory store;
  ClientHistory open() => ClientHistory(
    file: () async => file,
    clock: () => now,
    readEnabled: () async => enabled,
    writeEnabled: (v) async {
      enabled = v;
    },
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vpn-usage-');
    file = File('${dir.path}/cache');
    now = DateTime.utc(2026, 12, 20);
    enabled = true;
    store = open();
    await store.start();
  });
  tearDown(() async {
    store.dispose();
    await dir.delete(recursive: true);
  });

  test('672 slots, restart, expiry and opt-out during a write', () async {
    for (var i = 0; i < 673; i++) {
      now = now.add(const Duration(minutes: 15));
      store.record(down: i, up: 2, elapsedMs: 1000);
    }
    expect(store.entries.length, 672);
    expect(store.entries.first.down, 1);
    await store.flush();
    store.dispose();
    now = now.add(const Duration(minutes: 15));
    store = open();
    await store.start();
    expect(store.entries.first.down, 2);
    expect(store.entries.last.down, 672);
    store.record(down: 4, up: 5, elapsedMs: 1000);
    await Future.wait([store.flush(), store.setEnabled(false)]);
    expect(enabled, isFalse);
    expect(store.entries, isEmpty);
    expect(await file.exists(), isFalse);
    expect(await File('${file.path}.tmp').exists(), isFalse);
    store.dispose();
    store = open();
    await store.start();
    expect(store.enabled, isFalse);
  });

  test('do not count duplicates, resets, gaps or disabled intervals', () async {
    final h = TrafficHistory(recorder: store);
    void update(int t, int bytes) => h.update([
      '${t * 1000000000}',
      bytes.toString(),
      '5',
      '${t * 100000}',
      '300',
      'q:15:12',
    ], singleProcess: true);
    update(1, 10);
    update(2, 110);
    update(2, 110);
    update(3, 0);
    update(30, 500);
    final b = store.entries.single;
    expect(b.down, 100);
    expect(b.milliseconds, 1000);
    expect(b.cpu, 10);
    expect(b.loss, 1.5);
    expect(b.jitter, 12);
    expect(b.peakMemory, 300);
    await store.setEnabled(false);
    update(31, 600);
    await store.setEnabled(true);
    update(32, 700);
    expect(store.entries, isEmpty);
    update(33, 705);
    expect(store.entries.single.down, 5);
  });

  test('damaged cache is discarded and cannot break startup', () async {
    store.dispose();
    await file.writeAsString('[[0, -1]]');
    store = open();
    await store.start();
    expect(store.entries, isEmpty);
    expect(store.warning, isNotNull);
    expect(await file.exists(), isFalse);
  });

  test('inconsistent aggregates are rejected', () {
    expect(
      () => NetworkStatistics.parse(report(checks: 4)),
      throwsFormatException,
    );
  });

  testWidgets('slow earlier request cannot replace a newer time range', (
    t,
  ) async {
    final initial = Completer<NetworkStatistics>();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsPanel(
            history: store,
            globe: const Text('Map'),
            fetch: (key) => key == '1d'
                ? initial.future
                : Future.value(NetworkStatistics.parse(report(period: key))),
          ),
        ),
      ),
    );
    await t.tap(find.text('The network statistics'));
    await t.pump();
    await t.tap(find.text('1 hour'));
    await t.pumpAndSettle();
    expect(find.text('1 hour'), findsNWidgets(2));
    initial.completeError(const FormatException());
    await t.pumpAndSettle();
    expect(find.textContaining('Could not refresh'), findsNothing);
    expect(find.text('1 hour'), findsNWidgets(2));
    await t.pumpWidget(const SizedBox());
  });

  test('empty columns are gaps and duplicate indices are rejected', () {
    final data = NetworkStatistics.parse(report());
    expect(data.groups['GB']!.points.first, isNull);
    final json = jsonDecode(report());
    final values = json['groups']['GB']['points'] as List;
    values.add(values.first);
    expect(
      () => NetworkStatistics.parse(jsonEncode(json)),
      throwsFormatException,
    );
  });

  testWidgets('network loads on demand and stops refreshing off-tab', (
    t,
  ) async {
    var calls = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsPanel(
            history: store,
            globe: const Text('Map'),
            fetch: (period) async {
              calls++;
              return NetworkStatistics.parse(report(period: period));
            },
          ),
        ),
      ),
    );
    expect(calls, 0);
    await t.tap(find.text('The network statistics'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('50.0%'), findsOneWidget);
    await t.tap(find.text('All countries'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('United Kingdom').last);
    await t.pumpAndSettle();
    expect(find.text('CPU · 30.0%'), findsOneWidget);
    await t.tap(find.text('Availability').first);
    await t.pumpAndSettle();
    expect(find.text('Availability · 50.0%'), findsOneWidget);
    expect(calls, 1);
    await t.tap(find.text('All time'));
    await t.pumpAndSettle();
    expect(find.text('All time'), findsNWidgets(2));
    await t.pump(const Duration(minutes: 15));
    await t.pumpAndSettle();
    expect(calls, 3);
    await t.tap(find.text('My Client Statistics'));
    await t.pumpAndSettle();
    expect(find.textContaining('No samples yet'), findsOneWidget);
    await t.pump(const Duration(minutes: 16));
    expect(calls, 3);
    await t.tap(find.text('The Globe'));
    await t.pumpAndSettle();
    expect(find.text('Map'), findsOneWidget);
  });
}
