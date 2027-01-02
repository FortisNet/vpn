// Explicit live smoke test. Uses the mobile parser and signature verification
// on a sanitized directory snapshot. Never enrolls or starts a free window.
import 'dart:convert';
import 'dart:io';

import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/gateway_trust.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'every expected exit has fresh evidence and its own signed pin',
    () async {
      const path = String.fromEnvironment('FLEET_SNAPSHOT');
      final expected = const String.fromEnvironment('FLEET_IPS').split(',');
      expect(path, isNotEmpty);
      expect(expected.first, isNotEmpty);
      String read(String name) => File('$path/$name').readAsStringSync();
      final directory = DirectorySnapshot.parse(read('directory-public.json'));
      expect(directory.nodes.map((n) => n.ip), unorderedEquals(expected));
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final initial = jsonDecode(read('${expected.first}.pin'));
      final primary = await VerifiedGroup.verify(initial, now, 0);
      expect(primary.servers.keys.single, expected.first);
      for (final ip in expected) {
        final node = directory.nodes.singleWhere((n) => n.ip == ip);
        expect(node.vpnReady, isTrue, reason: node.id);
        expect(node.age, lessThan(node.lifetime));
        final pin = jsonDecode(read('$ip.pin'));
        final group = await VerifiedGroup.verify(pin, now, initial['revision']);
        expect(group.servers.keys.single, ip);
        expect(group.ca, primary.ca);
        expect(pin['revision'], initial['revision']);
        if (ip == expected.first) expect(pin, initial);
      }
    },
  );
}
