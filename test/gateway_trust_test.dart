import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/gateway_trust.dart';
import 'package:fortis_vpn/product_directory.dart';

void main() {
  final data = jsonDecode(
    File('test/fixtures/london-trust.json').readAsStringSync(),
  ) as Map;
  final revision = data['revision'] as int;
  test(
    'signed renewal installs both exact pins with the approved CA',
    () async {
      final group = await VerifiedGroup.verify(data, revision, revision);
      final profile = localProfile(
        {'profile': 'local-v1'},
        group,
        'old',
        '138.68.172.190',
      );
      expect(profile['ca'], data['ca']);
      expect(profile['servers'], data['servers']);
    },
  );
  test('reject stale, future and replayed catalogues', () async {
    for (final (now, min) in [
      (data['until'] as int, 0),
      (revision - 301, 0),
      (revision, revision + 1),
    ]) {
      await expectLater(
        VerifiedGroup.verify(data, now, min),
        throwsFormatException,
      );
    }
  });
  test('every field is authenticated', () async {
    for (final update in [
      {'version': 2},
      {'signature': ''},
      {'ca': data['servers'].values.first},
      {
        'servers': {'138.68.172.190': data['ca']},
      },
      {'revision': revision + 1},
      {'until': data['until'] - 1},
    ]) {
      await expectLater(
        VerifiedGroup.verify({...data, ...update}, revision, 0),
        throwsFormatException,
      );
    }
  });
}
