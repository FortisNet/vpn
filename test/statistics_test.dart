import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fortis_vpn/account.dart';

import 'account_devices_test.dart' show DeviceApi;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/client_history.dart';
import 'package:fortis_vpn/Service/resource_history.dart';
import 'package:fortis_vpn/resource_sheet.dart';
import 'package:fortis_vpn/Service/network_statistics.dart';
import 'package:fortis_vpn/statistics_panel.dart';
import 'package:fortis_vpn/palette.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'section_tabs_checks.dart';

String report({int checks = 2, String period = '1d'}) => jsonEncode({
  'version': 2,
  'period': period,
  'sampledAt': 1800000000,
  'start': 1799999100,
  'width': 900,
  'groups': {
    for (final code in ['world', 'GB', 'PL'])
      code: {
        'attempts': 3,
        'checks': checks,
        'availability': 50,
        'nodes': 1,
        'cpu': code == 'GB' ? 30 : 20,
        'points': [
          [1, 50, 20, null],
        ],
      },
  },
});

String breakdownFixture({int sampled = 1800000000}) => jsonEncode({
  'version': 3,
  'period': '1d',
  'start': 1799999100,
  'sampledAt': sampled,
  'latest': 1800000000,
  'width': 900,
  'series': [
    for (final id in ['lon-a', 'lon-b', 'waw'])
      {
        'id': id,
        'location': id == 'waw' ? 'Warsaw, PL' : 'London, UK',
        'region': id == 'waw' ? null : 'England',
        'points': [
          if (id == 'lon-a')
            [1, 30, 60, 80, 1, null, 0, 1, 3]
          else
            [1, 120, 120, 40, 3, 45, 3, 1, 27],
        ],
        'hostPoints': [
          [1, 60, 1, null, 0],
        ],
      },
  ],
});

