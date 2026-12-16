import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/enrollment.dart';

void main() {
  test('Mac activation uses only the bundled issuer and rejects conflicting configuration', () {
    expect(macEnrollmentIssuer('bundled', configured: ''), 'bundled');
    expect(macEnrollmentIssuer('bundled', configured: 'bundled'), 'bundled');
    expect(macEnrollmentIssuer('bundled', configured: 'different'), isNull);
    expect(macEnrollmentIssuer(null, configured: 'different'), isNull);
    expect(macEnrollmentIssuer('', configured: ''), isNull);
  });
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
