import 'dart:convert';
import 'dart:io';

import 'diagnostics.dart';
import 'Service/app_release.dart';
import 'gateway_trust.dart';
import 'Service/directory.dart';
import 'Service/node_load.dart';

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
  if (record is VerifiedGroup && pinnedCa.isNotEmpty) {
    pinnedCa = record.ca;
    record = {'version': 1, 'servers': record.servers};
  }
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
  // A receipt can prioritize only known pins. Keep the complete group
  // for standby admission after a delayed publication or rolling restart.
  final routes = product['gateways'];
  if (product.containsKey('gateways') &&
      (routes is! List ||
          routes.isEmpty ||
          routes.length > servers.length ||
          routes.toSet().length != routes.length ||
          routes.any((ip) => ip is! String || !servers.containsKey(ip)))) {
    throw const FormatException('Invalid confirmed gateways');
  }
  return {
    'gateways': ?routes,
    for (final key in ['id', 'jwt', 'expires', 'client']) key: product[key],
    if (product['serverEpoch'] is int) 'serverEpoch': product['serverEpoch'],
    if (product['freeUntil'] is int) 'freeUntil': product['freeUntil'],
    if (product['freeUntil'] is int && product['freeRemainingMs'] is int)
      'freeRemainingMs': product['freeRemainingMs'],
    'ca': pinnedCa,
    'servers': servers,
    'slot': 29,
  };
}

Future<Object?> gatewayGroup(String? preferred) async {
  // Background profile repairs may have no explicit user selection.
  // Resolve one address before fetching pins and bind that same address.
  preferred ??= leastBusy((await fetchDirectory()).nodes)?.ip;
  if (preferred == null) throw const HttpException('No ready gateway');
  final address = preferred;
  if (!_ipv4(address)) {
    throw const FormatException('Invalid gateway');
  }
  final trace = diagnostics.pins();
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  Future<Object?> fetch() async {
    final uri = Uri.https('vpn.fortisnet.io', '/v1/pins/$address.json');
    final req = await http.getUrl(uri);
    req.prepareFortisRequest();
    trace.sending(req);
    final response = await req.close();
    trace.responding(response);
    if (response.statusCode != 200) {
      throw const HttpException('Gateway pins unavailable');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 20000) {
        throw const FormatException('Oversized group');
      }
      bytes.addAll(chunk);
      trace.received = bytes.length;
    }
    trace.responseRead();
    final decoded = jsonDecode(utf8.decode(bytes));
    trace.responseJson(decoded);
    return decoded;
  }

  try {
    final value = await fetch().timeout(const Duration(seconds: 8));
    // Reject the wrong regional file before binding can start a free window.
    if ((value is! Map ||
        value['servers'] is! Map ||
        !(value['servers'] as Map).containsKey(preferred))) {
      throw const FormatException('Wrong gateway group');
    }
    final trusted = await VerifiedGroup.accept(value);
    trace.success();
    return trusted;
  } catch (error) {
    trace.failure(error);
    rethrow;
  } finally {
    http.close(force: true);
  }
}
