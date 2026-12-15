import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/mac_session.dart';
import 'package:fortis_vpn/discovery_dashboard.dart';
import 'package:material_ui/material_ui.dart';

class FakeWorker implements MacSession {
  final events = StreamController<String>();
  String? peer;
  bool stopped = false;
  @override
  Stream<String> start(String address) {
    peer = address;
    return events.stream;
  }

  @override
  Future<void> stop() async {
    stopped = true;
    if (!events.isClosed) await events.close();
  }
}

void main() {
  const one = RegisteredNode('one', 'London', '198.51.100.1', 1, false, true);
  const two = RegisteredNode('two', 'Paris', '198.51.100.2', 3, false, true);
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
  for (final multiple in [false, true]) {
    testWidgets('select, connect, verify and disconnect multiple=$multiple', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(850, 585);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fake = FakeWorker();
      await tester.pumpWidget(
        MaterialApp(
          home: DiscoveryDashboard(
            createSession: () => fake,
            fetch: () async =>
                DirectorySnapshot('198.51.100.9', [one, if (multiple) two]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final node = multiple ? two : one;
      if (multiple) {
        await tester.scrollUntilVisible(
          find.text('Connect'),
          75,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Connect'));
        await tester.pumpAndSettle();
        expect(fake.peer, isNull);
        expect(find.text('Select a test node'), findsOneWidget);
      } else {
        expect(find.text('Selected · London'), findsOneWidget);
      }
      await tester.tap(find.text(node.location));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Connect'),
        75,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(fake.peer, node.ip);
      fake.events.add('AUTH ChaCha20-Poly1305');
      await tester.pumpAndSettle();
      expect(find.text('Cancel'), findsOneWidget);
      fake.events.add('VERIFIED ${node.ip}');
      await tester.pumpAndSettle();
      expect(find.text('Disconnect'), findsOneWidget);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(fake.stopped, isTrue);
      expect(find.text('Connect'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
