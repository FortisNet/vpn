import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/diagnostics.dart';
import 'package:fortis_vpn/log_drawer.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('free start measurement logs one result without identity data', () {
    final log = Diagnostics();
    final attempt = log.trialStart();
    attempt.success();
    attempt.success();
    expect(log.newest.first, contains('Free start tap to verified gateway'));
    expect(log.newest.where((e) => e.contains('OK')).length, 1);
    expect(log.newest.first, contains('ms'));
  });
  test('exports only fixed labels and bounded metadata', () {
    final log = Diagnostics();
    log.account('vpn/devices/SECRET/rename?token=SECRET', true)
      ..status = 403
      ..failure(const SocketException('SECRET'));
    log.account('payments?before=SECRET', false).success();
    log.directory().native('connected 192.0.2.4 SECRET');
    log.directory().native('SECRET');
    log.exchange([1, 200, 85, 1]);
    log.exchange([2, 403, 101, 0]);
    log.exchange([3, 'SECRET', 10, 1]);
    log.startFailure(1);
    log.startFailure(2);
    final text = log.export();
    expect(text, contains('HTTP 403'));
    expect(text, contains('GET account /v1/payments'));
    expect(text, contains('/api/enroll · HTTP 200 · OK · 85 ms'));
    expect(text, contains('/api/lease · HTTP 403 · failed · 101 ms'));
    expect(text, contains('lease'));
    expect(text, contains('handshake failed'));
    expect(text, isNot(contains('SECRET')));
    expect(text, isNot(contains('192.0.2.4')));
  });
  test('bounded history and clear suppresses pending completions', () {
    final log = Diagnostics();
    for (var i = 0; i < 310; i++) {
      log.directory().success();
    }
    expect(log.newest, hasLength(Diagnostics.capacity));
    final pending = log.directory();
    log.clear();
    pending.success();
    expect(log.newest, isEmpty);
  });
  testWidgets('drawer updates live, exports a snapshot and clears', (
    tester,
  ) async {
    diagnostics.clear();
    String? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          endDrawer: LogDrawer(
            save: (text) async {
              saved = text;
              return true;
            },
          ),
          body: const SizedBox.shrink(),
        ),
      ),
    );
    tester.state<ScaffoldState>(find.byType(Scaffold)).openEndDrawer();
    await tester.pumpAndSettle();
    expect(find.text('No events yet'), findsOneWidget);
    diagnostics.directory()
      ..status = 200
      ..success();
    await tester.pump();
    expect(find.textContaining('HTTP 200'), findsOneWidget);
    await tester.tap(find.text('Save logs'));
    await tester.pumpAndSettle();
    expect(saved, contains('HTTP 200'));
    expect(find.text('Logs saved'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('No events yet'), findsOneWidget);
    await tester.tap(find.byTooltip('Close logs'));
    await tester.pumpAndSettle();
    expect(find.text('Save logs'), findsNothing);
  });
}
