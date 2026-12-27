// Invoke the production calculation before handing a short fixture to Android.
// No credentials, addresses or device identifiers cross this test interface.
import 'dart:io';

import 'package:fortis_vpn/free_delivery.dart';

void main(List<String> args) {
  final start = DateTime.utc(2030);
  final end = start.add(Duration(seconds: int.parse(args[0])));
  final updated = accountForDelivery(
    {
      'access': {'serverTime': start.toIso8601String()},
      'free': {'state': 'active', 'endsAt': end.toIso8601String()},
      'product': {
        'freeUntil': end.millisecondsSinceEpoch ~/ 1000,
        'freeRemainingMs': end.difference(start).inMilliseconds,
      },
    },
    start,
    Duration(seconds: int.parse(args[1])),
  );
  stdout.writeln(updated['product']['freeRemainingMs']);
}
