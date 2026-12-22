import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fortis_vpn/account.dart';

import 'automatic_access_test.dart' show Access, identity;

// Run with --dart-define=FORTIS_GATEWAY_CA=fixture for the direct profile.
class IdleApi extends Access {
  int expires = 0;
  bool offline = false;
  @override
  Future<Object?> pins(String? preferred) async => {
    'version': 1,
    'servers': {'192.0.2.4': 'AQ=='},
  };
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'vpn/bind') {
      expect(body?['product'], 'vpn');
      binds++;
      if (offline) throw const AccountFailure('offline');
      return {
        'product': {
          'expires': expires,
          'profile': 'local-v1',
          'client': 'fixture',
          'id': 'fixture',
          'jwt': 'fixture',
        },
      };
    }
    return super.request(path, body);
  }
}

void main() {
  if (const String.fromEnvironment('FORTIS_GATEWAY_CA') != 'fixture') return;
  for (final scenario in [
    'idle',
    'live',
    'offline',
    'superseded',
    'capped',
    'revoked',
    'expired',
    'unreadable',
    'lost key',
  ]) {
    testWidgets('direct renewal $scenario', (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'test',
        'fortis.vpn.product.v1': 'active',
      });
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      var stored =
          now + (['expired', 'lost key'].contains(scenario) ? -10 : 210);
      final api = IdleApi()
        ..expires = (scenario == 'capped' ? stored : now + 3400)
        ..offline = scenario == 'offline';
      if (scenario == 'revoked') api.state = 'revoked';
      int installs = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      messenger.setMockMethodCallHandler(channel, (c) async {
        switch (c.method) {
          case 'productExpiry':
            if (scenario == 'unreadable') {
              throw PlatformException(code: 'product');
            }
            if (scenario == 'superseded' && api.binds > 0) stored = now + 3500;
            return stored;
          case 'status':
            return scenario == 'live' ? 'connected' : 'disconnected';
          case 'bundledIssuer':
            return 'fixture';
          case 'accountProof':
            return {
              'device': base64Encode(scenario == 'lost key' ? [3] : identity),
              'proof': 'signature',
            };
          case 'installProduct':
            stored = jsonDecode(c.arguments as String)['expires'];
            installs++;
            return 'ok';
          default:
            throw StateError(c.method);
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(AccountGate(client: api, child: const Text('VPN')));
      await t.pumpAndSettle();
      if (scenario == 'lost key') {
        final context = t.element(find.text('VPN'));
        expect(AccountGate.primaryAction(context), 'Recover access');
        expect(installs, 0);
        expect(api.binds, 0);
        await t.pumpWidget(const SizedBox.shrink());
        return;
      }
      if (scenario == 'unreadable') {
        final context = t.element(find.text('VPN'));
        expect(AccountGate.hasDirectAccess(context), isFalse);
        expect(AccountGate.primaryAction(context), isNull);
        AccountGate.showAccount(context);
        await t.pumpAndSettle();
        expect(find.textContaining('2099'), findsWidgets);
        expect(api.binds, 0);
        await t.pumpWidget(const SizedBox.shrink());
        return;
      }
      expect(installs, ['idle', 'expired'].contains(scenario) ? 1 : 0);
      expect(api.binds, ['live', 'revoked'].contains(scenario) ? 0 : 1);
      expect(
        AccountGate.hasDirectAccess(t.element(find.text('VPN'))),
        scenario != 'revoked',
      );
      if (scenario == 'offline') {
        api.offline = false;
        await t.pump(const Duration(minutes: 2));
        await t.pumpAndSettle();
        expect(installs, 1);
      }
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
