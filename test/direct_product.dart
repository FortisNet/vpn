import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';

/// Whether the app under test uses direct product credentials, as releases do.
/// Run with --dart-define=FORTIS_GATEWAY_CA=fixture to select them.
final directProduct =
    (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
    const bool.fromEnvironment(
      'FORTIS_DIRECT_PRODUCT',
      defaultValue: bool.hasEnvironment('FORTIS_GATEWAY_CA'),
    );

final bindingProof = base64Encode(List.filled(576, 2));

/// An existing SQIsign binding for [device]. Creating one needs the native
/// library and an isolate, which cannot finish on a widget test's fake clock.
Map<String, String> savedBinding(String device) => {
  if (directProduct)
    'fortis.vpn.hybrid.v1': jsonEncode({
      'device': device,
      'identity': base64Encode(List.filled(718, 3)),
      'proof': bindingProof,
    }),
};

/// Answers the requests that only a direct build makes. The app can send them
/// from a lifecycle callback during a pump, where only expectSync is allowed.
mixin DirectGateway on AccountClient {
  @override
  Future<Object?> pins(String? preferred) async {
    expectSync(directProduct, isTrue);
    return {
      'version': 1,
      'servers': {preferred ?? '192.0.2.4': 'AQ=='},
    };
  }

  /// The `vpn/bind` answer. Only a direct build may ask for a credential.
  Map<String, dynamic> bound(Map<String, dynamic>? body) {
    if (body?['product'] == null) return {};
    expectSync(directProduct, isTrue);
    expectSync(body!['product'], 'vpn');
    expectSync(body.containsKey('installed'), isFalse);
    return {
      'product': {
        'expires': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3400,
        'profile': 'local-v1',
        'client': 'fixture',
        'id': 'fixture',
        'jwt': 'fixture',
      },
    };
  }
}

/// The native credential store of a direct build.
class ProductStore {
  ProductStore({this.reply = 'ok'});
  final String reply;
  int installs = 0;
  int _expires = 0;

  Object? call(MethodCall call) {
    if (!directProduct) throw StateError(call.method);
    switch (call.method) {
      case 'productExpiry':
        return _expires;
      case 'status':
        return 'disconnected';
      case 'installProduct':
        final profile = jsonDecode(call.arguments as String) as Map;
        expectSync(profile['jwt'], 'fixture');
        expectSync(profile['ca'], const String.fromEnvironment('FORTIS_GATEWAY_CA'));
        if (reply == 'ok') {
          installs++;
          _expires = profile['expires'] as int;
        }
        return reply;
      default:
        throw StateError(call.method);
    }
  }
}
