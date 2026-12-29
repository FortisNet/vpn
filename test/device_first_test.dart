import 'dart:io';

import 'package:fortis_vpn/guest_recovery.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/device_registration.dart';
import 'package:material_ui/material_ui.dart';

import 'direct_product.dart';

class DeviceAccount extends AccountClient {
  bool listLocal = true;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path != 'vpn') throw StateError(path);
    return {
      'account': '304cd155-d8de-44ea-90d1-f097ad232b04',
      'sources': ['trial'],
      'expires': '2035-04-04T12:00:00Z',
      'devices': [
        if (listLocal) {'digest': 'a' * 64, 'label': 'iPhone', 'thisDevice': true},
      ],
      'deviceAccount': <String, dynamic>{
        'platform': 'ios',
        'assurance': 'local',
        'registeredAt': '2035-04-01T11:59:00Z',
      },
    };
  }
}

class LinkAccount extends DeviceAccount {
  static const target = 'a671f387-3fc7-4e0b-b610-39e2450402e0';
  int redeems = 0;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'auth/delegate/request') {
      expect(body?['binding'], directProduct ? bindingProof : null);
      return {'code': 'ABCDEF123456', 'secret': 's' * 43, 'service': 'vpn'};
    }
    if (path == 'vpn/device/link') {
      return {'target': target, 'challenge': 'c' * 43};
    }
    if (path == 'redeem') {
      expect(body?['linkSignature'], 'proof-${'c' * 43}');
      expect(body?['signature'], 'proof-${'s' * 43}');
      redeems++;
      return {'service': 'vpn', 'session': 'new-session'};
    }
    final result = await super.request(path, body);
    if (session == 'new-session') {
      result.remove('deviceAccount');
      result['account'] = target;
      result['registrationLimit'] = 3;
      (result['devices'] as List).add({
        'digest': 'b' * 64,
        'label': 'Laptop',
        'thisDevice': false,
      });
    }
    return result;
  }
}

class RecoveryAccount extends DeviceAccount {
  final code = '${'a' * 37}T3sT_z';
  int confirmations = 0;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'vpn/device/backup-challenge') return {'challenge': 'c' * 43};
    if (path == 'vpn/device/backup') {
      expect(body?['proof'], 'proof-${'c' * 43}');
      expect(body?['stage'], true);
      return {'code': code, 'staged': true};
    }
    if (path == 'vpn/device/backup-confirm') {
      expect(body, {'code': code});
      confirmations++;
      if (confirmations == 1) {
        throw const SocketException('Lost acknowledgement');
      }
      return {'recoveryReady': true};
    }
    final plan = await super.request(path, body);
    plan['deviceAccount']['recoveryReady'] = confirmations > 0;
    return plan;
  }
}

