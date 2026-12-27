import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/free_delivery.dart';
import 'package:fortis_vpn/account_plan.dart';
import 'package:fortis_vpn/free_timer.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final start = DateTime.utc(2030);
  final end = start.add(const Duration(minutes: 15));
  final reply = <String, dynamic>{
    'free': {
      'state': 'active',
      'endsAt': end.toIso8601String(),
      'minutes': 15,
      'everyMinutes': 180,
      'nextAt': start.add(const Duration(hours: 3)).toIso8601String(),
    },
    'product': {
      'freeUntil': end.millisecondsSinceEpoch ~/ 1000,
      'freeRemainingMs': 900000,
      'jwt': 'fixture',
    },
    'access': {
      'version': 1,
      'serverTime': start.toIso8601String(),
      'validUntil': end.toIso8601String(),
    },
    'devices': [],
  };
  for (final delay in [0, 2, 10]) {
    testWidgets(
      'UI reaches zero with native time after $delay seconds of delivery',
      (t) async {
        // Three seconds elapsed before issuance. They must not count twice.
        final data = accountForDelivery(
          reply,
          start.subtract(const Duration(seconds: 3)),
          Duration(seconds: 3 + delay),
        );
        final ms = data['product']['freeRemainingMs'] as int;
        expect(ms, 900000 - delay * 1000 + (delay == 0 ? 0 : 50));
        expect(data['product']['jwt'], 'fixture');
        final plan = AccountPlan.fromJson(data);
        final sampled = DateTime.parse(plan.access['serverTime']);
        final initial = t.binding.clock.now();
        int refreshes = 0;
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FreeTimer(
                plan: plan,
                visible: true,
                refresh: () => refreshes++,
                serverNow: () =>
                    sampled.add(t.binding.clock.now().difference(initial)),
              ),
            ),
          ),
        );
        await t.pump(Duration(milliseconds: ms - 1));
        expect(refreshes, 0);
        await t.pump(const Duration(milliseconds: 1));
        expect(refreshes, 1);
        expect(find.text('Checking access…'), findsOneWidget);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  test('challenge delivery lag cannot make the stop earlier', () {
    final result = accountForDelivery(
      reply,
      start.subtract(const Duration(seconds: 5)),
      const Duration(seconds: 3),
    );
    expect(result, same(reply));
    expect(
      accountForDelivery(reply, start, const Duration(seconds: 121)),
      same(reply),
    );
    expect(
      accountForDelivery(reply, null, const Duration(seconds: 5)),
      same(reply),
    );
    expect(
      accountForDelivery(reply, end, const Duration(seconds: 5)),
      same(reply),
    );
    expect(
      accountForDelivery(reply, start, const Duration(seconds: -1)),
      same(reply),
    );
  });
  test('a different window, missing clock or paid replacement keeps its own timing', () {
    for (final data in [
      {...reply, 'free': null},
      {
        ...reply,
        'product': {'expires': 100},
      },
      {
        ...reply,
        'access': {'serverTime': end.toIso8601String()},
      },
      {...reply, 'access': {}},
      {
        ...reply,
        'free': {'state': 'active', 'endsAt': start.toIso8601String()},
      },
    ]) {
      expect(
        accountForDelivery(data, start, const Duration(seconds: 10)),
        same(data),
      );
    }
  });
}
