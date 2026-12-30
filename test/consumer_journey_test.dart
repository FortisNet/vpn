import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/ios_vpn.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:material_ui/material_ui.dart';

import 'automatic_access_test.dart' show identity;
import 'direct_product.dart';
import 'manual_setup.dart';

class _Account extends AccountClient with DirectGateway {
  bool approved = false, registered = false;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    return switch (path) {
      'pair' => {'code': '123456ABCDEF', 'secret': 'test'},
      'auth/delegate/request' => {
        'code': '123456ABCDEF',
        'secret': 's' * 43,
        'service': 'vpn',
      },
      'vpn/challenge' => {'challenge': 'c' * 43},
      'vpn/bind' => _register(body),
      'redeem' =>
        approved ? {'service': 'vpn', 'session': 'local'} : {'pending': true},
      'vpn' => {
        'expires': '2099-01-01T00:00:00Z',
        'devices': [
          if (registered)
            {
              'digest': sha256.convert(identity).toString(),
              'label': 'Test',
              'thisDevice': true,
            },
        ],
      },
      _ => throw StateError(path),
    };
  }

  Map<String, dynamic> _register(Map<String, dynamic>? body) {
    registered = true;
    return bound(body);
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  for (final valid in [true, false]) {
    testWidgets(
      'restoring a pending approval requires a valid deadline ($valid)',
      (t) async {
        const key = 'fortis.vpn.pending-login.v1';
        FlutterSecureStorage.setMockInitialValues({
          key: jsonEncode({
            'code': '123456ABCDEF',
            'secret': 'a' * 43,
            'qr': false,
            'until': DateTime.now()
                .add(Duration(minutes: valid ? 3 : -1))
                .millisecondsSinceEpoch,
          }),
        });
        final client = _Account();
        await t.pumpWidget(
          AccountGate(
            client: client,
            directDistribution: true,
            child: const SizedBox(),
          ),
        );
        await t.pumpAndSettle();
        expect(client.session, isNull);
        await t.tap(find.byTooltip('My Account'));
        await t.pumpAndSettle();
        expect(
          find.text('Cancel sign-in'),
          valid ? findsOneWidget : findsNothing,
        );
        if (valid) {
          await t.ensureVisible(find.text('Cancel sign-in'));
          await t.pumpAndSettle();
          await t.tap(find.text('Cancel sign-in'));
          await t.pumpAndSettle();
        }
        expect(await const FlutterSecureStorage().read(key: key), isNull);
      },
    );
  }
  testWidgets(
    'account shell observes iOS without a tap and rechecks on resume',
    (t) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('fortiswire/ios');
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return 'disconnected';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        AccountGate(
          client: _Account(),
          directDistribution: true,
          child: const IosVpnApp(),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(MaterialApp), findsOneWidget);
      expect(find.byTooltip('Settings'), findsOneWidget);
      // A tunnel that is down is explained by a read-only protection query.
      expect(calls, ['status', 'protection']);
      expect(find.text('Check iOS VPN status'), findsNothing);
      final id = find.text('Show device ID for revocation');
      expect(id, findsNothing);
      expect(find.text('Manual device setup'), findsNothing);
      expect(find.byType(NetworkGlobe), findsNothing);
      await t.tap(find.text('Not signed in'));
      await t.pumpAndSettle();
      expect(find.text('Sign in to FortisNet?'), findsOneWidget);
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Settings'));
      await t.pumpAndSettle();
      await t.tap(find.text('Statistics'));
      await t.pumpAndSettle();
      expect(find.byType(NetworkGlobe), findsOneWidget);
      expect(find.text('The network'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.byType(NetworkGlobe), findsNothing);
      await t.tap(find.byTooltip('Settings'));
      await t.pumpAndSettle();
      expect(find.text('Manual device setup'), findsNothing);
      expect(find.text('Advanced'), findsNothing);
      expect(t.getCenter(find.text('Logs')).dy,
          greaterThan(t.getCenter(find.text('Statistics')).dy));
      await t.tapAt(const Offset(2, 2));
      await t.pumpAndSettle();
      await openManualSetup(t);
      expect(id, findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(calls, ['status', 'protection', 'status', 'protection']);
      expect(find.text('Protected'), findsNothing);
    },
  );
  for (final close in [false, true]) {
    testWidgets(
      'selected city survives browser approval and connects exactly once, close=$close',
      (t) async {
        final device = base64Encode(identity);
        FlutterSecureStorage.setMockInitialValues(savedBinding(device));
        final product = ProductStore();
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => switch (call.method) {
            'bundledIssuer' => 'fixture',
            'accountProof' => {'device': device, 'proof': 'fixture'},
            _ => product.call(call),
          },
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final client = _Account();
        final targets = <String>[];
        await t.pumpWidget(
          AccountGate(
            client: client,
            directDistribution: true,
            child: SingleChildScrollView(
              child: ServerAtlas(
                phone: TabletVpn(
                  connect: targets.add,
                  disconnect: () {},
                  active: false,
                  busy: false,
                ),
                fetch: () async => const DirectorySnapshot('192.0.2.7', [
                  RegisteredNode(
                    'uk',
                    'London, UK',
                    '192.0.2.10',
                    0,
                    true,
                    false,
                    2,
                  ),
                  RegisteredNode(
                    'jp',
                    'Tokyo, Japan',
                    '192.0.2.11',
                    0,
                    true,
                    false,
                    50,
                  ),
                ]),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final globe = t.widget<NetworkGlobe>(find.byType(NetworkGlobe));
        globe.onSelect(globe.nodes.last);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('statistics-grip')), findsOneWidget);
        await t.tap(find.text('Show in servers'));
        await t.pumpAndSettle();
        await t.tap(find.text('Connect to Tokyo'));
        await t.pumpAndSettle();
        await t.tap(find.text('Sign in'));
        await t.pumpAndSettle();
        expect(targets, isEmpty);
        await t.pump(const Duration(seconds: 5));
        await t.pumpAndSettle();
        expect(targets, isEmpty);
        if (close) {
          await t.tap(find.byType(BackButton));
          await t.pumpAndSettle();
        }
        client.approved = true;
        await t.pump(const Duration(seconds: 5));
        await t.pumpAndSettle();
        expect(client.session, 'local');
        expect(targets, ['192.0.2.11']);
        expect(product.installs, directProduct ? 1 : 0);
        await t.pump(const Duration(seconds: 10));
        expect(targets, hasLength(1));
      },
    );
  }
}