void main() {
  for (final listed in [true, false]) {
    testWidgets('guest sees one local device when listed is $listed', (t) async {
      FlutterSecureStorage.setMockInitialValues({'fortis.vpn.session.v1': 'guest'});
      await t.pumpWidget(AccountGate(
        client: DeviceAccount()..listLocal = listed,
        child: const Text('Home'),
      ));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('My VPN'));
      await t.pumpAndSettle();
      expect(find.textContaining('Replacing a device?'), findsNothing);
      await t.tap(find.text('Devices'));
      await t.pumpAndSettle();
      expect(find.text('This device'), findsOneWidget);
      expect(find.text('No Devices'), findsNothing);
      expect(find.textContaining(' · Fortis VPN'), listed ? findsNothing : findsOneWidget);
      expect(find.text('Advanced · Registration details'), findsOneWidget);
    });
  }

  testWidgets('expired activation cannot loop on the same recovery code', (
    tester,
  ) async {
    final code = 'a' * 43;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GuestRecoveryDialog(
            code: code,
            activate: () async => throw const RecoveryRejected('Code expired'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('I saved it'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
    await tester.tap(find.text('Activate code'));
    await tester.pumpAndSettle();
    expect(find.text('Create a new code'), findsOneWidget);
    expect(find.text('Activate code'), findsNothing);
  });
  testWidgets(
    'guest recovery keeps the old code until the saved copy is checked',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'guest',
      });
      final api = RecoveryAccount();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          'device': 'd' * 124,
          'proof': 'proof-${call.arguments}',
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        AccountGate(
          client: api,
          confirmOwner: (_) async => true,
          directDistribution: true,
          child: const Text('Globe'),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        final item = find.text(text).first;
        await tester.ensureVisible(item);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(item);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await tester.tap(find.byTooltip('My VPN'));
      await tester.pumpAndSettle();
      await tap('Create recovery code');
      await tap('Cancel');
      expect(api.confirmations, 0);
      await tap('Create recovery code');
      await tap('I saved it');
      expect(find.text(api.code), findsNothing);
      await tester.enterText(find.byType(TextField).last, 'T3st_z');
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Activate code'),
            )
            .onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField).last, api.code);
      await tester.pump();
      await tap('Activate code');
      // The profile page stays busy while the modal owns the operation.
      await tester.pump(const Duration(milliseconds: 200));
      expect(api.confirmations, 1);
      expect(find.textContaining('Activation unconfirmed'), findsOneWidget);
      await tap('Retry activation');
      await tester.pumpAndSettle();
      expect(api.confirmations, 2);
      expect(find.text('Replace recovery code'), findsOneWidget);
      expect(find.text(api.code), findsNothing);
    },
  );
  testWidgets(
    'guest reviews existing account and sees both devices after linking',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'guest',
        ...savedBinding('d' * 124),
      });
      final api = LinkAccount();
      var approvals = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          'device': 'd' * 124,
          'proof': 'proof-${call.arguments}',
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        AccountGate(
          client: api,
          confirmOwner: (_) async => ++approvals == 2,
          directDistribution: true,
          child: const Text('Globe'),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        final item = find.text(text).first;
        await tester.ensureVisible(item);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(item);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await tester.tap(find.byTooltip('My VPN'));
      await tester.pumpAndSettle();
      await tap('Link or create FortisNet account');
      await tap('Review account link');
      expect(find.textContaining(LinkAccount.target), findsOneWidget);
      await tap('Cancel');
      expect(api.redeems, 0);
      await tap('Review account link');
      await tap('Link device');
      expect(api.redeems, 0);
      expect(find.text('Device verification cancelled.'), findsOneWidget);
      await tap('Review account link');
      await tap('Link device');
      expect(api.redeems, 1);
      await tap('Devices');
      expect(find.textContaining('Devices ·'), findsNothing);
      expect(find.textContaining('Device limit reached'), findsNothing);
      expect(find.text('Laptop'), findsOneWidget);
      expect(find.textContaining('Device linked.'), findsOneWidget);
      expect(find.text('Delete device profile'), findsNothing);
    },
  );

  test(
    'enrollment sends only public proof, binding and nonce-bound evidence',
    () async {
      final key = 'a' * 124;
      final calls = <String>[];
      var invited = false;
      final session = await registerInstallation(
        onAdvertAvailable: () => invited = true,
        platform: 'android',
        sign: (value) async => {
          'device': key,
          'proof': value,
          'installed': 'existing secret',
        },
        bind: (_) async => 'binding',
        attest: (c) async => 'evidence-$c',
        request: (path, body) async {
          calls.add(path);
          expect(body.containsKey('installed'), false);
          if (path.endsWith('begin')) {
            return {'challenge': 'c' * 43, 'attestation': 'attested'};
          }
          expect(body['evidence'], 'evidence-${'c' * 43}');
          expect(body['proof'], body['challenge']);
          return {
            'session': 's' * 43,
            'service': 'vpn',
            'advertAvailable': true,
          };
        },
      );
      expect(invited, isTrue);
      expect(session, 's' * 43);
      expect(calls, ['vpn/device/begin', 'vpn/device/finish']);
    },
  );
  test(
    'signed registration keeps the binding and skips platform evidence',
    () async {
      final result = await registerInstallation(
        platform: 'ios',
        sign: (value) async => {'device': 'a' * 124, 'proof': value},
        bind: (_) async => 'binding',
        attest: (_) async => fail('Unexpected platform request'),
        request: (path, body) async {
          expect(body['binding'], 'binding');
          if (path.endsWith('begin')) {
            return {'challenge': 'c' * 43, 'attestation': 'signed'};
          }
          expect(body.containsKey('evidence'), isFalse);
          expect(body['proof'], body['challenge']);
          return {'session': 's' * 43, 'service': 'vpn'};
        },
      );
      expect(result, 's' * 43);
    },
  );
  test('missing evidence and swapped keys stop registration', () async {
    for (final changed in [true, false]) {
      var n = 0;
      await expectLater(
        registerInstallation(
          platform: 'ios',
          sign: (_) async => {
            'device': (changed && n++ > 0 ? 'b' : 'a') * 124,
            'proof': 'proof',
          },
          bind: (_) async => 'binding',
          attest: (_) async => null,
          request: (path, body) async {
            expect(path, 'vpn/device/begin');
            return {'challenge': 'x' * 43, 'attestation': 'attested'};
          },
        ),
        throwsFormatException,
      );
    }
  });
  testWidgets(
    'small phone shows setup, privacy and recovery without a login wall',
    (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'guest',
      });
      await tester.pumpWidget(
        AccountGate(
          client: DeviceAccount(),
          directDistribution: true,
          child: const Text('Globe'),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        final item = find.text(text).first;
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('My VPN'));
      await tester.pumpAndSettle();
      expect(find.text('Trial timeline'), findsNothing);
      await tap('Devices');
      await tap('Advanced · Registration details');
      expect(find.textContaining('Local test'), findsOneWidget);
      await tap('Access');
      expect(find.text('Purchases and recovery'), findsNothing);
      expect(find.text('Link or create FortisNet account'), findsOneWidget);
      expect(find.text('Manage FortisNet account'), findsNothing);
      final remove = find.text('Delete device profile');
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      await tester.tap(remove);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Keep profile'));
      await tester.pumpAndSettle();
      expect(find.text('My VPN'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Globe'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