class MultipleDevices extends DeviceApi {
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final result = await super.request(path, body);
    if (path == 'vpn') {
      result['devices'] = [
        {'digest': 'b' * 64, 'label': 'Other device', 'thisDevice': false},
        ...result['devices'] as List,
      ];
    }
    return result;
  }
}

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

  test('breakdowns match snapshots and weight samples within a country', () {
    final chart = NetworkStatistics.parse(report());
    NetworkBreakdown parse(String text) => NetworkBreakdown.parse(text, chart);
    expect(
      () => parse(breakdownFixture(sampled: 1800000001)),
      throwsFormatException,
    );
    expect(
      () => parse(breakdownFixture().replaceFirst('1,3]', '4,3]')),
      throwsFormatException,
    );
    final data = parse(breakdownFixture());
    expect(data.areas(0, 'world'), isEmpty);
    expect(data.areas(1, 'world').length, 2);
    final nodes = data.areas(1, 'GB').values.single;
    expect(nodes.first.values.latency.mean, isNull);
    expect(nodes.first.values.memory.mean, 60);
    final total = nodes.first.values + nodes.last.values;
    expect(total.cpu.mean, 30);
    expect(total.loss.percent, closeTo(6.6667, .001));
    expect(total.ready.percent, closeTo(83.3333, .001));
  });

  testWidgets(
    'column details load on demand, retry and reuse the same report',
    (t) async {
      var calls = 0;
      final chart = NetworkStatistics.parse(report());
      chart.groups['world']!.points[0] = [100, 42, null];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatisticsPanel(
              history: store,
              globe: const Text('Map'),
              fetch: (_) async => chart,
              breakdown: (chart) async {
                calls++;
                if (calls == 1) throw const FormatException();
                return NetworkBreakdown.parse(breakdownFixture(), chart);
              },
            ),
          ),
        ),
      );
      await t.tap(find.text('The network'));
      await t.pumpAndSettle();

      expect(calls, 0);
      final measured = find.byKey(const ValueKey('network-column-1'));
      await t.tap(measured);
      await t.pumpAndSettle();
      expect(find.text('CPU  20.0%'), findsOneWidget);
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(find.textContaining('England'), findsOneWidget);
      expect(find.text('lon-a'), findsOneWidget);
      expect(find.text('lon-b'), findsOneWidget);
      await t.tap(find.byTooltip('Previous interval'));
      await t.pumpAndSettle();
      expect(find.text('CPU  42.0%'), findsOneWidget);
      expect(find.text('lon-b'), findsNothing);
      await t.tap(find.byTooltip('Next interval'));
      await t.pumpAndSettle();
      expect(find.text('lon-a'), findsOneWidget);
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      await t.tap(measured);
      await t.pumpAndSettle();
      expect(calls, 2);
      expect(find.text('lon-a'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    },
  );

  testWidgets(
    'transfer preview tracks two hours, clearing and disabled history',
    (t) async {
      var taps = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClientTransferPreview(history: store, onTap: () => taps++),
          ),
        ),
      );
      expect(find.textContaining('No samples yet'), findsOneWidget);
      store.record(down: 1024, up: 512, elapsedMs: 1000);
      now = now.add(const Duration(minutes: 119));
      store.record(down: 1024, up: 512, elapsedMs: 1000);
      await t.pump();
      expect(find.textContaining('2.0 KiB'), findsOneWidget);
      expect(find.textContaining('1.0 KiB'), findsOneWidget);
      await t.tap(find.byType(ClientTransferPreview));
      expect(taps, 1);
      now = now.add(const Duration(minutes: 1));
      store.record(down: 2048, up: 512, elapsedMs: 1000);
      await t.pump();
      expect(find.textContaining('3.0 KiB'), findsOneWidget);
      await t.runAsync(() => store.setEnabled(false));
      await t.pump();
      expect(find.textContaining('3.0 KiB'), findsNothing);
      expect(find.textContaining('History is off'), findsOneWidget);
      await t.tap(find.byType(ClientTransferPreview));
      expect(taps, 2);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('all footer charts scrub the same minute and expire while idle', (
    t,
  ) async {
    final resources = ResourceHistory(clock: () => now);
    addTearDown(resources.dispose);
    // Keep the store's file flush and retention timers on its real clock.
    await t.runAsync(() async {
      resources.record(23, 1048576);
      store.record(down: 1024, up: 512, elapsedMs: 1000);
      store.record(down: 1024, up: 512, elapsedMs: 1000);
      now = now.add(const Duration(minutes: 119));
      resources.record(7, 3145728);
      store.record(down: 4096, up: 1024, elapsedMs: 1000);
    });
    var taps = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResourceCharts(
            resources,
            transfer: (minute, selected) => ClientTransferPreview(
              history: store,
              minute: minute,
              selected: selected,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('6.0 KiB'), findsOneWidget);
    final chart = find.byType(ClientTransferPreview);
    final finger = await t.startGesture(t.getCenter(chart));
    await finger.moveBy(const Offset(-40, 0));
    await finger.moveTo(t.getTopLeft(chart) + const Offset(0, 24));
    await t.pump();
    expect(find.text('CPU  23.0%'), findsOneWidget);
    expect(find.text('Memory  1.0 MiB'), findsOneWidget);
    expect(find.textContaining('2.0 KiB'), findsOneWidget);
    await finger.up();
    await t.pump();
    expect(taps, 0);
    expect(find.textContaining('6.0 KiB'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await t.pump(const Duration(minutes: 1));
    expect(find.textContaining('4.0 KiB'), findsOneWidget);
    expect(store.entries.fold<int>(0, (sum, b) => sum + b.down), 6144);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'statistics tabs share size and center at normal and large text',
    (t) async {
      for (final width in [320.0, 390.0, 750.0]) {
        for (final scale in [1.0, 2.0]) {
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SizedBox(
                    width: width,
                    child: StatisticsPanel(
                      history: store,
                      globe: const SizedBox(),
                    ),
                  ),
                ),
              ),
            ),
          );
          expectSectionTabs(t, count: 3, selected: 0, width: width);
        }
      }
    },
  );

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

  test('sleep and process recreation recover byte totals once without inventing samples', () async {
    var chart = TrafficHistory(recorder: store);
    const session = '63fdf35a-d70a-44a1-b54f-1dfd899d34a0';
    void sample(int t, int bytes, {String id = session}) => chart.update(
      ['${t * 1000000000}', '$bytes', '$bytes', '${t * 100000}', '300'],
      session: id,
      singleProcess: true,
    );
    final start = now.millisecondsSinceEpoch;
    sample(1, 10);
    sample(2, 110);
    expect(chart.chartSampleCount, 1);
    store.didChangeAppLifecycleState(AppLifecycleState.paused);
    await store.flush();
    expect((await file.readAsString()).contains(session), isFalse);
    now = now.add(const Duration(minutes: 3));
    // Apple uptime can pause during deep sleep.
    sample(3, 910);
    expect(chart.samples, isEmpty);
    expect(chart.chartSampleCount, 1);
    expect(chart.cpuPercent, isNull);
    expect(store.entries.single.milliseconds, 1000);
    expect(store.recoveredSince(start), (down: 800, up: 800));
    sample(4, 920);
    await store.flush();
    store.dispose();
    now = now.add(const Duration(minutes: 1));
    store = open();
    await store.start();
    chart = TrafficHistory(recorder: store);
    sample(64, 1020);
    sample(64, 1020);
    sample(63, 990);
    expect(chart.downloaded, 1020);
    expect(store.recoveredSince(start), (down: 900, up: 900));
    expect(store.recoveredSince(now.millisecondsSinceEpoch), (down: 0, up: 0));
    final bars = store.transferWindow(now.millisecondsSinceEpoch ~/ 60000);
    expect(bars.whereType<MinuteTransfer>().map((p) => p.down), [100, 10]);
    expect(bars.last, isNull);
    sample(65, 1030);
    expect(store.entries.single.down, 120);
    expect(store.entries.single.milliseconds, 3000);
    sample(66, 2);
    sample(100, 5000, id: 'new tunnel');
    expect(store.recoveredSince(start).down, 900);
    await store.setEnabled(false);
    expect(await file.exists(), isFalse);
    await store.setEnabled(true);
    sample(160, 7000, id: 'new tunnel');
    expect(store.entries, isEmpty);
    expect(store.recoveredSince(start).down, 0);
  });

  test(
    'a saved transfer minute expires on restart while the quarter hour remains',
    () async {
      store.record(down: 42, up: 0, elapsedMs: 1000);
      await store.flush();
      store.dispose();
      now = now.add(const Duration(hours: 2));
      store = open();
      await store.start();
      expect(
        store
            .transferWindow(now.millisecondsSinceEpoch ~/ 60000)
            .whereType<MinuteTransfer>(),
        isEmpty,
      );
      expect(store.entries.single.down, 42);
      expect(jsonDecode(await file.readAsString())['minutes'], isEmpty);
    },
  );

  test('damaged cache is discarded and cannot break startup', () async {
    store.dispose();
    await file.writeAsString('[[0, -1]]');
    store = open();
    await store.start();
    expect(store.entries, isEmpty);
    expect(store.warning, isNotNull);
    expect(await file.exists(), isFalse);
  });

  test(
    'delayed 12h public report has at most 24 bins and no first timestamp',
    () {
      final data = jsonDecode(report(period: '12h'));
      data['width'] = 1800;
      data['start'] = data['sampledAt'] - 44145;
      final world = data['groups']['world'];
      world['points'] = [
        [23, 100, 10, null],
      ];
      final result = NetworkStatistics.parse(jsonEncode(data)).groups['world']!;
      expect(result.first, isNull);
      expect(result.points.length, 24);
      expect(result.points.last, [100, 10, null]);
      world['points'][0][0] = 24;
      expect(
        () => NetworkStatistics.parse(jsonEncode(data)),
        throwsFormatException,
      );
    },
  );

  test('new region without measurements does not invalidate the report', () {
    final data = jsonDecode(report());
    data['groups']['GB'] = {
      'nodes': 1,
      'attempts': 0,
      'checks': 0,
      'points': [],
    };
    final region = NetworkStatistics.parse(jsonEncode(data)).groups['GB']!;
    expect(region.points.every((p) => p == null), isTrue);
    expect(region.means, [null, null, null]);
    data['groups']['world']['first'] = -1;
    expect(
      () => NetworkStatistics.parse(jsonEncode(data)),
      throwsFormatException,
    );
  });

  test('inconsistent aggregates are rejected', () {
    expect(
      () => NetworkStatistics.parse(report(checks: 4)),
      throwsFormatException,
    );
  });

  testWidgets(
    'My Client follows the current account binding and drops it on revocation',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'vpnonly',
      });
      final api = MultipleDevices();
      await t.pumpWidget(
        AccountGate(
          client: api,
          child: StatisticsPanel(history: store, globe: const Text('Map')),
        ),
      );
      await t.pumpAndSettle();
      final reads = api.reads;
      await t.tap(find.text('My Client'));
      await t.pumpAndSettle();
      expect(find.text('aaaaaaaa…aaaaaaaa'), findsOneWidget);
      expect(find.text('bbbbbbbb…bbbbbbbb'), findsNothing);
      expect(api.reads, reads);
      api.revoked = true;
      await t.pump(const Duration(minutes: 2));
      await t.pumpAndSettle();
      expect(api.reads, greaterThan(reads));
      expect(find.text('aaaaaaaa…aaaaaaaa'), findsNothing);
      expect(find.text('bbbbbbbb…bbbbbbbb'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final scenario in ['match', 'different', 'unavailable', 'invalid']) {
    testWidgets('My Client identity $scenario, independent of usage history', (
      t,
    ) async {
      await t.runAsync(() => store.setEnabled(false));
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      final bytes = [
        ...base64Decode('MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE'),
        ...List.filled(64, 1),
      ];
      final publicKey = base64Encode(bytes);
      final fingerprint = sha256.convert(bytes).toString();
      final registered = scenario == 'different' ? 'a' * 64 : fingerprint;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (scenario) {
          'unavailable' => null,
          'invalid' => 'unexpected-secret',
          _ => publicKey,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') copied = c.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(316, 740);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClientProfile(
              details: (
                deviceId: registered,
                label: 'My phone',
                guest: true,
                registered: DateTime.utc(2026),
                accessEnd: null,
                leaseEnd: null,
                credentialEnd: null,
                stale: false,
                revision: 0,
              ),
              child: StatisticsPanel(
                history: store,
                globe: const Text('Map'),
                gateway: '192.0.2.42',
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('My Client'));
      await t.pumpAndSettle();
      expect(find.textContaining('History is off'), findsOneWidget);
      expect(find.text('192.0.2.42'), findsOneWidget);
      expect(find.text(registered), findsNothing);
      expect(calls, isEmpty);
      await t.tap(find.bySemanticsLabel('Copy device ID'));
      await t.pumpAndSettle();
      expect(copied, registered);
      await t.tap(find.text('Identity and public key'));
      await t.pumpAndSettle();
      expect(calls, ['devicePublicKey']);
      expect(find.text(registered), findsOneWidget);
      expect(find.text('unexpected-secret'), findsNothing);
      if (scenario == 'match' || scenario == 'different') {
        expect(find.text(publicKey), findsOneWidget);
        expect(
          find.textContaining(
            scenario == 'match' ? 'Public key matches' : 'local key differs',
          ),
          findsOneWidget,
        );
        final copy = find.bySemanticsLabel(
          'Copy P-256 public key · Base64 SPKI',
        );
        await Scrollable.ensureVisible(t.element(copy), alignment: .5);
        await t.pumpAndSettle();
        await t.tap(copy);
        await t.pumpAndSettle();
        expect(copied, publicKey);
      } else {
        expect(find.textContaining('Public key unavailable'), findsOneWidget);
      }
      await t.tap(find.text('The Globe'));
      await t.pumpAndSettle();
      expect(find.text(publicKey), findsNothing);
      expect(store.entries, isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  final picker = find.byKey(const ValueKey('statistics-period'));

  testWidgets('My Client uses only the four device history ranges', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsPanel(history: store, globe: const Text('Map')),
        ),
      ),
    );
    await t.tap(find.text('My Client'));
    await t.pumpAndSettle();
    await t.ensureVisible(picker);
    expect(t.widget<DropdownButton<String>>(picker).value, '7d');
    expect(find.text('12 hours'), findsNothing);
    await t.tap(picker);
    await t.pumpAndSettle();
    expect(find.text('1 hour'), findsOneWidget);
    expect(find.text('1 day'), findsOneWidget);
    expect(find.text('30 days'), findsNothing);
    await t.tap(find.text('12 hours'));
    await t.pumpAndSettle();
    expect(t.widget<DropdownButton<String>>(picker).value, '12h');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('network filter and card gaps follow the same theme margin', (
    t,
  ) async {
    for (final theme in [
      AppTheme.cards,
      const CardThemeData(margin: EdgeInsets.only(top: 20)),
    ]) {
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(cardTheme: theme),
          home: Scaffold(
            body: StatisticsPanel(
              history: store,
              globe: const Text('Map'),
              fetch: (_) async => NetworkStatistics.parse(report()),
            ),
          ),
        ),
      );
      await t.tap(find.text('The network'));
      await t.pumpAndSettle();
      final filters = t.getRect(find.byKey(const ValueKey('network-filters')));
      final chart = t.getRect(find.byKey(const ValueKey('network-chart')));
      final summary = t.getRect(find.byKey(const ValueKey('network-summary')));
      final top = t.getTopLeft(find.byType(ListView)).dy;
      expect(filters.top - top, theme.margin!.vertical);
      expect(chart.top - filters.bottom, theme.margin!.vertical);
      expect(summary.top - chart.bottom, theme.margin!.vertical);
      await t.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('My Client uses one theme gap above and between cards', (
    t,
  ) async {
    for (final theme in [
      AppTheme.cards,
      const CardThemeData(margin: EdgeInsets.only(top: 20)),
    ]) {
      for (final showStatus in [true, false]) {
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(cardTheme: theme),
            home: Scaffold(
              body: StatisticsPanel(
                history: store,
                globe: const Text('Map'),
                startOnClient: true,
                protection: showStatus ? const Text('VPN disconnected') : null,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final top = t.getTopLeft(find.byType(ListView)).dy;
        final identity = t.getRect(
          find.byKey(const ValueKey('client-identity')),
        );
        if (showStatus) {
          final status = t.getRect(
            find.byKey(const ValueKey('client-protection')),
          );
          expect(status.top - top, theme.margin!.vertical);
          expect(identity.top - status.bottom, theme.margin!.vertical);
        } else {
          expect(identity.top - top, theme.margin!.vertical);
        }
        await t.pumpWidget(const SizedBox.shrink());
      }
    }
  });

  testWidgets('network filters stay side by side on a narrow phone', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    final initial = Completer<NetworkStatistics>();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsPanel(
            history: store,
            globe: const Text('Map'),
            fetch: (_) => initial.future,
          ),
        ),
      ),
    );
    await t.tap(find.text('The network'));
    await t.pump();
    final country = find.byKey(const ValueKey('statistics-country'));
    final before = t.getRect(country);
    expect(before.right, lessThan(t.getRect(picker).left));
    expect(before.center.dy, t.getCenter(picker).dy);
    expect(find.text('Network overview'), findsNothing);
    expect(find.byTooltip('Refresh statistics'), findsNothing);
    expect(find.byIcon(Icons.refresh), findsNothing);
    initial.complete(NetworkStatistics.parse(report()));
    await t.pumpAndSettle();
    expect(t.getRect(country), before);
    await t.tap(country);
    await t.pumpAndSettle();
    await t.tap(find.textContaining('United Kingdom').last);
    await t.pumpAndSettle();
    expect(t.getRect(country), before);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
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
    await t.tap(find.text('The network'));
    await t.pump();
    expect(t.widget<DropdownButton<String>>(picker).value, '1d');
    await t.tap(picker);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('1 hour').last);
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
    await t.tap(find.text('The network'));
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
    await t.tap(picker);
    await t.pumpAndSettle();
    await t.tap(find.text('All time').last);
    await t.pumpAndSettle();
    expect(find.text('All time'), findsNWidgets(2));
    await t.pump(const Duration(minutes: 15));
    await t.pumpAndSettle();
    expect(calls, 3);
    await t.tap(find.text('My Client'));
    await t.pumpAndSettle();
    expect(find.textContaining('No samples yet'), findsOneWidget);
    await t.pump(const Duration(minutes: 16));
    expect(calls, 3);
    await t.tap(find.text('The Globe'));
    await t.pumpAndSettle();
    expect(find.text('Map'), findsOneWidget);
  });
}
