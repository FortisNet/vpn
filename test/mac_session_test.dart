import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/palette.dart';
import 'package:fortis_vpn/desktop_tray.dart';
import 'package:fortis_vpn/country_header.dart';
import 'package:fortis_vpn/city_card.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:fortis_vpn/connection_progress.dart';

import 'dart:async';
import 'dart:io' show Platform, SocketException;
import 'dart:ui' show PointerDeviceKind;

import 'package:fortis_vpn/Service/mac_tunnel.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/mac_session.dart';
import 'package:fortis_vpn/Service/node_load.dart';
import 'package:fortis_vpn/discovery_dashboard.dart';
import 'package:material_ui/material_ui.dart';

import 'direct_product.dart';

class RecordingTray implements DesktopTray {
  late TraySnapshot snapshot;
  @override
  Future<void> start(TrayConnectionAction action) async {}
  @override
  Future<void> update(TraySnapshot value) async {
    snapshot = value;
  }

  @override
  void dispose() {}
}

class FakeWorker extends MacTunnel {
  int starts = 0;
  String? peer;
  String reply = "unconfigured";
  String start = "connecting";
  bool stopped = false;
  final switched = Completer<String>();
  final targets = <String>[];
  @override
  Future<String> call(String method, [String? gateway]) async {
    if (method == "status") return reply;
    if (method == "switch") {
      targets.add(gateway!);
      final answer = await switched.future;
      if (answer == 'switched' && !stopped) reply = 'connected $gateway';
      return answer;
    }
    if (method == "connect") {
      starts++;
      peer = gateway;
      if (start == "connecting") reply = "connecting $gateway";
      return start;
    }
    if (method != "disconnect") throw StateError(method);
    stopped = true;
    reply = "disconnected";
    return "disconnecting";
  }
}

class ProfilePlan extends AccountClient {
  bool expired = false;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    expect(path, 'vpn');
    return {
      'account': 'profile-test',
      'deviceActions': true,
      'devices': [],
      'expires': expired ? null : '2030-01-01T20:00:00Z',
      'commerce': {'subscriptions': true, 'vouchers': true},
      'webCheckout': true,
      'access': {
        'version': 1,
        'serverTime': '2030-01-01T02:00:00Z',
        'canSubscribe': true,
        'exclusiveCoverage': false,
        if (expired)
          'lastPeriod': {'kind': 'subscription', 'end': '2029-12-31T20:00:00Z'},
      },
    };
  }
}

