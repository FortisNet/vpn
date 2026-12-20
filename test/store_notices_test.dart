import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account_plan.dart';

void main() {
  test('Store events are historical and never grant access', () {
    final data = AccountPlan.fromJson({
      'devices': [],
      'notifications': [
        for (final pair in [
          ('apple', 'renewed'),
          ('play', 'refunded'),
          ('other', 'renewed'),
        ])
          {
            'store': pair.$1,
            'kind': pair.$2,
            'receivedAt': '2026-12-01T12:00:00Z',
          },
        null,
      ],
    });
    expect(data.notifications.map((n) => n.label), [
      'App Store · VPN renewed',
      'Google Play · VPN payment refunded',
    ]);
    expect(data.expires, isNull);
    expect(AccountPlan.fromJson({'devices': []}).notifications, isEmpty);
  });
}
