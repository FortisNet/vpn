import 'dart:convert';
import 'dart:math';

typedef DeviceRequest = Future<Map<String, dynamic>> Function(
  String path,
  Map<String, dynamic> body,
);

// Only public material crosses this boundary. Native accountProof can also
// return an installed profile, which must never be forwarded to registration.
Future<String> registerInstallation({
  required String platform,
  required DeviceRequest request,
  required Future<Map<String, String>?> Function(String) sign,
  required Future<String> Function(String) bind,
  required Future<String?> Function(String) attest,
}) async {
  final random = Random.secure();
  final probe = base64Url
      .encode(List.generate(32, (_) => random.nextInt(256)))
      .replaceAll('=', '');
  final device = (await sign(probe))?['device'];
  if (device == null || device.length != 124) {
    throw const FormatException('Missing device identity');
  }
  final binding = await bind(device);
  final begin = await request('vpn/device/begin', {
    'platform': platform,
    'device': device,
    'binding': binding,
  });
  final challenge = begin['challenge'];
  if (challenge is! String ||
      !RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(challenge)) {
    throw const FormatException('Invalid challenge');
  }
  final signed = await sign(challenge);
  if (signed?['device'] != device || signed?['proof'] == null) {
    throw const FormatException('Device identity changed');
  }
  final evidence = switch (begin['attestation']) {
    'attested' => await attest(challenge),
    'local' => null,
    _ => throw const FormatException('Unknown verification policy'),
  };
  if (begin['attestation'] == 'attested' &&
      (evidence == null || evidence.isEmpty)) {
    throw const FormatException('Device integrity unavailable');
  }
  final result = await request('vpn/device/finish', {
    'device': device,
    if (begin['deferSetup'] == true) 'deferSetup': true,
    'proof': signed!['proof'],
    'challenge': challenge,
    'binding': binding,
    'evidence': ?evidence,
  });
  final session = result['session'];
  if (result['service'] != 'vpn' ||
      session is! String ||
      !RegExp(r'^[a-zA-Z0-9_-]{43}$').hasMatch(session)) {
    throw const FormatException('Invalid VPN session');
  }
  return session;
}

class DeviceProfile {
  DeviceProfile(Map<String, dynamic> data)
    : recoveryReady = data['recoveryReady'] == true,
      platform = data['platform'] as String,
      assurance = data['assurance'] as String,
      registered = DateTime.parse(data['registeredAt'] as String),
      hours = data['hours'] as int?,
      attempts = data['attempts'] as int?,
      setupUntil = DateTime.tryParse(data['setupUntil'] ?? ''),
      startedAt = DateTime.tryParse(data['startedAt'] ?? ''),
      trialUntil = DateTime.tryParse(data['trialUntil'] ?? '');
  final bool recoveryReady;
  final String platform, assurance;
  final DateTime registered;
  final DateTime? setupUntil, startedAt, trialUntil;
  final int? hours, attempts;
  String timeLeft(DateTime now) {
    if (hours == null) return 'No device trial';
    if (trialUntil == null) return 'Trial has not started';
    final left = trialUntil!.difference(now);
    if (left <= Duration.zero) return 'Trial ended';
    if (left.inMinutes < 1) return 'Less than a minute left';
    return '${left.inHours}h ${left.inMinutes % 60}m left';
  }
}
