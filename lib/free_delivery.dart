/// Both replies use the database clock. The stopwatch starts only AFTER
/// the challenge arrives. Challenge time plus elapsed is therefore a lower
/// bound on server time. Never subtract the whole round trip from the grant.
/// Example: 3 s signing, 2 s on the wire. A 900 s grant sampled after
/// signing has 898 s left, not 895 s. The gateway still enforces the JWT.
Map<String, dynamic> accountForDelivery(
  Map<String, dynamic> reply,
  DateTime? challengeTime,
  Duration elapsed,
) {
  final product = reply['product'],
      free = reply['free'],
      access = reply['access'];
  if (challengeTime == null ||
      elapsed.isNegative ||
      elapsed > const Duration(minutes: 2) ||
      product is! Map ||
      free is! Map ||
      free['state'] != 'active' ||
      access is! Map ||
      product['freeRemainingMs'] is! int ||
      product['freeUntil'] is! int ||
      free['endsAt'] is! String ||
      access['serverTime'] is! String) {
    return reply;
  }
  final end = DateTime.tryParse(free['endsAt']);
  final left = product['freeRemainingMs'] as int;
  if (end == null ||
      end.millisecondsSinceEpoch != product['freeUntil'] * 1000 ||
      left < 0 ||
      left > 86400000) {
    return reply;
  }
  final bound = challengeTime.millisecondsSinceEpoch;
  final sampled = end.millisecondsSinceEpoch - left;
  // Do not trust inconsistent samples. Keep a small margin for rounding
  // and oscillator drift over the two-minute challenge lifetime.
  if (bound > sampled ||
      DateTime.tryParse(access['serverTime'])?.millisecondsSinceEpoch !=
          sampled) {
    return reply;
  }
  final lower = bound + elapsed.inMilliseconds - 50;
  if (lower <= sampled) return reply;
  final adjusted = (end.millisecondsSinceEpoch - lower).clamp(0, left);
  return {
    ...reply,
    'product': {
      ...product,
      'freeRemainingMs': adjusted,
      if (product['serverEpoch'] is int) 'serverEpoch': lower ~/ 1000,
    },
    'access': {
      ...access,
      'serverTime': DateTime.fromMillisecondsSinceEpoch(
        lower,
        isUtc: true,
      ).toIso8601String(),
    },
  };
}
