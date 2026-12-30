import 'free_window.dart';
import 'commerce_policy.dart';
import 'device_registration.dart';

// A reservation is an authorization at the gateway, not a live presence signal.
class AccountDevice {
  const AccountDevice(this.id, this.name, this.until, this.local);

  final String id, name;
  final DateTime? until;
  final bool local;

  bool reserved(DateTime now) => until?.isAfter(now) ?? false;

  factory AccountDevice.parse(Map<String, dynamic> data) {
    final id = data['digest'] as String;
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw const FormatException('Invalid device ID');
    }
    return AccountDevice(
      id,
      data['label'] as String,
      DateTime.tryParse(data['lease_until'] as String? ?? ''),
      data['thisDevice'] == true,
    );
  }
}

class StoreNotice {
  const StoreNotice(this.label, this.receivedAt);
  final String label;
  final DateTime receivedAt;

  static Iterable<StoreNotice> parse(Object? input) sync* {
    if (input is! List) return;
    for (final item in input.take(10)) {
      if (item case {
        'store': final String store,
        'kind': final String kind,
        'receivedAt': final String date,
      }) {
        final received = DateTime.tryParse(date);
        if (received == null ||
            !const ['play', 'apple', 'stripe'].contains(store) ||
            !const [
              'renewed',
              'grace',
              'failed',
              'expired',
              'refunded',
              'partial_refund',
              'refund_reversed',
            ].contains(kind)) {
          continue;
        }
        final name = store == 'play'
            ? 'Google Play'
            : store == 'stripe'
            ? 'Card'
            : 'App Store';
        final description = switch (kind) {
          'grace' => 'Payment failed · Check grace period',
          'failed' => 'Renewal payment failed',
          'expired' => 'Subscription expired',
          'renewed' => 'VPN renewed',
          'partial_refund' => 'Partial VPN refund',
          'refund_reversed' => 'VPN refund reversed',
          _ => 'VPN payment refunded',
        };
        yield StoreNotice('$name · $description', received);
      }
    }
  }
}

class WebTerm {
  const WebTerm(
    this.months,
    this.amount,
    this.discount, [
    this.currency = 'USD',
  ]);
  final int months, discount;
  final String amount, currency;

  static Iterable<WebTerm> parse(Object? items) sync* {
    if (items is! List) return;
    final seen = <int>{};
    for (final item in items) {
      if (item case {
        'months': final int months,
        'currency': final String currency,
        'amount': final String amount,
        'discountPercent': final int discount,
      }) {
        if (const {
              'USD',
              'EUR',
              'GBP',
              'CAD',
              'AUD',
              'PLN',
              'CHF',
              'NZD',
              'SEK',
              'NOK',
              'DKK',
            }.contains(currency) &&
            {1, 3, 12}.contains(months) &&
            discount >= 0 &&
            discount < 100 &&
            RegExp(r'^[0-9]{1,10}\.[0-9]{2}$').hasMatch(amount) &&
            amount != '0.00' &&
            seen.add(months)) {
          yield WebTerm(months, amount, discount, currency);
        }
      }
    }
  }

  String get priceLabel =>
      '${currency == 'USD' ? r'$' : ''}$amount $currency${discount > 0 ? ' · Save $discount%' : ''}';
  String get label =>
      '${months == 1 ? '1 month' : '$months months'} · $priceLabel';
}

class AccountPlan {
  AccountPlan.fromJson(Map<String, dynamic> data)
    : access = data['access'] is Map && data['access']['version'] == 1
          ? Map<String, dynamic>.from(data['access'])
          : const {},
      snapshot = data,
      window = FreeWindow.parse(data['free']),
      id = data['account'] as String?,
      expires = DateTime.tryParse(data['expires'] as String? ?? ''),
      billing = data['billing'] as String?,
      deviceProfile = data['deviceAccount'] == null
          ? null
          : DeviceProfile(data['deviceAccount']),
      notifications = StoreNotice.parse(data['notifications']).toList(),
      pushChannels = List<String>.from(data['pushChannels'] ?? const []),
      pushChannel = data['pushChannel'] as String?,
      storeProducts = data['storeProducts'],
      sharedDevices = List<String>.from(data['sharedDevices'] ?? const [])
          .where((id) => RegExp(r'^[a-f0-9]{64}$').hasMatch(id))
          .toList(),
      bitcoinOrigin = data['bitcoinOrigin'] as String?,
      bitcoinUsd = data['bitcoinUsd'] as String?,
      webTerms = WebTerm.parse(data['vpnPlans']).toList(),
      webCheckout = data['webCheckout'] == true,
      london = data['londonTest'] == true,
      portalOnly = data['portalOnly'] == true,
      limit = data['limit'] as int? ?? 3,
      registrationLimit = data['registrationLimit'] as int? ?? 10,
      actions = data['deviceActions'] == true,
      sources = List<String>.from(data['sources'] ?? const []),
      devices = (data['devices'] as List)
          .map((d) => AccountDevice.parse(d))
          .toList();
  final Map<String, dynamic> access;
  final Stopwatch _elapsed = Stopwatch()..start();
  DateTime estimatedNow(DateTime fallback) {
    final value = access['serverTime'];
    final server = value is String ? DateTime.tryParse(value) : null;
    return server?.add(_elapsed.elapsed) ?? fallback;
  }

