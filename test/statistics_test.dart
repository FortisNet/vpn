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
          final panel = t.getRect(find.byType(StatisticsPanel));
          final tabs = find.descendant(
            of: find.byType(StatisticsPanel),
            matching: find.byType(InkWell),
          );
          expect(tabs, findsNWidgets(3));
          final first = t.getSize(tabs.first);
          expect(first.height, greaterThanOrEqualTo(48));
          for (var i = 0; i < 3; i++) {
            final tab = t.getRect(tabs.at(i));
            expect(tab.width, closeTo(first.width, .01));
            expect(tab.height, first.height);
            expect(
              tab.center.dx,
              closeTo(panel.left + width * (i + .5) / 3, .01),
            );
            final label = find.descendant(
              of: tabs.at(i),
              matching: find.byType(Text),
            );
            expect(t.getCenter(label).dx, closeTo(tab.center.dx, .01));
            expect(t.getCenter(label).dy, closeTo(tab.center.dy, .01));
          }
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
    await t.tap(find.text('All time'));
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
