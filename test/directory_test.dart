import 'dart:convert';

import 'package:fortis_vpn/Service/mac_tunnel.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/discovery_dashboard.dart';
import 'package:material_ui/material_ui.dart';

class DisconnectedTunnel extends MacTunnel {
  @override
  Future<String> call(String method, [String? gateway]) async => 'disconnected';
}

void main() {
  const node = {
    'id': 'lon-test-01',
    'location': 'London, UK',
    'ipv4': '138.68.172.190',
    'lastSeen': 100,
    'vpnReady': false,
  };
  DirectorySnapshot read(List<Object> nodes, {int now = 105}) =>
      DirectorySnapshot.parse(
        jsonEncode({
          'version': 1,
          'clientIp': '198.51.100.9',
          'serverTime': now,
          'nodes': nodes,
        }),
      );

  test('paired capacity supersedes generic slots without blocking an existing peer', () {
    final entry = {
      ...node,
      'vpnReady': true,
      'availableSlots': 28,
      'appCapacity': {'fresh': true, 'paid': 2, 'free': 0},
    };
    expect(read([entry]).nodes.single.availableSlots, 2);
    final snapshot = read([entry]);
    final free = snapshot.forAccess(free: true, reconnect: false).nodes.single;
    expect(free.availableSlots, 0);
    expect(free.vpnReady, isFalse);
    expect(
      snapshot.forAccess(free: true, reconnect: true).nodes.single.vpnReady,
      isTrue,
    );
    expect(
      snapshot
          .forBrowsing({})
          .forAccess(free: true, reconnect: true)
          .nodes
          .single
          .vpnReady,
      isFalse,
    );
    expect(
      snapshot
          .forAccess(free: false, reconnect: false)
          .nodes
          .single
          .availableSlots,
      2,
    );
    final stale = read([
      {
        ...entry,
        'appCapacity': {'fresh': false, 'paid': 2, 'free': 0},
      },
    ]);
    expect(stale.authorized(null).nodes, isEmpty);
    expect(stale.authorized({'138.68.172.190'}).nodes, hasLength(1));
    expect(
      () => read([
        {
          ...entry,
          'appCapacity': {'fresh': true, 'paid': 2, 'free': 3},
        },
      ]),
      throwsFormatException,
    );
  });

  test('expanded app counts are separate from public listener counts', () {
    final entry = {
      ...node,
      'vpnReady': true,
      'availableSlots': 5,
      'appCapacity': {'fresh': true, 'paid': 252, 'free': 201},
      'connectedClients': 255,
    };
    final expanded = read([entry]);
    expect(expanded.nodes.single.availableSlots, 252);
    expect(expanded.nodes.single.connectedClients, 255);
    expect(
      expanded
          .forAccess(free: true, reconnect: false)
          .nodes
          .single
          .availableSlots,
      201,
    );
    expect(expanded.nodes.single.selectionCost, greaterThanOrEqualTo(0));
    expect(
      () => read([
        {...entry, 'connectedClients': 256},
      ]),
      throwsFormatException,
    );
    expect(
      () => read([
        {
          ...entry,
          'appCapacity': {'fresh': true, 'paid': 253, 'free': 0},
        },
      ]),
      throwsFormatException,
    );
  });

  test('client counts expire, are never cached and differ from free slots', () {
    final entry = {
      ...node,
      'vpnReady': true,
      'availableSlots': 2,
      'connectedClients': 0,
    };
    final live = read([entry]).nodes.single;
    expect(live.connectedClients, 0);
    expect(live.savedCopy.connectedClients, isNull);
    expect(read([entry], now: 120).nodes.single.connectedClients, isNull);
    expect(read([node]).nodes.single.connectedClients, isNull);
    for (final invalid in [-1, 33, '3']) {
      expect(
        () => read([
          {...entry, 'connectedClients': invalid},
        ]),
        throwsFormatException,
      );
    }
  });

  test('only fresh bounded CPU samples can reach selection', () {
    expect(
      read([
        {...node, 'cpuPercent': 0},
      ]).nodes.single.cpuPercent,
      0,
    );
    expect(
      read([
        {...node, 'cpuPercent': 50},
      ], now: 130).nodes.single.cpuPercent,
      isNull,
    );
    for (final bad in [-1, 101, 4.5, '0']) {
      expect(
        () => read([
          {...node, 'cpuPercent': bad},
        ]),
        throwsFormatException,
      );
    }
  });
  test('client and server addresses stay separate and stale nodes expire', () {
    final data = read([node]);
    expect(data.clientIp, '198.51.100.9');
    expect(data.nodes.single.ip, '138.68.172.190');
    expect(data.nodes.single.vpnReady, isFalse);
    expect(read([node], now: 190).nodes, isEmpty);
    expect(() => read([node, node]), throwsFormatException);
    expect(
      () => read([
        {...node, 'ipv4': 'node.example'},
      ]),
      throwsFormatException,
    );
    expect(() => read([node], now: 89), throwsFormatException);
  });

  testWidgets('refresh removes old addresses on denial or failure', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(850, 585);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoveryDashboard(
          tunnel: DisconnectedTunnel(),
          fetch: () async {
            if (++calls <= 2) return read([node]);
            if (calls == 3) throw DirectoryRestricted();
            throw const FormatException();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('138.68.172.190'), findsNothing);
    await tester.tap(find.byTooltip('Expand United Kingdom'));
    await tester.pumpAndSettle();
    expect(find.text('138.68.172.190'), findsOneWidget);
    expect(find.text('198.51.100.9'), findsOneWidget);
    expect(find.bySemanticsLabel('Copy public IP'), findsOneWidget);
    await tester.tap(find.text('198.51.100.9'));
    await tester.pumpAndSettle();
    expect(find.text('Your IP addresses'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsNothing);
    expect(find.text('Discovery only'), findsOneWidget);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(find.textContaining('restricted'), findsOneWidget);
    expect(find.text('138.68.172.190'), findsNothing);
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be verified'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
