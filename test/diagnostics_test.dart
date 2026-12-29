import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/diagnostics.dart';
import 'package:fortis_vpn/copyable_value.dart';
import 'package:fortis_vpn/log_drawer.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('registration logs field names and fixed responses only', () {
    final log = Diagnostics();
    log.account('vpn/device/begin?secret=SECRET', true)
      ..requestFields({
        'device': 'SECRET',
        'binding': 'SECRET',
        'SECRET': 'SECRET',
      })
      ..status = 200
      ..sent = 123
      ..received = 45
      ..responseFields({'challenge': 'SECRET', 'attestation': 'signed'})
      ..success();
    expect(log.events.first.details['Request fields'], 'device, binding');
    expect(
      log.events.first.details['Response summary'],
      'challenge present, policy signed',
    );
    log.account('vpn/device/finish', true)
      ..requestFields({
        'device': 'SECRET',
        'challenge': 'SECRET',
        'proof': 'SECRET',
        'evidence': 'SECRET',
      })
      ..status = 200
      ..responseFields({'service': 'vpn', 'session': 'SECRET'})
      ..success();
    expect(
      log.events.first.details['Response summary'],
      'VPN service yes, session present',
    );
    for (final code in ['already_linked', 'SECRET']) {
      log.account('vpn/device/finish', true)
        ..status = 409
        ..responseFields({'error': code, 'message': 'SECRET'})
        ..failure(Exception('SECRET'));
    }
    final saved = log.export();
    expect(saved, contains('vpn/device/begin · HTTP 200'));
    expect(saved, contains('sent 123 B · received 45 B'));
    expect(saved, contains('vpn/device/finish · HTTP 409'));
    expect(saved, contains('already_linked'));
    expect(saved, isNot(contains('SECRET')));
    expect(
      log.events.map((e) => e.details).toString(),
      isNot(contains('SECRET')),
    );
  });

  test('binding failure before HTTP is actionable and propagates', () async {
    final log = Diagnostics();
    await expectLater(
      log.registration(RegistrationStep.create, () async {
        throw const MissingDeviceBinding();
      }),
      throwsA(isA<MissingDeviceBinding>()),
    );
    expect(log.events.first.failed, isTrue);
    expect(
      log.export(),
      contains('Create device binding · failed · native binding unavailable'),
    );
    expect(log.events.any((e) => e.isRequest), isFalse);
  });

  testWidgets(
    'request details follow the matching completion and redact secrets',
    (tester) async {
      diagnostics.clear();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: LogDrawer())),
      );
      final trace = diagnostics.account(
        'vpn/devices/SECRET/revoke?token=SECRET',
        true,
      );
      await tester.pump();
      await tester.tap(find.textContaining('started'));
      await tester.pumpAndSettle();
      expect(find.text('Request details'), findsOneWidget);
      expect(
        find.text('https://account.fortisnet.io/v1/vpn/devices/…'),
        findsOneWidget,
      );
      diagnostics.directory()
        ..status = 200
        ..success();
      trace
        ..sent = 34
        ..received = 56
        ..status = 403
        ..failure(const SocketException('SECRET'));
      await tester.pumpAndSettle();
      expect(find.text('HTTP 403'), findsOneWidget);
      expect(find.text('34 bytes'), findsOneWidget);
      expect(find.text('56 bytes'), findsOneWidget);
      expect(find.textContaining('SECRET'), findsNothing);
      final copy = tester.widget<CopyButton>(find.byType(CopyButton));
      expect(copy.text, contains('Response: HTTP 403'));
      expect(copy.text, isNot(contains('SECRET')));
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      diagnostics.exchange([2, 200, 44, 1]);
      await tester.pump();
      await tester.tap(find.textContaining('/api/lease'));
      await tester.pumpAndSettle();
      expect(find.text('Native VPN'), findsOneWidget);
      expect(find.text('44 ms'), findsOneWidget);
      expect(find.text('https://vpn.fortisnet.io/api/lease'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      diagnostics.clear();
    },
  );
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
