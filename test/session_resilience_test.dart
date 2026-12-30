import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/client_history.dart';
import 'package:fortis_vpn/Service/session_origin.dart';
import 'package:fortis_vpn/ip_details.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Hung exchange times out and retries stop until resume', (
    t,
  ) async {
    final origin = SessionOrigin(() {});
    addTearDown(origin.reset);
    final late = Completer<String>();
    var attempts = 0;
    Future<String?> read(String id, String? candidate) async {
      attempts++;
      if (attempts == 1) return late.future;
      if (attempts == 5) return '2001:db8::42';
      return 'malformed';
    }

    origin.observe('first', read, hidden: false);
    await t.pump(const Duration(seconds: 3));
    expect(attempts, 1);
    for (final seconds in [1, 2, 4]) {
      await t.pump(Duration(seconds: seconds));
    }
    await t.pump(const Duration(minutes: 1));
    origin.observe('first', read, hidden: false);
    expect(attempts, 4);
    expect(origin.address, isNull);
    origin.suspend();
    origin.observe('first', read, hidden: false);
    await t.pump();
    late.complete('192.0.2.7');
    await t.pump();
    expect(attempts, 5);
    expect(origin.address, '2001:db8::42');
  });

  testWidgets(
    'A missing reply retries, an empty reply stops, and a new session cannot inherit the old candidate',
    (t) async {
      final origin = SessionOrigin(() {});
      addTearDown(origin.reset);
      final calls = <(String, String?)>[];
      Future<String?> read(String id, String? candidate) async {
        calls.add((id, candidate));
        return id == 'one' ? null : '';
      }

      origin.prepare('2001:db8::4');
      origin.observe('one', read, hidden: false);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(calls, [('one', '2001:db8::4'), ('one', '2001:db8::4')]);
      origin.observe('two', read, hidden: false);
      await t.pump();
      await t.pump(const Duration(seconds: 10));
      expect(calls.length, 3);
      expect(calls.last, ('two', null));
      expect(origin.address, isNull);
    },
  );

  testWidgets('Masking revokes a pending read and asks the provider to erase', (
    t,
  ) async {
    final reply = Completer<String>();
    final origin = SessionOrigin(() {});
    addTearDown(origin.reset);
    origin.observe('id', (_, _) => reply.future, hidden: false);
    String? sent;
    origin.observe('id', (id, candidate) async {
      sent = candidate;
      return '';
    }, hidden: true);
    reply.complete('192.0.2.8');
    await t.pump();
    expect(sent, '!');
    expect(origin.address, isNull);
  });

  testWidgets('An open IP dialog reacts to loss of protection and masking', (
    t,
  ) async {
    final status = ValueNotifier(0);
    addTearDown(status.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: status,
            builder: (_, value, _) => IpDetailsButton(
              visible: '192.0.2.12',
              origin: '192.0.2.8',
              disconnected: false,
              verified: value == 0,
              masked: value == 2,
              child: const Text('details'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('details'));
    await t.pumpAndSettle();
    expect(
      find.textContaining('Websites you visit through the VPN'),
      findsOneWidget,
    );
    status.value = 1;
    await t.pumpAndSettle();
    expect(find.textContaining('We could not confirm'), findsOneWidget);
    status.value = 2;
    await t.pumpAndSettle();
    expect(find.textContaining('192.0.2.'), findsNothing);
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
  });

  test('a burst of gaps preserves all bytes and bounds the stored entries', () {
    final b = UsageBucket(0);
    for (var i = 0; i < 100; i++) {
      b.recover(i, 10, 20);
    }
    final copy = UsageBucket.decode(b.toJson());
    expect(copy.gaps.length, UsageBucket.maxGaps);
    expect(copy.gaps.last.start, 99);
    expect(copy.gaps.fold<int>(0, (n, g) => n + g.down), 1000);
  });
}
