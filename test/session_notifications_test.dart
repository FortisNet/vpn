import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account_plan.dart';
import 'package:fortis_vpn/session_notifications.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final start = DateTime.utc(2030, 1, 1);
  AccountPlan plan({
    bool paid = false,
    bool local = true,
    String state = 'active',
    int minutes = 60,
    int every = 180,
  }) {
    final end = start.add(Duration(minutes: minutes)).toIso8601String();
    return AccountPlan.fromJson({
      'access': {'version': 1, 'paidCoverage': paid},
      'account': 'private',
      'devices': [
        {'digest': 'a' * 64, 'label': 'phone', 'thisDevice': local},
      ],
      'expires': end,
      'free': {
        'state': state,
        'minutes': minutes,
        'everyMinutes': every,
        if (state == 'active') 'endsAt': end,
        if (state != 'ready')
          'nextAt': start.add(Duration(minutes: every)).toIso8601String(),
      },
    });
  }

  test(
    'first and reward windows use absolute server boundaries, no identity',
    () {
      for (final (minutes, every) in [(60, 180), (15, 180), (360, 720)]) {
        final alerts = sessionDeadlines(
          plan(minutes: minutes, every: every),
          start.add(const Duration(seconds: 20)),
        );
        expect(alerts, {
          'window': start.millisecondsSinceEpoch ~/ 1000 + minutes * 60,
          'left': minutes * 60000 - 20000,
          'next': every * 60000 - 20000,
        });
      }
    },
  );

  test(
    'no session alerts for paid, non-local, malformed or already ready access',
    () {
      for (final p in [
        plan(paid: true),
        plan(local: false),
        plan(state: 'ready'),
        plan(every: 5),
      ]) {
        expect(sessionDeadlines(p, start), isNull);
      }
      expect(
        sessionDeadlines(plan(), start.add(const Duration(hours: 3))),
        isNull,
      );
    },
  );

  test('a waiting snapshot retains just the remaining cooldown', () {
    for (final state in ['waiting', 'active']) {
      expect(
        sessionDeadlines(
          plan(state: state),
          start.add(const Duration(hours: 1)),
        ),
        {'next': 7200000},
      );
    }
  });

  testWidgets(
    'local preferences are independent, persist and never register push',
    (t) async {
      final prefs = {
        'warning': true,
        'expiry': true,
        'ready': false,
        'allowed': true,
      };
      final calls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SessionNotifications.channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'set') {
          prefs.addAll(Map<String, bool>.from(call.arguments as Map));
        }
        return prefs;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SessionNotifications.channel,
          null,
        ),
      );
      Future<void> open() async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ListView(
                children: [
                  SessionNotificationSettings(openSettings: () async => false),
                ],
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Notifications'));
        await t.pumpAndSettle();
      }

      await open();
      expect(
        t
            .widgetList<SwitchListTile>(find.byType(SwitchListTile))
            .map((e) => e.value),
        [true, true, false],
      );
      for (final label in [
        'Free access available again',
        '2 minutes before free time ends',
      ]) {
        await t.tap(find.text(label));
        await t.pumpAndSettle();
      }
      await t.pumpWidget(const SizedBox.shrink());
      await open();
      expect(
        t
            .widgetList<SwitchListTile>(find.byType(SwitchListTile))
            .map((e) => e.value),
        [false, true, true],
      );
      expect(calls, ['settings', 'set', 'set', 'settings']);
    },
  );

  testWidgets('permission refusal offers system settings without login', (
    t,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SessionNotifications.channel,
      (call) async => {
        'warning': true,
        'expiry': true,
        'ready': false,
        'allowed': false,
      },
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        SessionNotifications.channel,
        null,
      ),
    );
    var opened = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              SessionNotificationSettings(
                openSettings: () async {
                  opened++;
                  return true;
                },
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Notifications'));
    await t.pumpAndSettle();
    await t.tap(find.text('Allow notifications'));
    await t.pumpAndSettle();
    expect(opened, 1);
  });
}
