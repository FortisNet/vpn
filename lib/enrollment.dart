// Public P-256 SPKI from the private issuer, supplied by the app builder.
const enrollmentIssuer = String.fromEnvironment('FORTISWIRE_ISSUER_SPKI');
const enrollmentHint = enrollmentIssuer == ''
    ? 'Use a private app invitation from your operator.'
    : 'Leave the invitation blank to enroll automatically, or enter a private invitation.';

Object enrollmentRequest(String input, {String issuer = enrollmentIssuer}) {
  final invitation = input.trim();
  if (invitation.isNotEmpty || issuer.isEmpty) return invitation;
  return {'issuer': issuer};
}

/// macOS also checks this pin when connecting. A Dart value alone cannot
/// replace a missing or different key in the signed application bundle.
String? macEnrollmentIssuer(
  String? bundled, {
  String configured = enrollmentIssuer,
}) {
  if (bundled == null || bundled.isEmpty) return null;
  if (configured.isNotEmpty && configured != bundled) return null;
  return bundled;
}
