import 'dart:io';
import 'dart:convert';

import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/node_load.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Fail before sending. Any unexpected global fallback appears in the log.
class ProbeClient implements HttpClient {
  ProbeClient(this.paths);
  final List<Uri> paths;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    paths.add(url);
    throw const FormatException('offline');
  }

  @override
  void close({bool force = false}) {}
  @override
  set connectionTimeout(Duration? timeout) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const uk = RegisteredNode(
    'uk1',
    'London, UK',
    '192.0.2.1',
    3,
    true,
    false,
    41,
    false,
    2,
    514,
  );
  const pl = RegisteredNode(
    'pl1',
    'Warsaw, PL',
    '192.0.2.2',
    0,
    true,
    false,
    70,
    false,
    3,
    450,
  );
  const de = RegisteredNode(
    'de1',
    'Berlin, DE',
    '192.0.2.3',
    1,
    true,
    false,
    5,
    false,
    4,
    120,
  );
  test(
    'partial startup keeps only pending hints and never stale authority',
    () async {
      final empty = DirectorySnapshot.parse(
        jsonEncode({
          'version': 1,
          'clientIp': '192.0.2.10',
          'nodes': [],
          'serverTime': 1000,
          'pending': ['uk1'],
        }),
      ).forBrowsing({'192.0.2.1'});
      final view = await directoryView(() async => empty, [uk, pl]);
      final hint = view.nodes.single;
      expect(hint.id, uk.id);
      expect(hint.saved, isTrue);
      expect(hint.vpnReady, isFalse);
      expect(hint.availableSlots, isNull);
      expect(hint.cpuPercent, isNull);
      expect(hint.gatewayCost, isNull);
      expect(leastBusy(view.nodes, uk.country), isNull);
      final fresh = await directoryView(
        () async => DirectorySnapshot('', [uk]),
        view.nodes,
      );
      expect(fresh.nodes.single.vpnReady, isTrue);
      final cleared = await directoryView(
        () async => const DirectorySnapshot('', []),
        view.nodes,
      );
      expect(cleared.nodes, isEmpty);
    },
  );

  test('warm scope preserves other countries and prefers fresh IP owners', () {
    final warm = DirectorySnapshot('', [pl], pending: {'uk1'});
    final view = mergeScope([uk, de], warm, country: uk.country);
    expect(view.nodes.where((n) => n.saved).length, 2);
    expect(view.nodes.where((n) => n.vpnReady).single.id, pl.id);
    final changed = RegisteredNode('new', uk.location, uk.ip, 0, true, false);
    final replaced = mergeScope([
      uk,
    ], DirectorySnapshot('', [changed], pending: {'uk1'}));
    expect(replaced.nodes.single.id, 'new');
  });

  testWidgets('warm-up retries stop on completion and have a ceiling', (
    tester,
  ) async {
    final retry = DirectoryWarmup();
    var calls = 0;
    void poll() {
      calls++;
      retry.observe(const DirectorySnapshot('', [], pending: {'uk1'}), poll);
    }

    poll();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    expect(calls, 7);
    retry.observe(const DirectorySnapshot('', []), poll);
    poll();
    retry.observe(const DirectorySnapshot('', []), poll);
    await tester.pump(const Duration(seconds: 5));
    expect(calls, 8);
  });

  test(
    'connected discovery never falls back to a global fetch on error',
    () async {
      final requests = <Uri>[];
      await HttpOverrides.runZoned(() async {
        for (final request in [
          () => directoryView(fetchDirectory, [pl, de], gateway: pl.ip),
          () => directoryView(fetchDirectory, [pl, de], country: pl.country),
          () => directoryView(fetchDirectory, [pl, uk], country: uk.country),
        ]) {
          await expectLater(request(), throwsFormatException);
        }
        expect(await verifyExit(pl.ip), ExitEvidence.unavailable);
      }, createHttpClient: (_) => ProbeClient(requests));
      expect(requests.map((r) => r.path), [
        '/api/nodes/near/192.0.2.2',
        '/api/nodes/PL',
        '/api/nodes/GB',
        '/api/ip',
      ]);
      expect(
        requests.every(
          (r) => r.host == 'vpn.fortisnet.io' && r.scheme == 'https',
        ),
        isTrue,
      );
    },
  );

  test('degraded edge uses permille loss and milliseconds and rate limits oscillation', () {
    final history = TrafficHistory();
    final gate = DirectoryRefreshGate();
    var time = 0;
    bool signal(String quality) {
      time += 1000000000;
      history.update(['$time', '1', '1', quality]);
      return history.degraded;
    }

    expect(signal('q:49:79'), isFalse);
    expect(gate.update(signal('q:50:1')), isTrue);
    expect(gate.update(signal('q:0:80')), isFalse);
    expect(gate.update(signal('q:0:0')), isFalse);
    expect(signal('q:0:80'), isTrue);
    expect(gate.update(history.degraded), isFalse);
    expect(signal('q:-1:-1'), isFalse);
  });
  test('restart retains only public hints for less than one day', () async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/listing');
    final cache = DirectoryCache(file);
    await cache.write([uk], 1000);
    final data = jsonDecode(await file.readAsString());
    expect(
      data['nodes'].single.keys,
      unorderedEquals(['id', 'location', 'ipv4']),
    );
    expect(data.containsKey('clientIp'), isFalse);
    data['nodes'][0]['vpnReady'] = true;
    await file.writeAsString(jsonEncode(data));
    final item = (await cache.read(1001)).single;
    expect(item.saved, isTrue);
    expect(item.vpnReady, isFalse);
    expect(item.cpuPercent, isNull);
    expect(leastBusy([item], uk.country), isNull);
    expect(await cache.read(87400), isEmpty);
    expect(await cache.read(999), isEmpty);
  });
  test('scoped refresh only promotes verified candidates within its group', () {
    final snapshot = mergeScope(
      [pl, uk, de],
      const DirectorySnapshot('192.0.2.4', [pl]),
      country: pl.country,
    );
    expect(snapshot.nodes.length, 3);
    expect(leastBusy(snapshot.nodes, pl.country), pl);
    expect(leastBusy(snapshot.nodes, de.country), isNull);
    expect(snapshot.nodes.where((n) => n.saved).length, 2);
    final empty = mergeScope(
      snapshot.nodes,
      const DirectorySnapshot('192.0.2.4', []),
      location: pl.location,
    );
    expect(empty.nodes.map((n) => n.id), unorderedEquals(['uk1', 'de1']));
  });
  test('ETag validation cannot revive health or a previous public IP', () {
    final v = DirectoryValidators();
    v.remember(
      '/api/nodes/GB',
      'tag',
      jsonEncode({
        'nodes': [
          {
            'id': 'uk1',
            'location': uk.location,
            'ipv4': uk.ip,
            'lastSeen': 100,
            'availableSlots': 3,
            'vpnReady': true,
          },
        ],
      }),
    );
    final response = v.revalidate('/api/nodes/GB', 'tag', '120', de.ip, 120);
    expect(response.clientIp, de.ip);
    expect(response.nodes.single.vpnReady, isFalse);
    expect(
      () => v.revalidate('/api/nodes/PL', 'tag', '120', de.ip, 120),
      throwsFormatException,
    );
    expect(
      () => v.revalidate('/api/nodes/GB', 'other', '120', de.ip, 120),
      throwsFormatException,
    );
    expect(
      () => v.revalidate('/api/nodes/GB', 'tag', '120', de.ip, 151),
      throwsFormatException,
    );
  });
  test('deadlines are not shared across servers', () {
    final nodes = [uk, pl];
    expect(nextDirectoryExpiry(nodes, 0), 17);
    final expired = expireDirectory(nodes, 17);
    expect(expired.first.saved, isTrue);
    expect(expired.last.vpnReady, isTrue);
    expect(nextDirectoryExpiry(expired, 17), 20);
  });
  testWidgets(
    'healthy owner skips polling, degradation refreshes once, disconnect refreshes once',
    (t) async {
      var calls = 0;
      Future<DirectorySnapshot> read() async {
        calls++;
        return const DirectorySnapshot('192.0.2.5', [uk, pl, de]);
      }

      Future<void> mount(bool active, bool poor) async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ServerAtlas(
                  fetch: read,
                  phone: TabletVpn(
                    active: active,
                    degraded: poor,
                    busy: false,
                    gateway: active ? uk.ip : null,
                    connect: (_) {},
                    disconnect: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await mount(true, false);
      await t.pump(const Duration(minutes: 10));
      expect(calls, 1);
      await mount(true, true);
      await mount(true, true);
      expect(calls, 2);
      await mount(false, false);
      expect(calls, 3);
      await t.pump(directoryRefreshInterval);
      expect(calls, 4);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
