import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account_plan.dart';
import 'package:fortis_vpn/free_window.dart';
import 'package:fortis_vpn/free_timer.dart';
import 'package:fortis_vpn/journey_strings.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const ready = {'state': 'ready', 'minutes': 15, 'everyMinutes': 180};
  final active = {
    ...ready,
    'state': 'active',
    'endsAt': '2030-01-01T10:15Z',
    'nextAt': '2030-01-01T13:00Z',
  };
  const en = JourneyStrings(Locale('en')), pl = JourneyStrings(Locale('pl'));
  testWidgets(
    'compact strip uses the actual duration, local deadline and next allowance',
    (t) async {
      var now = DateTime.utc(2030, 1, 1, 10, 7, 30);
      Future<void> render(Map<String, dynamic> window) async {
        final plan = AccountPlan.fromJson({
          'devices': [],
          'free': window,
          'access': {'version': 1, 'serverTime': now.toIso8601String()},
        });
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FreeTimer(
                plan: plan,
                visible: true,
                refresh: () {},
                serverNow: () => now,
                compact: true,
              ),
            ),
          ),
        );
      }

      await render(ready);
      expect(find.textContaining('15 min free'), findsNothing);
      await render(active);
      expect(find.text('07:30 left · 50%'), findsOneWidget);
      expect(
        t
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.5,
      );
      expect(find.textContaining('Ends at'), findsOneWidget);
      now = now.add(const Duration(seconds: 450));
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Checking access…'), findsOneWidget);
      await render({...ready, 'state': 'waiting', 'nextAt': active['nextAt']});
      expect(
        find.textContaining('Next free 15 min in 2:45:00'),
        findsOneWidget,
      );
      expect(find.textContaining('Available at'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    },
  );
  test('invalid previews never become an offer', () {
    for (final invalid in [
      null,
      {},
      {...ready, 'minutes': 180},
      {...ready, 'minutes': 4},
      {...ready, 'everyMinutes': 43201},
      {...ready, 'state': 'waiting'},
      {...active, 'nextAt': active['endsAt']},
      {...active, 'endsAt': 'bad'},
    ]) {
      expect(FreeWindow.parse(invalid), isNull);
    }
  });
  test('a new device sees the bonus once and the ordinary interval', () {
    final intro = FreeWindow.parse({
      ...ready,
      'introductory': true,
      'minutes': 60,
      'standardMinutes': 15,
    })!;
    expect(
      en.windowText(intro, 0),
      contains('First 1 hour free, then 15 min every 3 hours'),
    );
    expect(pl.windowText(intro, 0), contains('15 min co 3 godz.'));
    expect(en.windowText(FreeWindow.parse(ready)!, 0), contains('disconnect'));
    expect(en.windowText(intro, 0), contains('VPN protection stops'));
    expect(pl.windowText(intro, 0), contains('ochrona VPN'));
    expect(en.trialDetails('15 min'), contains('VPN protection stops'));
  });
  test(
    'reward expiration invalidates the offer but leaves a running window alone',
    () {
      const until = '2030-01-01T10:05:00Z';
      final preview = FreeWindow.parse({...ready, 'rewardUntil': until})!;
      expect(
        en.windowText(preview, 60),
        contains('Reward until 2030-01-01 10:05 UTC'),
      );
      expect(pl.windowText(preview, 60), contains('Nagroda do'));
      expect(en.windowText(preview, 0), 'Checking access…');
      expect(FreeWindow.parse({...ready, 'rewardUntil': 'invalid'}), isNull);
      final plan = AccountPlan.fromJson({
        'devices': [],
        'free': {...ready, 'rewardUntil': until},
        'access': {'version': 1, 'serverTime': until},
      });
      expect(plan.eligible, false);
      final running = FreeWindow.parse({...active, 'rewardUntil': until})!;
      expect(running.deadline, running.endsAt);
      expect(en.windowText(running, 300), '05:00 free left');
    },
  );
  test('two minute warning, zero, next start and long durations', () {
    final window = FreeWindow.parse(active)!;
    expect(en.windowText(window, 121), '02:01 free left');
    expect(en.windowText(window, 120), 'Free time ends in 02:00');
    expect(en.windowText(window, 5), contains('00:05 left'));
    expect(en.windowText(window, 5, announce: true), contains('Less than'));
    final initial = FreeWindow.parse({
      ...active,
      'state': 'waiting',
      'registrationWait': true,
    })!;
    expect(en.windowText(initial, 10800), contains('device is new'));
    expect(pl.windowText(initial, 10800), contains('3:00:00'));
    expect(pl.windowText(window, 1), contains('00:01'));
    expect(en.windowText(window, 0), 'Checking access…');
    expect(freeClock(21600), '6:00:00');
    final waiting = FreeWindow.parse({...active, 'state': 'waiting'})!;
    expect(pl.windowText(waiting, 61), contains('01:01'));
    expect(waiting.deadline, window.nextAt);
  });
  test('server time takes precedence over local clock jumps', () {
    final plan = AccountPlan.fromJson({
      'devices': [],
      'free': active,
      'expires': active['endsAt'],
      'access': {'version': 1, 'serverTime': '2030-01-01T10:00Z'},
    });
    expect(plan.active(DateTime(2050)), true);
    expect(plan.estimatedNow(DateTime(1990)).year, 2030);
    expect(plan.eligible, false);
  });
  test('a ready offer cannot authorize a stale deadline', () {
    final plan = AccountPlan.fromJson({
      'devices': [],
      'free': ready,
      'expires': active['endsAt'],
      'access': {'version': 1, 'serverTime': '2030-01-01T10:00Z'},
    });
    expect(plan.active(DateTime(2029)), false);
  });
  testWidgets(
    'unstarted reward has one deadline and an optional plans action',
    (t) async {
      var plans = 0, refreshes = 0;
      final initial = t.binding.clock.now();
      final plan = AccountPlan.fromJson({
        'devices': [],
        'free': {...ready, 'rewardUntil': '2030-01-01T10:00:10Z'},
        'access': {'version': 1, 'serverTime': '2030-01-01T10:00:00Z'},
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FreeTimer(
              plan: plan,
              visible: true,
              refresh: () => refreshes++,
              plans: () => plans++,
              serverNow: () => DateTime.utc(
                2030,
                1,
                1,
                10,
              ).add(t.binding.clock.now().difference(initial)),
            ),
          ),
        ),
      );
      await t.tap(find.text('View plans'));
      expect(plans, 1);
      await t.pump(const Duration(seconds: 9));
      expect(refreshes, 0);
      await t.pump(const Duration(seconds: 1));
      expect(refreshes, 1);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 2));
      expect(refreshes, 1);
    },
  );
  testWidgets('offline expiry backs off and pauses when the app is hidden', (
    t,
  ) async {
    final plan = AccountPlan.fromJson({
      'devices': [],
      'free': active,
      'expires': active['endsAt'],
      'access': {'version': 1, 'serverTime': '2030-01-01T10:15Z'},
    });
    int reads = 0;
    Widget timer(bool visible) => MaterialApp(
      home: Scaffold(
        body: FreeTimer(plan: plan, visible: visible, refresh: () => reads++),
      ),
    );
    await t.pumpWidget(timer(true));
    expect(find.text('Checking access…'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    expect(reads, 1);
    await t.pump(const Duration(seconds: 1));
    expect(reads, 1);
    await t.pump(const Duration(seconds: 1));
    expect(reads, 2);
    await t.pumpWidget(timer(false));
    await t.pump(const Duration(minutes: 2));
    expect(reads, 2);
    await t.pumpWidget(timer(true));
    await t.pump(const Duration(seconds: 1));
    expect(reads, 3);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
