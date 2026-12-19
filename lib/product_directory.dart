import 'dart:convert';
import 'dart:io';

// The web catalogue can select endpoints, never the trust anchor.
bool _ipv4(String value) {
  final ip = InternetAddress.tryParse(value);
  return ip != null &&
      ip.type == InternetAddressType.IPv4 &&
      ip.address == value &&
      !ip.isLoopback &&
      !ip.isLinkLocal &&
      !ip.isMulticast &&
      ip.rawAddress.first != 0;
}

Map<String, dynamic> localProfile(
  Map product,
  Object? record,
  String pinnedCa,
  String? preferred,
) {
  if (product['profile'] != 'local-v1' ||
      pinnedCa.isEmpty ||
      record is! Map ||
      record['version'] != 1 ||
      record['servers'] is! Map) {
    throw const FormatException('Missing gateway trust or invalid profile');
  }
  final servers = Map<String, dynamic>.from(record['servers']);
  if (servers.isEmpty ||
      servers.length > 2 ||
      (preferred != null && !servers.containsKey(preferred)) ||
      servers.entries.any(
        (e) =>
            !_ipv4(e.key) ||
            e.value is! String ||
            e.value.length > 8192 ||
            base64Decode(e.value).isEmpty,
      )) {
    throw const FormatException('Invalid gateway group');
  }
  return {
    for (final key in ['id', 'jwt', 'expires', 'client']) key: product[key],
    'ca': pinnedCa,
    'servers': servers,
    'slot': 29,
  };
}

Future<Object?> gatewayGroup(String? preferred) async {
  if (preferred != null && !_ipv4(preferred)) {
    throw const FormatException('Invalid gateway');
  }
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  Future<Object?> fetch() async {
    final uri = Uri.https(
      'vpn.fortisnet.io',
      '/v1/pins/${preferred ?? 'default'}.json',
    );
    final req = await http.getUrl(uri);
    req.followRedirects = false;
    final response = await req.close();
    if (response.statusCode != 200) {
      throw const HttpException('Gateway pins unavailable');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 20000) {
        throw const FormatException('Oversized group');
      }
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }

  try {
    return await fetch().timeout(const Duration(seconds: 8));
  } finally {
    http.close(force: true);
  }
}
