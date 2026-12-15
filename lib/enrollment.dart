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