void main() {
  for (final sales in [true, false]) {
    testWidgets(
      'missing profile keeps device access separate from renewal, sales=$sales',
      (t) async {
        FlutterSecureStorage.setMockInitialValues({
          'fortis.vpn.session.v1': 'profile',
        });
        final api = ProfilePlan(), worker = FakeWorker();
        final blocked = const DirectorySnapshot('192.0.2.100', [
          RegisteredNode('lon', 'London', '198.51.100.2', 1, true),
        ]).forBrowsing({});
        await t.pumpWidget(
          AccountGate(
            client: api,
            enablePurchases: sales,
            directDistribution: true,
            child: MaterialApp(
              home: DiscoveryDashboard(
                tunnel: worker,
                fetch: () async => blocked,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Activate this device'), findsNothing);
        expect(find.text('Quick Connect'), findsOneWidget);
        expect(find.textContaining('Subscription expired'), findsNothing);
        expect(
          find.textContaining('View plans'),
          sales ? findsOneWidget : findsNothing,
        );
        if (sales) {
          await t.tap(find.textContaining('View plans'));
          await t.pumpAndSettle();
          expect(find.text('View plans on FortisNet'), findsOneWidget);
          expect(find.text('Use voucher'), findsOneWidget);
          await t.tap(find.text('Not now'));
          await t.pumpAndSettle();
        }
        api.expired = true;
        await t.tap(find.text('Quick Connect'));
        await t.pumpAndSettle();
        expect(find.text('Activate this device'), findsNothing);
        expect(find.textContaining('Subscription expired'), findsWidgets);
        expect(worker.peer, isNull);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'profile failure appears only on connect and preserves public CPU',
    (tester) async {
      const node = RegisteredNode(
        'london',
        'London, UK',
        '138.68.172.190',
        1,
        true,
        false,
        12,
        false,
        28,
      );
      final data = DirectorySnapshot('192.0.2.100', [node]).forBrowsing({});
      await tester.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: FakeWorker(),
            fetch: () async => data,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('device profile'), findsNothing);
      expect(find.text(node.ip), findsNothing);
      await tester.tap(find.byTooltip('Expand United Kingdom'));
      await tester.pumpAndSettle();
      expect(find.text('CPU 12%'), findsOneWidget);
      expect(find.textContaining('device profile'), findsNothing);
      await tester.tap(find.text('Quick Connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('device profile'), findsOneWidget);
      expect(find.text(node.ip), findsOneWidget);
      expect(data.nodes.single.vpnReady, isFalse);
    },
  );

  testWidgets('refresh CPU only while a country is open', (t) async {
    var reads = 0;
    await t.pumpWidget(
      MaterialApp(
        home: DiscoveryDashboard(
          tunnel: FakeWorker(),
          fetch: () async => DirectorySnapshot('192.0.2.1', [
            RegisteredNode(
              'lon',
              'London, UK',
              '192.0.2.2',
              1,
              true,
              false,
              ++reads,
              false,
              28,
            ),
          ]),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 22));
    expect(reads, 1);
    expect(find.text('192.0.2.2'), findsNothing);
    await t.tap(find.byTooltip('Expand United Kingdom'));
    await t.pumpAndSettle();
    expect(find.text('CPU 2%'), findsOneWidget);
    await t.pump(const Duration(seconds: 16));
    await t.pumpAndSettle();
    expect(find.text('CPU 3%'), findsOneWidget);
    await t.tap(find.byTooltip('Collapse United Kingdom'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 30));
    expect(reads, 3);
    await t.pumpWidget(const SizedBox.shrink());
  });

  const one = RegisteredNode('one', 'London', '198.51.100.1', 1, true);
  const two = RegisteredNode('two', 'Paris', '198.51.100.2', 3, true);
  testWidgets('country tap during refresh connects once and highlights only a verified exit', (t) async {
    final worker = FakeWorker();
    final refresh = Completer<DirectorySnapshot>();
    const data = DirectorySnapshot('192.0.2.4', [one, two]);
    var reads = 0;
    await t.pumpWidget(MaterialApp(home: DiscoveryDashboard(
      tunnel: worker, fetch: () async => ++reads == 2 ? await refresh.future :
          worker.reply.startsWith('connected ') ? DirectorySnapshot(one.ip, [one, two]) : data,
    )));
    await t.pumpAndSettle();
    await t.tap(find.text('Refresh'));
    await t.pump();
    await t.tap(find.text('United Kingdom'));
    await t.pump();
    expect(worker.starts, 0);
    refresh.complete(data);
    await t.pumpAndSettle();
    expect(worker.starts, 1);
    expect(worker.peer, one.ip);
    Color? background(String name) => (t.widget<DecoratedBox>(
      find.byKey(ValueKey('country-group-$name'))).decoration as BoxDecoration).color;
    expect(background('United Kingdom'), Colors.transparent);
    worker.reply = 'connected ${one.ip}';
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(background('United Kingdom'), isNot(Colors.transparent));
    expect(background(two.country), Colors.transparent);
    worker.reply = 'disconnected';
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(background('United Kingdom'), Colors.transparent);
    expect(find.text('Quick Connect'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'compact header keeps IP without selecting a browsed globe marker',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(408, 610);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final worker = FakeWorker();
      await t.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: worker,
            fetch: () async =>
                const DirectorySnapshot('198.51.100.50', [one, two]),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(NetworkGlobe), findsNothing);
      expect(
        t.getTopLeft(find.text('198.51.100.50')).dy,
        lessThan(t.getTopLeft(find.text('Quick Connect')).dy),
      );
      await t.tap(find.byTooltip('Show globe'));
      t.view.physicalSize = const Size(906, 610);
      await t.pumpAndSettle();
      expect(t.getSize(find.byType(NetworkGlobe)).width, lessThanOrEqualTo(498));
      expect(find.textContaining('Connect routes Mac internet'), findsNothing);
      for (final label in [
        'The Globe',
        'The network',
        'My Client',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byTooltip('Open blockchain.fortisnet.io'), findsNothing);
      await t.tap(find.byKey(const ValueKey('globe-node-one')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('statistics-grip')), findsOneWidget);
      await t.tap(find.text('Show in servers'));
      await t.pumpAndSettle();
      // Drag both ways without touching the arrow, including partial reveals.
      for (final w in [409, 450, 560, 670, 719, 720, 900, 600, 408, 390, 408]) {
        t.view.physicalSize = Size(w.toDouble(), 610);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(
          find.byType(NetworkGlobe),
          w > 408 ? findsOneWidget : findsNothing,
        );
        expect(
          find.byTooltip(w > 408 ? 'Hide globe' : 'Show globe'),
          findsOneWidget,
        );
        expect(find.text('Selected · London'), findsNothing);
        expect(find.text('Quick Connect'), findsOneWidget);
      }
      await t.tap(find.byTooltip('Show globe'));
      t.view.physicalSize = const Size(900, 610);
      await t.pumpAndSettle();
      expect(find.byType(NetworkGlobe), findsOneWidget);
      expect(
        t.getTopLeft(find.text('198.51.100.50')).dx,
        lessThan(t.getTopLeft(find.byType(NetworkGlobe)).dx),
      );
      await t.tap(find.byTooltip('Hide globe'));
      await t.pumpAndSettle();
      expect(find.byType(NetworkGlobe), findsNothing);
      expect(find.text('Selected · London'), findsNothing);
      expect(find.text('Quick Connect'), findsOneWidget);
      expect(worker.peer, isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('only full refresh shows progress and the list stays fixed', (
    t,
  ) async {
    final reply = Completer<DirectorySnapshot>();
    final lookup = Completer<DirectorySnapshot>();
    const data = DirectorySnapshot('198.51.100.50', [one, two]);
    var reads = 0;
    await t.pumpWidget(
      MaterialApp(
        home: DiscoveryDashboard(
          tunnel: FakeWorker(),
          fetch: () async => switch (++reads) {
            1 => data,
            2 => await reply.future,
            _ => await lookup.future,
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    final country = find.text('United Kingdom');
    final origin = t.getTopLeft(country);
    await t.tap(find.text('Refresh'));
    await t.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(t.getTopLeft(country), origin);
    reply.complete(data);
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(t.getTopLeft(country), origin);
    final toggle = find.byKey(const ValueKey('expand-United Kingdom'));
    expect(find.text(one.ip), findsNothing);
    await t.tap(toggle);
    await t.pump();
    expect(reads, 3);
    expect(find.text(one.ip), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(t.getTopLeft(country), origin);
    lookup.complete(data);
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('expanded country background continues through the final node', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: DiscoveryDashboard(
          tunnel: FakeWorker(),
          fetch: () async => const DirectorySnapshot('198.51.100.50', [
            one,
            RegisteredNode('lon2', 'London, UK', '198.51.100.3', 1, true),
          ]),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Expand United Kingdom'));
    await t.pumpAndSettle();
    final header = find.byKey(const ValueKey('country-group-United Kingdom'));
    Color? fill() =>
        (t.widget<DecoratedBox>(header).decoration as BoxDecoration).color;
    expect(fill(), isNot(Colors.transparent));
    final rows = find.byType(CountryNodeRow);
    expect(rows, findsNWidgets(2));
    expect(t.getBottomLeft(header), t.getTopLeft(rows.first));
    expect(t.getBottomLeft(rows.first), t.getTopLeft(rows.last));
    expect(t.widget<CountryNodeRow>(rows.first).last, isFalse);
    expect(t.widget<CountryNodeRow>(rows.last).last, isTrue);
    await t.tap(find.byKey(const ValueKey('expand-United Kingdom')));
    await t.pumpAndSettle();
    expect(rows, findsNothing);
    expect(fill(), Colors.transparent);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'full-width city hover connects the exact node without ranking its neighbours',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.reset);
      final worker = FakeWorker();
      const other = RegisteredNode(
        'other',
        'London, UK',
        '198.51.100.3',
        1,
        true,
        false,
        3,
      );
      await t.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: worker,
            fetch: () async =>
                const DirectorySnapshot('198.51.100.50', [one, other]),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Expand United Kingdom'));
      await t.pumpAndSettle();
      final action = find.byKey(const ValueKey('connect-node-one'));
      final label = find.descendant(of: action, matching: find.text('Connect'));
      final icon = find.descendant(
        of: action,
        matching: find.byIcon(Icons.swap_horiz),
      );
      expect(icon, findsOneWidget);
      final row = find.byKey(const ValueKey('one'));
      expect(t.getSize(row).width, t.getSize(find.byType(CountryHeader)).width);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(t.getCenter(find.text(one.ip)));
      await t.pumpAndSettle();
      expect(label, findsOneWidget);
      expect(icon, findsNothing);
      expect(worker.peer, isNull);
      await mouse.moveTo(Offset.zero);
      await t.pumpAndSettle();
      expect(icon, findsOneWidget);
      await mouse.moveTo(t.getCenter(action));
      await t.pumpAndSettle();
      await t.tap(label);
      await t.pumpAndSettle();
      expect(worker.peer, one.ip);
      await mouse.removePointer();
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'one London marker reveals both IPs in a distant sorted country list',
    (t) async {
      final worker = FakeWorker();
      final nodes = [
        const RegisteredNode('man', 'Manchester, UK', '198.51.100.4', 1, true),
        for (var i = 0; i < 24; i++)
          RegisteredNode('abc$i', 'ABC $i, UK', '192.0.2.${i + 1}', 1, true),
        one,
        const RegisteredNode('lon2', 'London, UK', '198.51.100.3', 1, true),
        two,
      ];
      await t.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: worker,
            fetch: () async => DirectorySnapshot('198.51.100.50', nodes),
          ),
        ),
      );
      await t.pumpAndSettle();
      final cluster = find.byKey(const ValueKey('globe-node-one'));
      expect(cluster, findsOneWidget);
      expect(
        find.descendant(of: cluster, matching: find.text('2')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('globe-node-lon2')), findsNothing);
      await t.enterText(find.byType(TextField), 'Paris');
      await t.pumpAndSettle();
      await t.tap(cluster);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('statistics-grip')), findsOneWidget);
      await t.tap(find.text('Show in servers'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.text('London').hitTestable(), findsNWidgets(2));
      expect(
        t.getTopLeft(find.text(one.ip)).dy,
        lessThan(t.getTopLeft(find.text('Manchester')).dy),
      );
      expect(worker.peer, isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Quick Connect refreshes and ranks across eligible countries', (
    t,
  ) async {
    final worker = FakeWorker();
    var reads = 0;
    await t.pumpWidget(
      MaterialApp(
        home: DiscoveryDashboard(
          tunnel: worker,
          fetch: () async => DirectorySnapshot('198.51.100.50', [
            RegisteredNode(
              'lon',
              'London, UK',
              one.ip,
              1,
              true,
              false,
              ++reads == 1 ? 5 : 90,
            ),
            const RegisteredNode(
              'par',
              'Paris, FR',
              '198.51.100.2',
              1,
              true,
              false,
              15,
            ),
            const RegisteredNode(
              'off',
              'Tokyo, Japan',
              '198.51.100.3',
              1,
              false,
              false,
              1,
            ),
          ]),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Quick Connect'));
    await t.pumpAndSettle();
    expect(worker.peer, two.ip);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'directory refresh lives in the cog and clears a directory failure',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 640);
      addTearDown(t.view.reset);
      FlutterSecureStorage.setMockInitialValues({});
      var reads = 0;
      await t.pumpWidget(
        AccountGate(
          child: MaterialApp(
            home: DiscoveryDashboard(
              tunnel: FakeWorker(),
              fetch: () async {
                if (++reads == 1) throw DirectoryRestricted();
                return const DirectorySnapshot('198.51.100.50', [one]);
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Servers'), findsNothing);
      expect(find.text('Refresh'), findsNothing);
      final warning = find.textContaining('Directory access restricted');
      expect(
        t.getTopLeft(warning).dy,
        greaterThan(t.getBottomLeft(find.byType(TextField)).dy),
      );
      expect(t.widget<Text>(warning).style?.fontSize, 12);
      await t.tap(find.byTooltip('Settings'));
      await t.pumpAndSettle();
      await t.tap(find.text('Refresh'));
      await t.pumpAndSettle();
      expect(reads, 2);
      expect(warning, findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'public browsing and Settings work before login, connect cannot start a tunnel',
    (t) async {
      FlutterSecureStorage.setMockInitialValues(savedBinding('pub'));
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        // Signing in may use the device key. Nothing may start a tunnel.
        expect(call.method, 'accountProof');
        return {'device': 'pub', 'proof': 'signature'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final worker = FakeWorker();
      await t.pumpWidget(
        AccountGate(
          client: ProfilePlan(),
          child: MaterialApp(
            home: DiscoveryDashboard(
              tunnel: worker,
              fetch: () async =>
                  const DirectorySnapshot('198.51.100.50', [one]),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('FortisNet VPN'), findsNothing);
      expect(find.text('You are not protected'), findsNothing);
      expect(t.widget<Text>(find.text('VPN disconnected')).style?.color,
          const Color(0xffff627c));
      expect(t.getCenter(find.text('198.51.100.50')).dy,
          closeTo(t.getCenter(find.byTooltip('Hide globe')).dy, 1));
      expect(find.text('VPN disconnected'), findsOneWidget);
      expect(find.byIcon(Icons.gpp_bad_outlined), findsOneWidget);
      expect(find.text(one.ip), findsNothing);
      await t.tap(find.byTooltip('Expand United Kingdom'));
      await t.pumpAndSettle();

      expect(find.text(one.ip), findsOneWidget);
      await t.tap(find.byTooltip('My Account'));
      await t.pumpAndSettle();
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Continue and sign in'), findsOneWidget);
      await t.pumpAndSettle();
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Settings'));
      await t.pumpAndSettle();
      await t.tap(find.text('Settings'));
      await t.pumpAndSettle();
      await t.tap(find.text('Hide public IP'));
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('198.51.100.50'), findsNothing);
      await t.tap(find.text('Quick Connect'));
      await t.pumpAndSettle();
      expect(find.text('Sign in to connect'), findsOneWidget);
      expect(worker.peer, isNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.text(one.ip), findsOneWidget);
      await t.tap(find.text('Quick Connect'));
      await t.pumpAndSettle();
      await t.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Sign in'),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Continue and sign in'), findsOneWidget);
      expect(worker.peer, isNull);
    },
  );
  test('public list retains ineligible nodes without allowing connections', () {
    const full = RegisteredNode(
      'full',
      'Berlin',
      '198.51.100.3',
      1,
      true,
      false,
      31,
      false,
      0,
    );
    const all = DirectorySnapshot('198.51.100.50', [one, two, full]);
    expect(all.forBrowsing({one.ip}).nodes.map((n) => n.vpnReady), [
      true,
      false,
      false,
    ]);
    expect(all.forBrowsing(null).nodes.map((n) => n.vpnReady), [
      true,
      true,
      false,
    ]);
    expect(all.forBrowsing({}).nodes.where((n) => n.vpnReady), isEmpty);
  });
  for (final outcome in ['recovered', 'offline', 'restricted']) {
    testWidgets('disconnect waits for normal routing: $outcome', (t) async {
      final worker = FakeWorker()..reply = 'connected ${one.ip}';
      var reads = 0;
      await t.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: worker,
            fetch: () async {
              if (!worker.stopped) return DirectorySnapshot(one.ip, [one]);
              reads++;
              if (outcome == 'restricted') throw DirectoryRestricted();
              if (reads == 1 || outcome == 'offline') {
                throw const SocketException('DNS unavailable');
              }
              return const DirectorySnapshot('198.51.100.42', [one]);
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Disconnect'));
      await t.pump();
      expect(reads, 0);
      expect(find.textContaining('Verified exit'), findsNothing);
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(reads, 1);
      expect(find.textContaining('Could not reach'), findsNothing);
      expect(
        find.textContaining('restricted'),
        outcome == 'restricted' ? findsOneWidget : findsNothing,
      );
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(reads, outcome == 'restricted' ? 1 : 2);
      expect(
        find.textContaining('Could not reach'),
        outcome == 'offline' ? findsOneWidget : findsNothing,
      );
      if (outcome == 'recovered') {
        expect(find.text('198.51.100.42'), findsOneWidget);
      }
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'live globe and active gateway metrics reset on switch and disconnect',
    (t) async {
      const london = RegisteredNode(
        'lon',
        'London, UK',
        '198.51.100.1',
        3,
        true,
        false,
        27,
      );
      final tray = RecordingTray();
      var exit = london.ip;
      final fake = FakeWorker()
        ..reply = 'connected ${london.ip} 0 0 0 0 1048576 0 2097152';
      await t.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: fake,
            tray: tray,
            fetch: () async => DirectorySnapshot(exit, [london, two]),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byTooltip('Hide globe'), findsOneWidget);
      expect(
        t.widget<NetworkGlobe>(find.byType(NetworkGlobe)).selected?.id,
        'lon',
      );
      expect(find.text('27%'), findsOneWidget);
      expect(find.text('IP · ${london.ip}'), findsOneWidget);
      expect(find.textContaining('London, United Kingdom'), findsOneWidget);
      expect(find.byType(TrafficChart), findsOneWidget);
      expect(
        t.getBottomLeft(find.byType(TrafficChart)).dy,
        lessThan(t.getTopLeft(find.text('Memory  3.0 MiB')).dy),
      );
      fake.reply =
          'connected ${london.ip} 5000000000 5000000 2500000 100000 1048576 200000 2097152 q:31:12';
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('8.00 Mbps'), findsNWidgets(2));
      expect(find.text('4.00 Mbps'), findsNWidgets(2));
      expect(find.text('CPU  6.0%'), findsOneWidget);
      expect(find.text('Memory  3.0 MiB'), findsOneWidget);
      expect(find.text('3.1%'), findsOneWidget);
      expect(find.text('12 ms'), findsOneWidget);
      expect(tray.snapshot.nodeLocation, london.location);
      expect(tray.snapshot.nodeIp, london.ip);
      expect(tray.snapshot.chartPayload, {
        'download': '8.00 Mbps',
        'upload': '4.00 Mbps',
        'cpu': '27%',
        'appCpu': '6.0%',
        'appMemory': '3.0 MiB',
        'packetLoss': '3.1%',
        'jitter': '12 ms',
        'points': [
          [1.0, 1.0, 0.5],
        ],
      });
      exit = two.ip;
      fake.reply = 'connected ${two.ip} 10000000000 6000000 3500000';
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('27%'), findsNothing);
      expect(find.text('IP · ${london.ip}'), findsNothing);
      expect(find.text('IP · ${two.ip}'), findsOneWidget);
      expect(find.textContaining('London, United Kingdom'), findsNothing);
      expect(tray.snapshot.nodeIp, two.ip);
      expect(tray.snapshot.chartPayload?['points'], isEmpty);
      expect(tray.snapshot.chartPayload?['cpu'], '—');
      expect(tray.snapshot.chartPayload?['jitter'], '—');
      expect(tray.snapshot.chartPayload?['packetLoss'], '—');
      expect(
        t.widget<TrafficChart>(find.byType(TrafficChart)).samples,
        isEmpty,
      );
      fake.reply = 'disconnected';
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.byType(TrafficChart), findsNothing);
      expect(tray.snapshot.chartPayload, isNull);
      expect(find.byType(NetworkGlobe), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final outcome in ['switched', 'switchFailed', 'cancel']) {
    testWidgets('manual switch keeps Disconnect usable: $outcome', (t) async {
      const b = RegisteredNode('b', 'London', '198.51.100.3', 1, true);
      final fake = FakeWorker()..reply = 'connected ${one.ip}';
      await t.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: fake,
            fetch: () async =>
                DirectorySnapshot(fake.reply.split(' ').last, [one, b, two]),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Expand United Kingdom'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Switch'),
        60,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.pumpAndSettle();
      expect(find.text('Switch'), findsOneWidget);
      await t.ensureVisible(find.text('Switch'));
      await t.tap(
        outcome == 'switched' ? find.text(b.ip) : find.text('Switch'),
      );
      await t.pumpAndSettle();
      expect(fake.targets, [b.ip]);
      expect(find.text('Switching gateways'), findsOneWidget);
      expect(find.text('IP · ${b.ip}'), findsOneWidget);
      expect(find.text('IP · ${one.ip}'), findsOneWidget);
      expect(
        t.getBottomLeft(find.byType(ConnectionProgress)).dy,
        lessThanOrEqualTo(t.getTopLeft(find.byType(TrafficChart)).dy),
      );
      expect(fake.stopped, isFalse);
      expect(fake.peer, isNull);
      if (outcome == 'cancel') {
        await t.ensureVisible(find.text('Disconnect'));
        await t.tap(find.text('Disconnect'));
        await t.pumpAndSettle();
      }
      fake.switched.complete(outcome == 'cancel' ? 'switched' : outcome);
      await t.pumpAndSettle();
      expect(find.byType(ConnectionProgress), findsNothing);
      expect(find.text('IP · ${b.ip}'), outcome == 'switched' ? findsOneWidget : findsNothing);
      expect(find.text('IP · ${one.ip}'), outcome == 'switchFailed' ? findsOneWidget : findsNothing);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      if (outcome == 'cancel') {
        expect(
          find.text('VPN disconnected', skipOffstage: false),
          findsOneWidget,
        );
      } else {
        expect(fake.stopped, isFalse);
        expect(
          fake.reply,
          'connected ${outcome == 'switched' ? b.ip : one.ip}',
        );
        expect(find.text('VPN connected', skipOffstage: false), findsOneWidget);
      }
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  test('requires authentication and exact exit match on every association', () {
    final state = ProbeStatus(one.ip);
    expect(() => state.receive('VERIFIED ${one.ip}'), throwsFormatException);
    state.receive('AUTH AES-128-GCM');
    expect(state.verified, isFalse);
    expect(() => state.receive('VERIFIED ${two.ip}'), throwsFormatException);
    state.receive('VERIFIED ${one.ip}');
    expect(state.verified, isTrue);
    state.receive('RENEW');
    expect(state.verified, isFalse);
    expect(() => state.receive('VERIFIED ${one.ip}'), throwsFormatException);
  });
  testWidgets(
    'failover requires a new verified exit and never triggers another Connect',
    (tester) async {
      const backup = RegisteredNode(
        'backup',
        'London',
        '198.51.100.3',
        0,
        true,
      );
      final fake = FakeWorker()..reply = 'connected ${one.ip}';
      var exit = one.ip;
      var reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: fake,
            verify: (ip) async =>
                ip == exit ? ExitEvidence.matched : ExitEvidence.mismatch,
            fetch: () async {
              reads++;
              return DirectorySnapshot(exit, [one, backup]);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('VPN connected', skipOffstage: false), findsOneWidget);
      fake.reply = 'recovering ${one.ip}';
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Reconnecting…', skipOffstage: false), findsOneWidget);
      fake.reply = 'connected ${backup.ip}';
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(
        find.text('Exit IP unverified', skipOffstage: false),
        findsOneWidget,
      );
      exit = backup.ip;
      final before = reads;
      await tester.pump(const Duration(minutes: 2));
      expect(reads, before);
      await tester.pumpAndSettle();
      expect(find.text('VPN connected', skipOffstage: false), findsOneWidget);
      expect(fake.peer, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final multiple in [false, true]) {
    testWidgets('tap city, verify and disconnect multiple=$multiple', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(850, 585);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fake = FakeWorker();
      final proof = Completer<DirectorySnapshot>();
      await tester.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: fake,
            fetch: () async {
              if (fake.reply.startsWith('connected ')) return proof.future;
              return DirectorySnapshot('198.51.100.9', [one, if (multiple) two]);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final node = multiple ? two : one;
      await tester.tap(find.byTooltip('Expand ${node.country}'));
      await tester.pumpAndSettle();
      expect(find.text('Quick Connect'), findsOneWidget);
      expect(find.text('VPN disconnected'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(node.location),
        65,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      bool highlighted() => tester.widget<CityCard>(find.byKey(ValueKey(node.id))).selected;
      expect(highlighted(), isFalse);
      await tester.tap(find.text(node.location));
      await tester.pumpAndSettle();
      expect(fake.peer, node.ip);
      expect(highlighted(), isFalse);
      expect(find.text('FortisWire handshake'), findsOneWidget);
      expect(find.text('IP · ${node.ip}'), findsOneWidget);
      expect(find.byType(TrafficChart), findsNothing);
      fake.reply = 'connected ${node.ip}';
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('Checking the exit'), findsOneWidget);
      expect(find.byType(TrafficChart), findsNothing);
      expect(highlighted(), isFalse);
      proof.complete(DirectorySnapshot(node.ip, [one, if (multiple) two]));
      await tester.pumpAndSettle();
      expect(find.text('VPN connected', skipOffstage: false), findsOneWidget);
      expect(highlighted(), isTrue);
      expect(find.byType(ConnectionProgress), findsNothing);
      expect(find.byType(TrafficChart), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(fake.stopped, isTrue);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(highlighted(), isFalse);
      expect(find.text('Quick Connect'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'account bar only shows the VPN shield for a verified exit',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      final fake = FakeWorker()..reply = 'connected ${one.ip}';
      var ip = two.ip;
      Color? barColor() => t.widget<Material>(
        find.byKey(const ValueKey('dashboard-navigation-bar')),
      ).color;
      await t.pumpWidget(
        AccountGate(
          child: MaterialApp(
            home: DiscoveryDashboard(
              tunnel: fake,
              fetch: () async => DirectorySnapshot(ip, [one]),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('VPN disconnected'), findsNothing);
      expect(find.byIcon(Icons.gpp_bad_outlined), findsOneWidget);
      expect(barColor(), Palette.sidebar);
      fake.reply = 'recovering ${one.ip}';
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      ip = one.ip;
      fake.reply = 'connected ${one.ip}';
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('You are protected'), findsOneWidget);
      expect(barColor(), Palette.protectedBar);
      expect(find.byIcon(Icons.gpp_bad_outlined), findsNothing);
      expect(find.image(const AssetImage('assets/fortis_mark.png')), findsOneWidget);
      fake.reply = 'disconnected';
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('VPN disconnected'), findsOneWidget);
      expect(find.text('You are protected'), findsNothing);
      expect(barColor(), Palette.sidebar);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'restore, mismatch, recovery and verification need no fresh start',
    (t) async {
      final fake = FakeWorker()..reply = 'connected ${one.ip}';
      var ip = two.ip;
      await t.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            tunnel: fake,
            fetch: () async => DirectorySnapshot(ip, [one]),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Exit IP unverified'), findsOneWidget);
      expect(find.byType(TrafficChart), findsNothing);
      fake.reply = 'recovering ${one.ip}';
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('Reconnecting…'), findsOneWidget);
      ip = one.ip;
      fake.reply = 'connected ${one.ip}';
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('VPN connected', skipOffstage: false), findsOneWidget);
      expect(fake.peer, isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('denied configuration never reports connected', (t) async {
    final fake = FakeWorker()..start = 'denied';
    await t.pumpWidget(
      MaterialApp(
        home: DiscoveryDashboard(
          tunnel: fake,
          fetch: () async => const DirectorySnapshot('198.51.100.9', [one]),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Quick Connect'));
    await t.tap(find.text('Quick Connect'));
    await t.pumpAndSettle();
    expect(find.textContaining('did not allow'), findsOneWidget);
    expect(
      find.text('VPN disconnected', skipOffstage: false),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'unavailable country still shows hover feedback without enabling a connection',
    (t) async {
      await t.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CountryHeader(
              name: 'United Kingdom',
              nodes: [],
              onConnect: null,
            ),
          ),
        ),
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      expect(find.byIcon(Icons.swap_horiz), findsOneWidget);
      await mouse.moveTo(t.getCenter(find.text('United Kingdom')));
      await t.pumpAndSettle();
      expect(find.text('Connect'), findsOneWidget);
      expect(
        t
            .widget<InkWell>(
              find.byKey(const ValueKey('country-United Kingdom')),
            )
            .onTap,
        isNull,
      );
      await mouse.removePointer();
    },
  );
  testWidgets('desktop hover connects with refreshed country load', (t) async {
    var reads = 0;
    final fake = FakeWorker();
    await t.pumpWidget(
      MaterialApp(
        home: DiscoveryDashboard(
          tunnel: fake,
          fetch: () async {
            reads++;
            return DirectorySnapshot('198.51.100.9', [
              RegisteredNode(
                'a',
                'London, UK',
                one.ip,
                2,
                true,
                false,
                reads == 1 ? 5 : 75,
              ),
              RegisteredNode('b', 'Manchester, UK', two.ip, 1, true, false, 25),
            ]);
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    final button = find.byKey(const ValueKey('country-United Kingdom'));
    final background = find.byKey(
      const ValueKey('country-background-United Kingdom'),
    );
    Color? fill() =>
        (t.widget<AnimatedContainer>(background).decoration as BoxDecoration)
            .color;
    expect(fill(), Colors.transparent);
    expect(find.text('London'), findsNothing);
    expect(find.text('London, UK'), findsNothing);
    final arrows = find.descendant(
      of: button,
      matching: find.byIcon(Icons.swap_horiz),
    );
    final label = find.descendant(of: button, matching: find.text('Connect'));
    expect(arrows, findsOneWidget);
    expect(find.text('🇬🇧'), findsWidgets);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text('United Kingdom')));
    await t.pumpAndSettle();
    expect(find.text('Avg CPU 15%'), findsNothing);
    expect(fill(), isNot(Colors.transparent));
    expect(arrows, findsNothing);
    expect(label, findsOneWidget);
    await mouse.moveTo(
      t.getCenter(find.byKey(const ValueKey('expand-United Kingdom'))),
    );
    await t.pumpAndSettle();
    expect(label, findsNothing);
    expect(fill(), Colors.transparent);
    expect(arrows, findsOneWidget);
    await t.tap(find.text('United Kingdom'));
    await t.pumpAndSettle();
    expect(fake.peer, two.ip);
    await mouse.removePointer();
    await t.pumpWidget(const SizedBox.shrink());
  });
}
