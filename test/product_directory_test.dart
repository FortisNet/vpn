import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/product_directory.dart';

void main() {
  const proof = {'profile': 'local-v1', 'slot': 32, 'ca': 'bad', 'servers': {}};
  const pair = {
    'version': 1,
    'servers': {'1.1.1.1': 'YQ==', '8.8.8.8': 'Yg=='},
  };
  test('only local routing and the pinned CA reach native code', () {
    final saved = localProfile(proof, pair, 'root', '8.8.8.8');
    expect(saved['slot'], 29);
    expect(saved['ca'], 'root');
    expect(saved['servers'], pair['servers']);
  });
  test('receipts prioritize routes without adding or deleting pins', () {
    Map profile(Object? value) =>
        localProfile({...proof, 'gateways': value}, pair, 'root', '8.8.8.8');
    final result = profile(['1.1.1.1']);
    expect(result['servers'], pair['servers']);
    expect(result['gateways'], ['1.1.1.1']);
    for (final value in [
      null,
      [],
      [1],
      ['2.2.2.2'],
      ['1.1.1.1', '1.1.1.1'],
      '8.8.8.8',
    ]) {
      expect(() => profile(value), throwsFormatException);
    }
  });
  test('only recurring credentials carry the server countdown', () {
    final free = localProfile(
      {...proof, 'freeUntil': 120, 'freeRemainingMs': 4099},
      pair,
      'root',
      null,
    );
    expect(free['freeUntil'], 120);
    expect(free['freeRemainingMs'], 4099);
    final paid = localProfile(
      {...proof, 'freeRemainingMs': 4099},
      pair,
      'root',
      null,
    );
    expect(paid.containsKey('freeRemainingMs'), isFalse);
  });
  test('reject absent trust, wrong group and old profiles', () {
    expect(() => localProfile(proof, pair, '', null), throwsFormatException);
    expect(
      () => localProfile(proof, pair, 'root', '9.9.9.9'),
      throwsFormatException,
    );
    expect(() => localProfile({}, pair, 'root', null), throwsFormatException);
    expect(
      () => localProfile(
        proof,
        {
          'version': 1,
          'servers': {'localhost': 'AA=='},
        },
        'root',
        null,
      ),
      throwsFormatException,
    );
  });
}
