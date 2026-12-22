import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account_plan.dart';
import 'package:fortis_vpn/journey_strings.dart';
import 'package:flutter/widgets.dart';

void main() {
  test('device clock and failed checkout cannot hide active trial', () {
    final plan = AccountPlan.fromJson({
      'devices': [],
      'trial': 'active',
      'expires': '2030-01-03T13:00:00Z',
      'access': {
        'version': 1,
        'serverTime': '2030-01-01T00:00:00Z',
        'checkoutState': 'failed',
      },
    });
    expect(plan.active(DateTime.utc(2040)), isTrue);
    expect(plan.reminder(DateTime.utc(2040)), contains('day'));
  });
  final now = DateTime.utc(2030);
  AccountPlan status(String renewal, {String? checkout, int count = 1}) =>
      AccountPlan.fromJson({
        'devices': [],
        'sources': ['google'],
        'expires': now.add(const Duration(hours: 12)).toIso8601String(),
        'access': {
          'version': 1,
          'renewal': renewal,
          'checkoutState': checkout,
          'recurringCount': count,
          'canSubscribe': false,
        },
      });
  test(
    'confirmed cancellation, grace, unknown renewal and overlapping plans',
    () {
      expect(status('unknown').reminder(now), isNull);
      expect(status('renewing').reminder(now), isNull);
      expect(status('ending').reminder(now), contains('24 hours'));
      expect(status('grace').reminder(now), contains('Payment'));
      expect(status('unknown', count: 2).reminder(now), contains('Multiple'));
      expect(status('unknown', checkout: 'pending').canSubscribe, isFalse);
      expect(
        status('unknown', checkout: 'pending').reminder(now),
        contains('pending'),
      );
    },
  );
  test('receipt amount preserves decimal precision', () {
    const pl = JourneyStrings(Locale('pl'));
    expect(pl.amount('0.00001000', 'BTC'), '0,00001000 BTC');
    expect(pl.tryFree('3 days'), 'Wypróbuj za darmo przez 3 dni');
    expect(pl.localize('Checking exit IP…'), 'Sprawdzanie adresu IP…');
    expect(pl.connectTo('London'), contains('London'));
  });
}
