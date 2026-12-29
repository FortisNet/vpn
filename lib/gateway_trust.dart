import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// An HTTPS response may deliver a replacement CA but cannot authorize one.
/// The operator signs the CA and the complete routing group together.
final class VerifiedGroup {
  VerifiedGroup._(this.ca, this.servers);
  final String ca;
  final Map<String, String> servers;
  static const _key = 'ye3AX3tPQ8LL4XZYB0USg1kb5m6ZUgkjJr4WEInipqw=';
  static const _floor = 1798512629;

  static Future<VerifiedGroup> verify(
    Object? data,
    int now,
    int highest,
  ) async {
    const bad = FormatException('Invalid gateway trust update');
    if (data is! Map || data['version'] != 1 || data['servers'] is! Map) {
      throw bad;
    }
    final revision = data['revision'],
        until = data['until'],
        ca = data['ca'],
        signature = data['signature'];
    if (revision is! int ||
        revision < _floor ||
        revision < highest ||
        revision > now + 300 ||
        until is! int ||
        until <= now ||
        until <= revision ||
        until - revision > 121 * 86400 ||
        ca is! String ||
        signature is! String) {
      throw bad;
    }
    final raw = data['servers'] as Map;
    if (raw.isEmpty ||
        raw.length > 2 ||
        raw.entries.any((e) => e.key is! String || e.value is! String)) {
      throw bad;
    }
    final servers = Map<String, String>.unmodifiable(raw);
    for (final cert in [ca, ...servers.values]) {
      if (cert.length < 128 ||
          cert.length > 8192 ||
          base64Encode(base64Decode(cert)) != cert) {
        throw bad;
      }
    }
    final message = [
      'fortisnet.io/gateway/v1',
      '$revision',
      '$until',
      ca,
      for (final ip in servers.keys.toList()..sort()) '$ip=${servers[ip]}',
    ].join('\n');
    final proof = Signature(
      base64Decode(signature),
      publicKey: SimplePublicKey(base64Decode(_key), type: KeyPairType.ed25519),
    );
    if (proof.bytes.length != 64 ||
        !await Ed25519().verify(utf8.encode(message), signature: proof)) {
      throw bad;
    }
    return VerifiedGroup._(ca, servers);
  }

  // Serialize overlapping Connect and refresh calls so a slower response
  // cannot lower the revision already accepted on this installation.
  static Future<void> _pending = Future.value();
  static Future<VerifiedGroup> accept(Object? data) {
    final result = _pending.then((_) async {
      const storage = FlutterSecureStorage();
      const key = 'fortis.gateway.revision.v1';
      final highest = int.parse(await storage.read(key: key) ?? '0');
      final group = await verify(
        data,
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
        highest,
      );
      final revision = (data as Map)['revision'] as int;
      if (revision > highest) await storage.write(key: key, value: '$revision');
      return group;
    });
    _pending = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}
