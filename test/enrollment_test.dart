import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/enrollment.dart';

void main() {
  test('only a configured build can request automatic enrollment', () {
    expect(enrollmentRequest(' ', issuer: ''), '');
    expect(enrollmentRequest('', issuer: 'trusted'), {'issuer': 'trusted'});
    expect(enrollmentRequest(' invite ', issuer: 'trusted'), 'invite');
    expect(
      enrollmentRequest('{"issuer":"external"}', issuer: ''),
      isA<String>(),
    );
  });
}
