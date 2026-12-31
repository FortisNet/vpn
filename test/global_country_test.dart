import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/node_load.dart';
import 'package:fortis_vpn/server_search.dart';

void main() {
  test(
    'a directory-only country has the same name in search and on the globe',
    () {
      const india = RegisteredNode(
        'test',
        'Bengaluru, IN',
        '192.0.2.1',
        0,
        true,
        false,
        1,
        false,
        5,
        1,
        false,
        0,
        0,
        false,
        (latitude: 12.97, longitude: 77.59),
      );
      expect(india.country, 'India');
      expect(countryFlag(india.country), '🇮🇳');
      expect(directoryMarker(india)?.countryCode, 'IN');
      for (final q in ['India', 'IN', 'bengaluru india']) {
        expect(ServerSearch(q, hideIp: true).matches(india), isTrue);
      }
    },
  );
}
