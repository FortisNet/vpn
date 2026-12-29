import 'dart:convert';
import 'dart:io';

import 'package:fortis_vpn/http_preview.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:fortis_vpn/diagnostics.dart';
import 'package:fortis_vpn/copyable_value.dart';
import 'package:fortis_vpn/log_page.dart';
import 'package:fortis_vpn/log_search.dart';
import 'package:fortis_vpn/sheet_handle.dart';
import 'package:fortis_vpn/palette.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('previews mask values, nested data and arbitrary field names', () {
    final result = HttpPreview.body({
      'device': {'connect': true, 'key': 'SECRET'},
      'product': {
        'signature': 'SECRET',
        'email': 'SECRET',
        'free': {'minutes': 15},
      },
      'nodes': [
        {'ip': 'SECRET', 'id': 123456, 'SECRET': 'yes'},
      ],
      'SECRET': 'SECRET',
      'platform': 'SECRET',
      'accepted': true,
    });
    expect(result, contains('\n  "device": "[masked]"'));
    expect(result, isNot(contains('SECRET')));
    expect(result, isNot(contains('123456')));
    expect(jsonDecode(result)['product']['free']['minutes'], 15);
    expect(jsonDecode(result)['accepted'], true);
    expect(HttpPreview.text('SECRET'), 'Non-JSON body omitted');
    expect(HttpPreview.text('SECRET' * 20000), 'Large body omitted');
    expect(
      HttpPreview.body(List.filled(500, {'device': 'SECRET'})).length,
      lessThan(250),
    );
  });

  test('native exchange masks known fields and validates the channel', () {
    final log = Diagnostics();
    log.exchange([4, 200, 5, 1, 15, 256, 512]);
    final event = log.operations.single;
    expect(event.id, isNotNull);
    expect(
      event.details['Endpoint'],
      'https://account.fortisnet.io/v1/vpn/renew',
    );
    expect(jsonDecode(event.requestBody!), {'id': '[masked]'});
    expect(jsonDecode(event.responseBody!), {'product': '[masked]'});
    expect(
      jsonDecode(event.responseHeaders!)['content-type'],
      'application/json',
    );
    log.exchange([4, 200, 5, 1, 15, 256, 'SECRET']);
    expect(log.operations, hasLength(1));
  });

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

  testWidgets('an existing Material handle suppresses the extra grip', (
    t,
  ) async {
    const key = ValueKey('second-handle');
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(bottomSheetTheme: AppTheme.sheets),
        home: Scaffold(
          body: BottomSheet(
            showDragHandle: true,
            onClosing: () {},
            builder: (_) => const SheetHandle(gripKey: key),
          ),
        ),
      ),
    );
    expect(find.byKey(key), findsNothing);
    final grip = find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color ==
              Palette.secondary.withValues(alpha: .6),
    );
    expect(t.getSize(grip), const Size(32, 3));
  });

  testWidgets(
    'request details follow the matching completion and redact secrets',
    (tester) async {
      diagnostics.clear();
      await tester.pumpWidget(const MaterialApp(home: LogPage()));
      final trace = diagnostics.account(
        'vpn/devices/SECRET/revoke?token=SECRET',
        true,
      );
      await tester.pump();
      await tester.tap(find.textContaining('started'));
      await tester.pumpAndSettle();
      final title = find.text('Request details');
      final number = find.descendant(
        of: find.byKey(const ValueKey('log-header')),
        matching: find.text('#${diagnostics.operations.first.id}'),
      );
      expect(find.text('Close'), findsNothing);
      expect(tester.getCenter(title).dx, lessThan(tester.getCenter(number).dx));
      expect(
        tester.getTopRight(number).dx,
        closeTo(tester.getTopLeft(find.byType(CopyButton).first).dx, 1),
      );
      final grip = tester.getRect(find.byKey(const ValueKey('log-handle')));
      final header = tester.getRect(find.byKey(const ValueKey('log-header')));
      final sheet = find.byType(BottomSheet);
      expect(tester.widget<BottomSheet>(sheet).showDragHandle, isFalse);
      expect(grip.top - tester.getTopLeft(sheet).dy, 7);
      expect(grip.size, const Size(32, 3));
      final handle = tester.widget<Container>(
        find.byKey(const ValueKey('log-handle')),
      );
      expect(
        (handle.decoration as BoxDecoration).color,
        Palette.secondary.withValues(alpha: .6),
      );
      expect(grip.center.dx, header.center.dx);
      expect(grip.top - header.top, 7);
      expect(
        tester.getTopLeft(find.byType(CopyButton).first).dy - grip.bottom,
        7,
      );
      for (final section in [
        'Request headers',
        'Request body',
        'Response headers',
        'Response body',
      ]) {
        expect(find.text(section), findsOneWidget);
      }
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
      expect(find.text('56 bytes'), findsOneWidget);
      final method = tester.getTopLeft(find.text('Method'));
      final response = tester.getTopLeft(find.text('Response'));
      expect(tester.getTopLeft(find.text('Duration')).dy, method.dy);
      expect(tester.getTopLeft(find.text('Request time')).dy, method.dy);
      expect(tester.getTopLeft(find.text('Result')).dy, response.dy);
      expect(tester.getTopLeft(find.text('Response size')).dy, response.dy);
      expect(response.dy, greaterThan(method.dy));
      expect(tester.getTopLeft(find.text('Endpoint')).dy, lessThan(method.dy));
      expect(find.text('34 bytes'), findsNothing);
      await tester.ensureVisible(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('34 bytes'), findsOneWidget);
      expect(find.text('90 bytes'), findsOneWidget);
      expect(find.text('Client error'), findsOneWidget);
      for (final label in ['Source', 'Platform', 'App release']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.textContaining('SECRET'), findsNothing);
      final copy = tester.widget<CopyButton>(
        find.byWidgetPredicate((w) => w is CopyButton && w.label == 'details'),
      );
      expect(copy.text, contains('Response: HTTP 403'));
      expect(copy.text, isNot(contains('SECRET')));
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      final start = DateTime.utc(2026, 5, 12, 23, 45, 37);
      diagnostics.exchange([
        2,
        200,
        44,
        1,
        15,
        0,
        0,
        start.millisecondsSinceEpoch,
        789,
      ]);
      await tester.pump();
      await tester.tap(find.textContaining('/api/lease'));
      await tester.pumpAndSettle();
      expect(find.text('Native VPN'), findsNothing);
      expect(find.text('44 ms'), findsOneWidget);
      expect(find.text('789 bytes'), findsOneWidget);
      expect(
        find.text(start.toLocal().toIso8601String().substring(11, 19)),
        findsOneWidget,
      );
      expect(find.text('https://vpn.fortisnet.io/api/lease'), findsOneWidget);
      await tester.tapAt(const Offset(8, 8));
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
  test('response phases distinguish empty and interrupted bodies', () {
    final log = Diagnostics();
    log.pins()
      ..responseStarted(200)
      ..responseRead()
      ..success();
    final done = log.operations.single;
    expect(done.received, 0);
    expect(done.headersMs! + done.bodyMs!, lessThanOrEqualTo(done.elapsed!));
    log.pins()
      ..responseStarted(200)
      ..failure(const SocketException('SECRET'));
    final interrupted = log.operations.first;
    expect(interrupted.bodyMs, isNull);
    expect(interrupted.failed, isTrue);
    expect(interrupted.received, isNull);
  });

  testWidgets('log IDs sit below icons and methods lead request titles', (
    t,
  ) async {
    diagnostics.clear();
    addTearDown(diagnostics.clear);
    diagnostics.directory()
      ..status = 200
      ..success();
    diagnostics.account('vpn/bind', true);
    await t.pumpWidget(const MaterialApp(home: LogPage()));
    for (final event in diagnostics.operations) {
      final id = find.text('#${event.id}');
      final tile = find.ancestor(of: id, matching: find.byType(ListTile));
      final icon = find.descendant(
        of: tile,
        matching: find.byIcon(event.pending ? Icons.schedule : Icons.swap_vert),
      );
      expect(
        t.getTopLeft(id).dy,
        greaterThanOrEqualTo(t.getBottomLeft(icon).dy),
      );
      final tag = find.text(event.pending ? 'POST' : 'GET');
      expect(t.getTopLeft(tag).dx, greaterThan(t.getTopRight(id).dx));
      expect(find.textContaining(event.description), findsOneWidget);
      expect(event.line, contains('#${event.id} ${event.operation}'));
    }
  });

  testWidgets('sheet pages stay in filtered order during live updates', (
    t,
  ) async {
    diagnostics.clear();
    addTearDown(diagnostics.clear);
    diagnostics.account('vpn/offer', false)
      ..status = 200
      ..success();
    diagnostics.startFailure(2);
    final middle = diagnostics.account('vpn/bind', true);
    diagnostics.account('vpn/challenge', true)
      ..status = 503
      ..failure(Exception());
    await t.pumpWidget(const MaterialApp(home: LogPage()));
    await t.enterText(find.byType(TextField), 'account');
    await t.pumpAndSettle();
    await t.tap(find.textContaining('/vpn/bind'));
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('2 / 3'), findsOneWidget);
    final sheet = t.getRect(find.byType(PageView));
    Rect progress() =>
        t.getRect(find.byKey(const ValueKey('log-page-progress')));
    expect(progress().topLeft, sheet.bottomLeft);
    expect(progress().width, closeTo(sheet.width * 2 / 3, .01));
    expect(t.getCenter(find.text('2 / 3')).dx, closeTo(sheet.center.dx, 1));
    expect(t.getCenter(find.text('Back')).dx, lessThan(sheet.left + 90));
    expect(t.getCenter(find.text('Next')).dx, greaterThan(sheet.right - 90));
    String copied() => t
        .widget<CopyButton>(
          find.byWidgetPredicate(
            (w) => w is CopyButton && w.label == 'details',
          ),
        )
        .text;
    bool enabled(String label) =>
        t
            .widget<TextButton>(find.widgetWithText(TextButton, label))
            .onPressed !=
        null;
    expect(copied(), contains('/vpn/bind'));
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();
    expect(enabled('Next'), isFalse);
    expect(progress().width, closeTo(sheet.width, .01));
    expect(copied(), contains('/vpn/offer'));
    diagnostics.account('vpn/apple', true);
    middle
      ..status = 201
      ..success();
    await t.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    await t.drag(find.byType(PageView), const Offset(540, 0));
    await t.pumpAndSettle();
    expect(copied(), contains('HTTP 201'));
    await t.tap(find.text('Back'));
    await t.pumpAndSettle();
    expect(enabled('Back'), isFalse);
    expect(progress().width, closeTo(sheet.width / 3, .01));
    expect(copied(), contains('/vpn/challenge'));
    await t.drag(find.byType(PageView), const Offset(-540, 0));
    await t.pumpAndSettle();
    expect(copied(), contains('/vpn/bind'));
    await t.tapAt(const Offset(8, 8));
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('account'), findsOneWidget);
  });

  testWidgets('request sheet always receives live completions', (t) async {
    diagnostics.clear();
    addTearDown(diagnostics.clear);
    final trace = diagnostics.directory();
    await t.pumpWidget(const MaterialApp(home: LogPage()));
    expect(find.byTooltip('Pause live updates'), findsNothing);
    await t.tap(find.textContaining('started'));
    await t.pumpAndSettle();
    trace
      ..status = 200
      ..success();
    await t.pumpAndSettle();
    expect(find.text('1 / 1'), findsOneWidget);
    expect(find.text('Started'), findsNothing);
    expect(find.text('HTTP 200'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  });

  testWidgets(
    'preview sections copy masked JSON independently and remember each page',
    (t) async {
      diagnostics.clear();
      addTearDown(diagnostics.clear);
      String? copied;
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      diagnostics.directory().success();
      diagnostics.account('vpn/bind', true)
        ..requestFields({'proof': 'SECRET', 'connect': true})
        ..responseFields({'accepted': true})
        ..status = 200
        ..success();
      final event = diagnostics.operations.first;
      await t.pumpWidget(const MaterialApp(home: LogPage()));
      await t.tap(find.textContaining('/vpn/bind'));
      await t.pumpAndSettle();
      for (final field in event.previews.entries) {
        final copy = find.byWidgetPredicate(
          (w) => w is CopyButton && w.label == field.key.toLowerCase(),
        );
        await t.ensureVisible(copy);
        await t.pumpAndSettle();
        await t.tap(copy);
        await t.pumpAndSettle();
        expect(copied, field.value);
        expect(copied, isNot(contains('SECRET')));
      }
      final json = find.text(event.requestBody!);
      expect(json, findsNothing);
      final body = find.text('Request body');
      await t.ensureVisible(body);
      await t.tap(body);
      await t.pumpAndSettle();
      final span = t.widget<Text>(json).textSpan! as TextSpan;
      expect(span.toPlainText(), event.requestBody);
      expect(
        span.children!
            .map((s) => s.style?.color)
            .whereType<Color>()
            .toSet()
            .length,
        greaterThanOrEqualTo(3),
      );
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
      expect(find.text('No body'), findsNothing);
      await t.tap(find.text('Back'));
      await t.pumpAndSettle();
      expect(json, findsOneWidget);
      await t.ensureVisible(body);
      await t.tap(body);
      await t.pumpAndSettle();
      expect(json, findsNothing);
    },
  );

  testWidgets('HTTP sections fit narrow screens with large text', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 560);
    addTearDown(t.view.reset);
    diagnostics.clear();
    addTearDown(diagnostics.clear);
    diagnostics.account('vpn/bind', true)
      ..requestFields({'proof': 'SECRET', 'connect': true})
      ..success();
    await t.pumpWidget(const MaterialApp(home: LogPage(), builder: _largeText));
    final row = find.textContaining('/vpn/bind');
    await t.scrollUntilVisible(
      row,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await t.tap(row);
    await t.pumpAndSettle();
    final section = find.text('Request body');
    await t.ensureVisible(section);
    await t.pumpAndSettle();
    await t.tap(section);
    await t.pumpAndSettle();
    expect(
      find.text(diagnostics.operations.first.requestBody!),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('logs fit a narrow phone with large text', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 560);
    addTearDown(t.view.reset);
    diagnostics.clear();
    addTearDown(diagnostics.clear);
    diagnostics.startFailure(2);
    await t.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(2)),
          child: LogPage(),
        ),
      ),
    );
    final row = find.textContaining('handshake failed');
    await t.scrollUntilVisible(
      row,
      120,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 10,
    );
    await t.pumpAndSettle();
    await t.tap(row);
    await t.pumpAndSettle();
    expect(find.text('Next check'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('bind metadata includes only known names and outcomes', () {
    final log = Diagnostics();
    log.account('vpn/bind', true)
      ..requestFields({
        'challenge': 'SECRET',
        'proof': 'SECRET',
        'connect': true,
        'SECRET': 42,
      })
      ..status = 200
      ..responseFields({
        'product': {'token': 'SECRET'},
      })
      ..success();
    final row = log.operations.single;
    expect(row.requestInfo, 'challenge, proof, connect');
    expect(row.responseInfo, contains('product present'));
    expect(Diagnostics.exportView(log.operations), isNot(contains('SECRET')));
  });

  test('operations group by ID and keep native events independent', () {
    final log = Diagnostics();
    final pending = log.directory();
    log.directory().success();
    log.exchange([2, 200, 999, 1]);
    log.exchange([2, 0, 1000, 0]);
    log.startFailure(5);
    expect(log.operations, hasLength(5));
    expect(log.operations.where((e) => e.failed), hasLength(2));
    expect(log.operations.where((e) => e.slow).single.elapsed, 1000);
    expect(log.operations.where((e) => e.pending), hasLength(1));
    pending.success();
    expect(log.operations, hasLength(5));
    expect(log.operations.any((e) => e.pending), isFalse);
  });

  testWidgets(
    'search finds full endpoints, IDs, combined terms and safe fields',
    (t) async {
      diagnostics.clear();
      addTearDown(diagnostics.clear);
      diagnostics.directory()
        ..status = 200
        ..success();
      diagnostics.account('vpn/bind?token=HIDDENKEY', true)
        ..requestFields({'proof': 'HIDDENKEY', 'connect': true})
        ..responseFields({'error': 'gateway_busy'})
        ..status = 503
        ..failure(Exception());
      final id = diagnostics.operations.first.id!;
      await t.pumpWidget(const MaterialApp(home: LogPage()));
      final input = find.byType(TextField);
      for (final term in [
        'https://account.fortisnet.io/v1/vpn/bind',
        'POST   bind 503',
        '#$id',
        '$id',
        'gateway_busy',
        'connect',
        'SERVER ERROR',
      ]) {
        await t.enterText(input, term);
        await t.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(ListTile),
            matching: find.textContaining('/vpn/bind'),
          ),
          findsOneWidget,
          reason: term,
        );
        expect(find.textContaining('/api/nodes'), findsNothing, reason: term);
      }
      await t.enterText(input, 'HIDDENKEY');
      await t.pumpAndSettle();
      expect(find.text('No matching operations'), findsOneWidget);
      await t.enterText(input, 'vpn.fortisnet.io');
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.textContaining('/api/nodes'), findsOneWidget);
      expect(find.textContaining('/vpn/bind'), findsNothing);
      await t.tap(find.byTooltip('Clear search'));
      await t.pumpAndSettle();
      expect(find.textContaining('/vpn/bind'), findsOneWidget);
    },
  );

  testWidgets(
    'matches follow the filtered log into the sheet and masked JSON',
    (t) async {
      diagnostics.clear();
      addTearDown(diagnostics.clear);
      diagnostics.account('vpn/bind', true)
        ..requestFields({'connect': true, 'proof': 'SECRET'})
        ..status = 503
        ..failure(Exception());
      final event = diagnostics.operations.first;
      Iterable<String> marked(InlineSpan span) sync* {
        if (span is! TextSpan) return;
        if (span.style == LogSearch.mark) yield span.text!;
        for (final part in span.children ?? <InlineSpan>[]) {
          yield* marked(part);
        }
      }

      List<String> hits(Finder root) => [
        for (final text in t.widgetList<Text>(
          find.descendant(of: root, matching: find.byType(Text)),
        ))
          if (text.textSpan != null) ...marked(text.textSpan!),
      ];
      await t.pumpWidget(const MaterialApp(home: LogPage()));
      await t.enterText(
        find.byType(TextField),
        '#${event.id} post BIND 503 conNECT',
      );
      await t.pumpAndSettle();
      final terms = ['#${event.id}', 'POST', 'bind', '503', 'connect'];
      expect(hits(find.byType(ListTile)), containsAll(terms));
      await t.tap(
        find.descendant(
          of: find.byType(ListTile),
          matching: find.textContaining('/vpn/bind'),
        ),
      );
      await t.pumpAndSettle();
      expect(hits(find.byType(BottomSheet)), containsAll(terms));
      expect(find.text(event.requestBody!), findsOneWidget);
      expect(find.textContaining('SECRET'), findsNothing);
      await t.tapAt(const Offset(8, 8));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Clear search'));
      await t.pumpAndSettle();
      expect(hits(find.byType(ListTile)), isEmpty);
    },
  );

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'typing on $platform keeps the same keyboard and caret across live updates',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);
        diagnostics.clear();
        addTearDown(diagnostics.clear);
        diagnostics.account('vpn/bind', true)
          ..status = 200
          ..success();
        diagnostics.directory().success();
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: platform),
            home: const LogPage(),
          ),
        );
        final field = find.byType(TextField);
        await t.tap(field);
        await t.pump();
        t.view.viewInsets = const FakeViewPadding(bottom: 330);
        await t.pumpAndSettle();
        final original = t.state<EditableTextState>(find.byType(EditableText));
        final editor = t.widget<TextField>(field);
        t.testTextInput.log.clear();
        for (final word in ['b', 'bi', 'bin', 'bind', 'bindx', 'bind']) {
          expect(t.testTextInput.isVisible, isTrue, reason: word);
          t.testTextInput.updateEditingValue(
            TextEditingValue(
              text: word,
              selection: TextSelection.collapsed(offset: word.length),
            ),
          );
          await t.pump();
          diagnostics.directory().success();
          await t.pump(const Duration(milliseconds: 200));
          expect(
            t.state<EditableTextState>(find.byType(EditableText)),
            same(original),
          );
          expect(t.widget<TextField>(field), same(editor));
          expect(original.widget.focusNode.hasFocus, isTrue, reason: word);
          expect(original.widget.controller.text, word);
          expect(
            original.widget.controller.selection.extentOffset,
            word.length,
          );
          expect(t.takeException(), isNull);
        }
        expect(find.textContaining('/vpn/bind'), findsOneWidget);
        expect(find.textContaining('/api/nodes'), findsNothing);
        expect(
          t.testTextInput.log.map((call) => call.method),
          isNot(contains('TextInput.clearClient')),
        );
        await t.tap(find.byTooltip('Clear search'));
        await t.pumpAndSettle();
        expect(original.widget.focusNode.hasFocus, isTrue);
        expect(original.widget.controller.text, isEmpty);
        t.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: 'nodes',
            selection: TextSelection.collapsed(offset: 5),
          ),
        );
        await t.pumpAndSettle();
        expect(find.textContaining('/api/nodes'), findsWidgets);
        expect(find.textContaining('/vpn/bind'), findsNothing);
      },
    );
  }
  testWidgets('a second category tap restores All and keeps the search', (
    t,
  ) async {
    diagnostics.clear();
    addTearDown(diagnostics.clear);
    diagnostics.directory()
      ..status = 200
      ..success();
    diagnostics.account('vpn/bind', true)
      ..status = 503
      ..failure(Exception());
    diagnostics.startFailure(2);
    await t.pumpWidget(const MaterialApp(home: LogPage()));
    await t.enterText(find.byType(TextField), 'Flutter');
    await t.pumpAndSettle();
    final failures = find.text('Failures 1');
    await t.tap(failures);
    await t.pumpAndSettle();
    expect(find.textContaining('HTTP 200'), findsNothing);
    await t.tap(failures);
    await t.pumpAndSettle();
    final all = find.widgetWithText(ChoiceChip, 'All 2');
    expect(t.widget<ChoiceChip>(all).selected, isTrue);
    expect(find.textContaining('HTTP 200'), findsOneWidget);
    expect(find.textContaining('handshake failed'), findsNothing);
    await t.tap(all);
    await t.pumpAndSettle();
    expect(t.widget<ChoiceChip>(all).selected, isTrue);
  });

  testWidgets('search and export only matching live logs', (t) async {
    diagnostics.clear();
    addTearDown(diagnostics.clear);
    String? saved;
    await t.pumpWidget(
      MaterialApp(
        home: LogPage(
          save: (text) async {
            saved = text;
            return true;
          },
        ),
      ),
    );
    expect(find.text('No events yet'), findsOneWidget);
    diagnostics.directory()
      ..status = 200
      ..success();
    diagnostics.account('vpn/bind', true)
      ..status = 503
      ..failure(Exception('SECRET'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Pause live updates'), findsNothing);
    diagnostics.startFailure(2);
    await t.pump();
    expect(find.textContaining('handshake failed'), findsOneWidget);
    await t.tap(find.text('Failures 2'));
    await t.pumpAndSettle();
    expect(find.textContaining('HTTP 200'), findsNothing);
    await t.enterText(find.byType(TextField), 'BIND');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Save visible logs'));
    await t.pumpAndSettle();
    expect(saved, contains('HTTP 503'));
    expect(saved, isNot(contains('HTTP 200')));
    expect(saved, isNot(contains('SECRET')));
    expect(find.text('Logs saved'), findsOneWidget);
    expect(find.textContaining('handshake failed'), findsNothing);
    await t.tap(find.byTooltip('Clear search'));
    await t.pumpAndSettle();
    expect(find.textContaining('handshake failed'), findsOneWidget);
    await t.tap(find.byTooltip('Clear all logs'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(diagnostics.operations, hasLength(3));
    await t.tap(find.byTooltip('Clear all logs'));
    await t.pumpAndSettle();
    await t.tap(find.text('Clear'));
    await t.pumpAndSettle();
    expect(find.text('No events yet'), findsOneWidget);
  });
}

Widget _largeText(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
  child: child!,
);
