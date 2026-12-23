import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('live chart retains one hour, preserves gaps and clears on reset', () {
    final history = TrafficHistory();
    for (int i = 0; i <= 3700; i++) {
      history.update(['${i * 1000000000}', '$i', '$i']);
    }
    expect(history.chartSampleCount, 3601);
    expect(history.samples, hasLength(61));
    history.update(['3720000000000', '3720', '3720']);
    expect(history.chartSampleCount, 3581);
    expect(history.samples, isEmpty);
    history.update(['3721000000000', '0', '0']);
    expect(history.chartSampleCount, 0);
  });

  test('fallback time stays stable until a native timestamp arrives', () {
    final history = TrafficHistory()..established();
    final observed = history.connectedAt;
    history.update(['0', '0', '0']);
    history.update(['1000000000', '7', '8']);
    expect(history.connectedAt, observed);
    history.update(['2000000000', '10', '11', 'since:1763900000', 'q:21:6']);
    history.update(['3000000000', '11', '12']);
    expect(history.connectedAt?.millisecondsSinceEpoch, 1763900000000);
  });

  testWidgets(
    'visible node refresh is scoped, expires and stops on disconnect',
    (t) async {
      final history = TrafficHistory();
      const node = RegisteredNode('lon', 'London, UK', '192.0.2.1', 1, true);
      final requests = <String>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: AppStatsFooter(
              history,
              gateway: node.ip,
              node: node,
              readHealth: (peer) async {
                requests.add(peer.ip);
                return requests.length == 1
                    ? const RegisteredNode(
                        'lon',
                        'London, UK',
                        '192.0.2.1',
                        1,
                        true,
                        false,
                        23,
                      )
                    : const RegisteredNode(
                        'other',
                        'London, UK',
                        '192.0.2.2',
                        1,
                        true,
                        false,
                        99,
                      );
              },
            ),
          ),
        ),
      );
      await t.pump(Duration.zero);
      await t.pump();
      expect(find.text('23%'), findsOneWidget);
      await t.pump(const Duration(seconds: 15));
      await t.pump();
      expect(requests, [node.ip, node.ip]);
      expect(find.text('99%'), findsNothing);
      await t.pump(const Duration(seconds: 14));
      expect(find.text('23%'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
      expect(requests, hasLength(2));
    },
  );

  testWidgets(
    'hover reads historical totals and selecting jitter toggles back',
    (t) async {
      final h = TrafficHistory()
        ..update(['0', '0', '0'])
        ..update(['1000000000', '1024', '2048', 'q:10:7'])
        ..update(['2000000000', '4096', '8192', 'q:31:45']);
      await t.pumpWidget(
        MaterialApp(home: Scaffold(bottomNavigationBar: AppStatsFooter(h))),
      );
      final graph = find.byKey(const ValueKey('traffic-history'));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getTopLeft(graph) + const Offset(4, 10));
      await t.pumpAndSettle();
      expect(
        find.textContaining('Downloaded 1.0 KiB   Uploaded 2.0 KiB'),
        findsOneWidget,
      );
      await mouse.moveTo(t.getTopRight(graph) + const Offset(-4, 10));
      await t.pumpAndSettle();
      expect(
        find.textContaining('Downloaded 4.0 KiB   Uploaded 8.0 KiB'),
        findsOneWidget,
      );
      final metric = find.text('Network jitter').first;
      await mouse.moveTo(t.getCenter(metric));
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(
        find.textContaining('Variation in the arrival times'),
        findsOneWidget,
      );
      await mouse.moveTo(Offset.zero);
      await t.pumpAndSettle();
      await t.tap(metric);
      await t.pumpAndSettle();
      expect(find.text('Download / Upload'), findsNothing);
      await mouse.moveTo(t.getTopLeft(graph) + const Offset(4, 10));
      await t.pumpAndSettle();
      expect(find.textContaining('Network jitter  7 ms'), findsOneWidget);
      await t.tap(metric);
      await t.pumpAndSettle();
      expect(find.text('Download / Upload'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
