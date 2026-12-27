part of 'account.dart';

/// The operating system signs the challenge. Only the account API may
/// turn that proof into a credential. Neither operation needs the widget.
class DeviceBinding {
  const DeviceBinding({
    required this.challenge,
    required this.prove,
    required this.bind,
  });

  final Future<Map<String, dynamic>> Function() challenge;
  final Future<Map<String, String>?> Function(String) prove;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) bind;

  Future<Map<String, dynamic>?> request({
    required bool direct,
    required bool adaptive,
    required String? expectedDevice,
    required bool Function() sameSession,
    // Only an explicit free Connect supplies this check.
    bool Function()? connect,
  }) async {
    void checkSession() {
      if (!sameSession()) {
        throw const AccountFailure('Sign in again to finish setup.');
      }
    }

    checkSession();
    final response = await challenge();
    final watch = Stopwatch()..start();
    final nonce = response['challenge'] as String;
    final time = response['serverTime'];
    final anchor = time is String ? DateTime.tryParse(time) : null;
    checkSession();
    final signed = await prove(nonce);
    checkSession();
    if (signed == null) throw const AccountFailure('Device key unavailable.');
    if (expectedDevice != null) {
      final key = signed['device'];
      if (key == null ||
          sha256.convert(base64Decode(key)).toString() != expectedDevice) {
        throw const AccountFailure(
          'The registered device key is unavailable. Recover access using your account.',
          'missing_identity',
        );
      }
    }
    if (connect != null && !connect()) return null;
    final proof = Map<String, String>.of(signed)..remove('connect');
    if (direct) proof.remove('installed');
    final result = await bind({
      ...proof,
      if (direct) 'product': 'vpn',
      if (direct && adaptive) 'adaptive': true,
      'challenge': nonce,
      'label': Platform.operatingSystem,
      if (connect != null) 'connect': true,
    });
    if (!sameSession()) return null;
    final adjusted = accountForDelivery(result, anchor, watch.elapsed);
    if (adjusted['product'] case {'freeRemainingMs': 0}) {
      throw const AccountFailure('Free time ended. Refresh your account.');
    }
    return adjusted;
  }
}

/// An idle refresh must never replace a credential that native renewal has
/// already advanced. A live tunnel owns its own renewal.
Future<int?> installDirectCredential({
  required Object? product,
  required int? replacing,
  required bool Function() current,
  required Future<int?> Function() expiry,
  required Future<String?> Function() status,
  required Future<bool> Function(Map) install,
}) async {
  const failure = AccountFailure('Could not install the VPN credential.');
  if (product is! Map || product['expires'] is! int) {
    if (replacing != null) return null;
    throw failure;
  }
  final next = product['expires'] as int;
  if (!current()) return null;
  if (replacing != null) {
    if (next <= replacing || await expiry() != replacing || !current()) {
      return null;
    }
    final idle = const {
      'down',
      'installed',
      'disconnected',
    }.contains(await status());
    if (!idle || !current()) return null;
  }
  if (!await install(product)) throw failure;
  return current() ? next : null;
}
