import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account_plan.dart';
import 'package:fortis_vpn/journey_strings.dart';
import 'package:flutter/widgets.dart';

void main() {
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
    expect(pl.connectTo('London'), contains('London'));
  });
}
