import 'dart:convert';
import 'dart:io';

/// Only these bounded, sanitized strings may enter the session log. Unknown
/// names can themselves contain identifiers. Never fall back to raw text.
abstract final class HttpPreview {
  static const masked = '[masked]';
  static const _pretty = JsonEncoder.withIndent('  ');
  static const _headers = {
    'authorization',
    'cookie',
    'set-cookie',
    'x-fortis-ip',
    'etag',
    'if-none-match',
    'location',
    'user-agent',
    'host',
    'x-fortis-app',
    'x-fortis-platform',
    'content-type',
    'accept',
    'accept-encoding',
    'content-encoding',
    'cache-control',
    'content-length',
    'retry-after',
    'transfer-encoding',
    'x-fortis-listing',
  };
  static const _values = {
    'application/json',
    'application/json; charset=utf-8',
    'text/plain',
    'text/html',
    'gzip',
    'br',
    'chunked',
    'no-cache, no-store',
    'no-store',
    'no-cache',
    'ios',
    'macos',
    'android',
    'linux',
    'windows',
  };

  static String headers(HttpHeaders headers, {required bool outgoing}) {
    final clean = <String, String>{};
    try {
      headers.forEach((name, values) {
        final key = name.toLowerCase();
        if (!_headers.contains(key)) {
          clean['other headers'] = masked;
          return;
        }
        final value = values.length == 1 ? values.single : '';
        if (value.isEmpty || value.length > 64) {
          clean[key] = masked;
          return;
        }
        final safe = switch (key) {
          'x-fortis-app' =>
            outgoing &&
                RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}\+\d{1,10}$')
                    .hasMatch(value),
          'x-fortis-platform' ||
          'content-type' ||
          'accept' ||
          'content-encoding' ||
          'accept-encoding' ||
          'cache-control' ||
          'transfer-encoding' => _values.contains(value),
          'content-length' ||
          'retry-after' ||
          'x-fortis-listing' => RegExp(r'^\d{1,9}$').hasMatch(value),
          _ => false,
        };
        clean[key] = safe ? value : masked;
      });
      return _pretty.convert(clean);
    } catch (_) {
      return 'Unavailable';
    }
  }

  // ExchangeLog sends only numeric presence masks from the Apple tunnel.
  static String? nativeBody(int bits) {
    if (bits == 0) return null;
    const keys = [
      'device',
      'proof',
      'challenge',
      'slot',
      'gateway',
      'standby',
      'nonce',
      'stamp',
      'id',
      'product',
      'ticket',
      'signature',
      'profile',
      'nodes',
      'other fields',
    ];
    return _pretty.convert({
      for (var i = 0; i < keys.length; i++)
        if (bits & (1 << i) != 0) keys[i]: masked,
    });
  }

  static String nativeHeaders(int bits, {required bool outgoing}) =>
      _pretty.convert({
        if (bits & (outgoing ? 1 : 8) != 0) 'content-type': 'application/json',
        if (outgoing && bits & 2 != 0) 'x-fortis-app': masked,
        if (outgoing && bits & 4 != 0) 'x-fortis-platform': masked,
      });

  static String text(String raw) {
    if (raw.isEmpty) return 'No body';
    if (raw.length > 65536) return 'Large body omitted';
    try {
      return body(jsonDecode(raw));
    } catch (_) {
      return 'Non-JSON body omitted';
    }
  }

  static String body(Object? value) {
    try {
      return _pretty.convert(_BodyPreview().read(value));
    } catch (_) {
      return 'Body omitted';
    }
  }
}

class _BodyPreview {
  int remaining = 48;
  static const _private = {
    'device',
    'deviceId',
    'binding',
    'proof',
    'challenge',
    'evidence',
    'session',
    'token',
    'accessToken',
    'refreshToken',
    'key',
    'publicKey',
    'secret',
    'password',
    'account',
    'email',
    'ip',
    'address',
    'name',
    'profile',
    'signature',
    'credential',
    'url',
    'message',
    'id',
    'receipt',
    'invitation',
    'code',
    'authorization',
    'lease',
    'certificate',
    'nonce',
    'gateway',
    'gateways',
    'user',
    'payment',
    'expiresAt',
    'nextAt',
    'endsAt',
    'country',
    'city',
    'host',
    'pins',
    'ticket',
  };
  static const _enums = {
    'platform': {'android', 'ios', 'macos'},
    'service': {'vpn'},
    'attestation': {'local', 'signed', 'attested'},
    'status': {'current', 'recommended', 'required', 'ok'},
    'destination': {'website', 'store'},
    'state': {'waiting', 'ready', 'active', 'unavailable'},
    'error': {
      'free_busy',
      'free_waiting',
      'update_required',
      'already_linked',
      'attestation_required',
      'gateway_full',
      'gateway_busy',
      'invalid_challenge',
      'invalid_proof',
      'issuer_unavailable',
      'unavailable',
      'device_limit',
    },
  };

  Object read(Object? input, [int depth = 0]) {
    if (depth > 4 || remaining <= 0) return '[omitted]';
    if (input is List) {
      return [
        for (final item in input.take(3)) read(item, depth + 1),
        if (input.length > 3) '[omitted]',
      ];
    }
    if (input is! Map) return HttpPreview.masked;
    final out = <String, Object>{};
    for (final entry in input.entries) {
      if (--remaining < 0) {
        out['…'] = '[omitted]';
        break;
      }
      final key = entry.key;
      final v = entry.value;
      if (key is! String || key.length > 32) {
        out['other fields'] = HttpPreview.masked;
      } else if (_private.contains(key)) {
        out[key] = HttpPreview.masked;
      } else if (_enums.containsKey(key)) {
        out[key] = v is String && v.length <= 32 && _enums[key]!.contains(v)
            ? v
            : HttpPreview.masked;
      } else if (const {
        'deviceFirst',
        'connect',
        'adaptive',
        'accepted',
        'enabled',
        'ready',
        'available',
        'draining',
      }.contains(key)) {
        out[key] = v is bool ? v : HttpPreview.masked;
      } else if (const {
        'firstMinutes',
        'minutes',
        'everyMinutes',
        'standardMinutes',
      }.contains(key)) {
        out[key] = v is int && v >= 0 && v <= 10080 ? v : HttpPreview.masked;
      } else if (const {
        'free',
        'product',
        'nodes',
        'countries',
        'data',
        'results',
        'policy',
        'offer',
        'statistics',
      }.contains(key)) {
        out[key] = read(v, depth + 1);
      } else {
        out['other fields'] = HttpPreview.masked;
      }
    }
    return out;
  }
}