  bool supports(String action) =>
      access['capabilities'] is List &&
      (access['capabilities'] as List).contains(action);
  bool get pendingCheckout => access['checkoutState'] == 'pending';
  late final commerce = CommercePolicy.read(snapshot);
  bool get canSubscribe =>
      commerce.subscriptions && access['canSubscribe'] != false;
  bool get storeCoverage => sources.any(
    (s) => const {'apple', 'apple_test', 'google', 'google_test'}.contains(s),
  );
  String? get paymentNotice {
    if ((access['recurringCount'] as int? ?? 0) > 1) {
      return 'Multiple subscriptions detected. Review your payment history and cancel the extra renewal with its provider.';
    }
    if (pendingCheckout) {
      return 'Checkout pending. Check payment status before trying again.';
    }
    if (access['renewal'] == 'grace') {
      return 'Payment needs attention. Check your subscription with the provider.';
    }
    if (access['checkoutState'] == 'renewal_pending') {
      return 'Your provider is processing the renewal. Your current access deadline still applies.';
    }
    if (access['checkoutState'] == 'failed' && billing == null) {
      return 'Your last checkout did not complete. Check payment history.';
    }
    return null;
  }

  final Map<String, dynamic> snapshot;
  final FreeWindow? window;
  final String? id, billing;
  final DeviceProfile? deviceProfile;
  AccountPlan bound(Map<String, dynamic> reply) => AccountPlan.fromJson({
    ...snapshot,
    'free': reply['free'],
    'access': reply['access'],
    if (reply['commerce'] != null) 'commerce': reply['commerce'],
    'expires': reply['access']['validUntil'],
    if (reply['sources'] != null) 'sources': reply['sources'],
    if (reply['devices'] != null) 'devices': reply['devices'],
    if (reply['limit'] != null) 'limit': reply['limit'],
  });
  bool get paymentIssue => billing == 'grace' || billing == 'past_due';
  String? get billingLabel => switch (billing) {
    'grace' => 'Payment failed. Update your card before access ends.',
    'past_due' => 'Payment overdue. Update your card to restore access.',
    'ending' => 'Automatic renewal is off.',
    'renewing' => 'Automatic renewal is on.',
    'scheduled' => 'Your card subscription is scheduled.',
    _ => null,
  };
  final List<StoreNotice> notifications;
  final List<String> pushChannels;
  final String? pushChannel;
  final Object? storeProducts;
  bool get shared => access['shared'] == true;
  final List<String> sharedDevices;
  final String? bitcoinOrigin, bitcoinUsd;
  final bool webCheckout;
  final List<WebTerm> webTerms;
  bool get free =>
      window?.state == 'active' ||
      (sources.contains('trial') && access['paidCoverage'] != true);
  bool get eligible =>
      window?.state == 'ready' &&
      (window?.rewardUntil?.isAfter(estimatedNow(DateTime.now())) ?? true);
  bool get local => devices.any((d) => d.local);
  final DateTime? expires;
  final int limit, registrationLimit;
  final bool london, portalOnly, actions;
  final List<String> sources;
  final List<AccountDevice> devices;

  bool active(DateTime now) {
    // Ignore an inconsistent free preview while the account is refreshing.
    // A legacy trial or paid plan has its own authoritative expiry.
    final offer = window;
    if (offer != null && (offer.state != 'active' || offer.endsAt != expires)) {
      return false;
    }
    return expires?.isAfter(estimatedNow(now)) ?? false;
  }

  bool invalidatesProduct(AccountPlan? previous, DateTime now) =>
      !active(now) || !local || (previous != null && !previous.active(now));

  int reserved(DateTime now) =>
      devices.where((d) => d.reserved(estimatedNow(now))).length;
  ({String label, DateTime? end})? endedPeriod(DateTime now) {
    if (active(now) ||
        window != null ||
        paymentIssue ||
        paymentNotice != null ||
        billing == 'scheduled') {
      return null;
    }
    final history = access['lastPeriod'];
    final end =
        expires ??
        (history is Map && history['end'] is String
            ? DateTime.tryParse(history['end'])
            : null);
    if (end != null && end.isAfter(estimatedNow(now))) return null;
    final kind = expires != null
        ? null
        : history is Map
        ? history['kind']
        : null;
    final label = switch (kind) {
      'trial' => 'Free trial ended',
      'subscription' => 'Subscription expired',
      'prepaid' => 'Prepaid VPN access ended',
      _ when free => 'Free access ended',
      _ when storeCoverage => 'Subscription expired',
      _ when end != null => 'VPN access expired',
      _ => null,
    };
    return label == null ? null : (label: label, end: end);
  }

  String? reminder(DateTime now) {
    if (paymentNotice != null && access['checkoutState'] != 'failed') {
      return paymentNotice;
    }
    if (paymentIssue) return billingLabel;
    if (window != null) return null;
    if (endedPeriod(now) case final ended?) return ended.label;
    final remaining = expires?.difference(estimatedNow(now));
    if (remaining == null || remaining > const Duration(days: 7)) return null;
    if (remaining <= Duration.zero) return 'VPN access expired';
    if (storeCoverage && access['renewal'] != 'ending') return null;
    if (billing == 'renewing' || billing == 'scheduled') return null;
    if (free) {
      final action = canSubscribe ? ' · View plans' : '';
      if (remaining <= const Duration(hours: 24)) {
        return 'Under 24 hours free$action';
      }
      final days = (remaining.inMicroseconds / Duration.microsecondsPerDay)
          .ceil();
      return 'Free access · $days days left$action';
    }
    if (remaining <= const Duration(hours: 24)) {
      return 'VPN access expires within 24 hours';
    }
    return 'VPN access expires in ${(remaining.inMicroseconds / Duration.microsecondsPerDay).ceil()} days';
  }
}

String? signupPeriod(Map<String, dynamic> offer) {
  final free = offer['free'];
  if (offer['deviceFirst'] != true || free is! Map) return null;
  final minutes = free['firstMinutes'];
  return minutes is int && minutes >= 5 && minutes <= 1440
      ? freeDuration(minutes)
      : null;
}
