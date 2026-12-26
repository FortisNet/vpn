import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:material_ui/material_ui.dart';

import 'automatic_access_test.dart' show identity;
import 'direct_product.dart';

class JourneyApi extends AccountClient with DirectGateway {
  bool registered = false;
  String trial = 'expired';
  bool offline = false, restricted = false;
  bool stall = false;
  bool webCheckout = true;
  bool hosted = false;
  Map<String, dynamic>? order;
  int logouts = 0;
  int confirmed = 0;
  int activations = 0;
  @override
  Future<void> activateTrial(String proof) async {
    expect(proof, 'fixture-proof');
    activations++;
    if (stall) throw const AccountFailure('No acknowledgement');
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'auth/logout') {
      logouts++;
      return {};
    }

    if (offline) throw const AccountFailure('offline');
    if (path == 'vpn/challenge') return {'challenge': 'challenge'};
    if (path == 'vpn/bind') {
      expectSync(body?['challenge'], 'challenge');
      registered = true;
      if (body?['product'] != null) {
        // A credential follows coverage. It must never claim the trial.
        expectSync(body?['trial'], isNull);
        expectSync(trial, isIn(['setup', 'customer']));
        return bound(body);
      }
      expectSync(body?['trial'], true);
      trial = 'setup';
      return {};
    }
    if (path == 'vpn/checkout') {
      order = body;
      return {'ticket': 'a' * 43};
    }
    if (path == 'vpn/trial/confirm') {
      confirmed++;
      if (stall) restricted = true;
      trial = 'active';
      return {};
    }
    if (path != 'vpn' && path != 'vpn/offer') throw StateError(path);
    return {
      'trial': trial,
      'setupRestricted': restricted,
      if (restricted && confirmed > 0) 'setupActivations': ['fixture-proof'],
      'access': {
        if (hosted) 'version': 1,
        'capabilities': ['checkoutActions', if (hosted) 'hostedCheckout'],
        if (restricted) 'checkoutState': 'pending',
      },
      'webCheckout': webCheckout,
      'vpnPlans': [
        for (final term in [(1, '2.99', 0), (3, '8.07', 10), (12, '28.70', 20)])
          {
            'months': term.$1,
            'amount': term.$2,
            'discountPercent': term.$3,
            'currency': 'USD',
          },
      ],
      'portalOnly': true,
      'deviceActions': trial == 'setup',
      'devices': [
        if (trial == 'setup' || registered)
          {
            'digest': sha256.convert(identity).toString(),
            'label': 'phone',
            'thisDevice': true,
          },
      ],
      if (['active', 'setup', 'customer'].contains(trial))
        'expires': '2099-01-01T00:00:00Z',
    };
  }
}

void main() {
  testWidgets(
    'signed-out direct app previews live terms before authentication',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = JourneyApi();
      await t.pumpWidget(
        AccountGate(
          client: api,
          enablePurchases: true,
          directDistribution: true,
          child: const Text('Tunnel'),
        ),
      );
      await t.pumpAndSettle();
      AccountGate.showAccount(t.element(find.text('Tunnel')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Buy'));
      await t.tap(find.text('Buy'));
      await t.pumpAndSettle();
      expect(find.text(r'1 month · $2.99 USD'), findsOneWidget);
      expect(find.text(r'3 months · $8.07 USD · Save 10%'), findsOneWidget);
      expect(find.text(r'12 months · $28.70 USD · Save 20%'), findsOneWidget);
      expect(api.session, isNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(find.text('VPN plans'), findsNothing);
    },
  );

  testWidgets('portal logout beside Voucher confirms before ending session', (
    t,
  ) async {
    t.view.physicalSize = const Size(350, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'signed',
    });
    final api = JourneyApi()..webCheckout = false;
    await t.pumpWidget(
      AccountGate(
        client: api,
        directDistribution: true,
        enablePurchases: true,
        child: const Text('Tunnel'),
      ),
    );
    await t.pumpAndSettle();
    AccountGate.showAccount(t.element(find.text('Tunnel')));
    await t.pumpAndSettle();
    expect(
      find.text('Sign in with an account that has VPN access.'),
      findsNothing,
    );
    final logout = find.text('Log out').hitTestable();
    expect(t.getCenter(logout).dy, t.getCenter(find.text('Voucher')).dy);
    await t.tap(logout);
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(api.logouts, 0);
    await t.tap(logout);
    await t.pumpAndSettle();
    await t.tap(find.text('Log out').last);
    await t.pumpAndSettle();
    expect(api.logouts, 1);
    expect(find.text('Continue and sign in'), findsOneWidget);
  });

  for (final (months, id, amount) in [
    (1, 'month', '2.99'),
    (3, 'quarter', '8.07'),
    (12, 'year', '28.70'),
  ]) {
    testWidgets('one tap opens hosted checkout for $id', (t) async {
      t.view.physicalSize = const Size(350, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'signed',
      });
      final api = JourneyApi()..hosted = true;
      final opened = <Uri>[];
      await t.pumpWidget(
        AccountGate(
          client: api,
          directDistribution: true,
          enablePurchases: true,
          openExternal: (uri) async {
            opened.add(uri);
            return true;
          },
          child: const Text('Tunnel'),
        ),
      );
      await t.pumpAndSettle();
      AccountGate.showAccount(t.element(find.text('Tunnel')));
      await t.pumpAndSettle();
      expect(find.text('Buy'), findsNothing);
      expect(find.text(r'$8.07 USD · Save 10%'), findsOneWidget);
      expect(find.text(r'$28.70 USD · Save 20%'), findsOneWidget);
      final button = find.text(
        months == 1 ? 'Buy 1 month' : 'Buy $months months',
      );
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      expect(api.order, {'plan': id, 'amount': amount});
      expect(
        opened.single.toString(),
        'https://account.fortisnet.io/payment.html#${'a' * 43}',
      );
    });
  }

  for (final months in [1, 3, 12]) {
    testWidgets('subscription bar selects the $months month web offer', (
      t,
    ) async {
      t.view.physicalSize = Size(months == 3 ? 1250 : 350, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'signed',
      });
      Uri? opened;
      await t.pumpWidget(
        AccountGate(
          client: JourneyApi(),
          directDistribution: true,
          enablePurchases: true,
          openExternal: (uri) async {
            opened = uri;
            return true;
          },
          child: const Text('Tunnel'),
        ),
      );
      await t.pumpAndSettle();
      AccountGate.showAccount(t.element(find.text('Tunnel')));
      await t.pumpAndSettle();
      expect(find.textContaining('Test build'), findsNothing);
      final button = find.text('Buy');
      expect(find.text('Voucher').hitTestable(), findsOneWidget);
      expect(find.text('Log out').hitTestable(), findsOneWidget);
      expect(find.text('Buy 1 month'), findsNothing);
      final position = t.getCenter(button);
      await t.drag(find.byType(RefreshIndicator), const Offset(0, -200));
      await t.pumpAndSettle();
      expect(t.getCenter(button), position);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.text(r'$2.99 USD'), findsOneWidget);
      expect(find.text(r'$8.07 USD · Save 10%'), findsOneWidget);
      expect(find.text(r'$28.70 USD · Save 20%'), findsOneWidget);
      final buy = find.text(months == 1 ? 'Buy 1 month' : 'Buy $months months');
      expect(opened, isNull);
      await t.tap(buy);
      await t.pumpAndSettle();
      expect(opened?.fragment, 'checkout=vpn.${'a' * 43}&months=$months');
      expect(opened?.query, isEmpty);
      await t.tap(find.text('Payments'));
      await t.pumpAndSettle();
      expect(find.text('Voucher'), findsNothing);
      expect(buy, findsNothing);
    });
  }

  testWidgets(
    'N39 activation stall explains clock and retries without reconfirming',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'signed',
      });
      final api = JourneyApi()
        ..trial = 'setup'
        ..stall = true;
      await t.pumpWidget(AccountGate(client: api, child: const Text('Tunnel')));
      await t.pumpAndSettle();
      final context = t.element(find.text('Tunnel'));
      var rechecks = 0;
      expect(
        await AccountGate.verifiedExit(
          context,
          recheck: () async {
            rechecks++;
            expect(await AccountGate.verifiedExit(context), true);
          },
        ),
        false,
      );
      await t.pumpAndSettle();
      expect(find.textContaining('trial clock is running'), findsOneWidget);
      expect(api.activations, 1);
      api.stall = false;
      await t.tap(find.text('Retry activation'));
      await t.pumpAndSettle();
      expect(find.text('Retry activation'), findsNothing);
      expect(api.confirmed, 1);
      expect(rechecks, 1);
      expect(api.activations, 2);
    },
  );
  testWidgets('N37 purchases off hides even advertised billing actions', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'signed',
    });
    await t.pumpWidget(
      AccountGate(
        client: JourneyApi()..restricted = true,
        directDistribution: true,
        child: const Text('Tunnel'),
      ),
    );
    await t.pumpAndSettle();
    AccountGate.showAccount(t.element(find.text('Tunnel')));
    await t.pumpAndSettle();
    expect(find.textContaining('Test build'), findsNothing);
    for (final label in [
      'Voucher',
      'Buy 3 months',
      'Manage FortisNet account',
      'Check payment status',
    ]) {
      expect(find.text(label), findsNothing);
    }
    await t.tap(find.text('Settings'));
    await t.pumpAndSettle();
    expect(find.text('Manage FortisNet account'), findsNothing);
  });
  for (final restricted in [false, true]) {
    testWidgets('N31 signed in offline, known restriction=$restricted', (
      t,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'signed',
      });
      final api = JourneyApi()
        ..trial = 'customer'
        ..restricted = restricted
        ..offline = !restricted;
      await t.pumpWidget(AccountGate(client: api, child: const Text('Tunnel')));
      await t.pumpAndSettle();
      expect(api.session, 'signed');
      api.offline = true;
      final allowed = await AccountGate.verifiedExit(
        t.element(find.text('Tunnel')),
      );
      expect(allowed, !restricted);
      await t.pumpAndSettle();
    });
  }
  testWidgets(
    'free setup enrolls after consent and resumes once before confirmation',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'signed',
      });
      final product = ProductStore();
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'bundledIssuer' => 'testIssuer',
          'accountProof' => {
            'device': base64Encode(identity),
            'proof': 'proof',
          },
          'activateAccount' => 'ok',
          'gateways' => ['192.0.2.9'],
          _ => product.call(call),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final api = JourneyApi()..trial = 'eligible';
      int resumed = 0;
      await t.pumpWidget(
        AccountGate(
          client: api,
          child: Builder(
            builder: (c) => TextButton(
              onPressed: () =>
                  AccountGate.allowConnection(c, resume: () => resumed++),
              child: const Text('London'),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('London'));
      await t.pumpAndSettle();
      expect(resumed, 0);
      expect(api.trial, 'eligible');
      final start = find.text('Finish setup and connect');
      await t.ensureVisible(start);
      await t.tap(start);
      await t.pumpAndSettle();
      expect(api.trial, 'setup');
      expect(resumed, 1);
      expect(product.installs, directProduct ? 1 : 0);
      expect(api.confirmed, 0);
      AccountGate.verifiedExit(t.element(find.text('London')));
      await t.pumpAndSettle();
      expect(api.confirmed, 1);
      expect(resumed, 1);
    },
    skip:
        !Platform.isMacOS &&
        const String.fromEnvironment('FORTISWIRE_ISSUER_SPKI').isEmpty,
  );
  for (final (cancel, hosted) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      'checkout resumes an explicit request once, cancelled=$cancel hosted=$hosted',
      (t) async {
        FlutterSecureStorage.setMockInitialValues({
          'fortis.vpn.session.v1': 'signed',
        });
        final product = ProductStore();
        final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => switch (call.method) {
            'bundledIssuer' => 'testIssuer',
            'accountProof' => {
              'device': base64Encode(identity),
              'proof': 'proof',
            },
            _ => product.call(call),
          },
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final api = JourneyApi()..hosted = hosted;
        Uri? opened;
        var connections = 0;
        await t.pumpWidget(
          AccountGate(
            client: api,
            directDistribution: true,
            enablePurchases: true,
            openExternal: (uri) async {
              opened = uri;
              return true;
            },
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  AccountGate.allowConnection(
                    context,
                    resume: () => connections++,
                  );
                },
                child: const Text('Connect London'),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Connect London'));
        await t.pumpAndSettle();
        if (!hosted) {
          expect(find.text(r'1 month · $2.99 USD'), findsOneWidget);
          expect(find.text(r'3 months · $8.07 USD · Save 10%'), findsOneWidget);
          expect(
            find.text(r'12 months · $28.70 USD · Save 20%'),
            findsOneWidget,
          );
        }
        final buy = find.text(
          hosted ? 'Buy 12 months' : 'View plans on FortisNet',
        );
        await t.ensureVisible(buy);
        await t.tap(buy);
        await t.pumpAndSettle();
        expect(opened?.host, 'account.fortisnet.io');
        expect(opened?.query, isEmpty);
        if (hosted) {
          expect(api.order, {'plan': 'year', 'amount': '28.70'});
          expect(opened?.path, '/payment.html');
          expect(opened?.fragment, 'a' * 43);
        } else {
          expect(opened?.fragment, 'checkout=vpn.${'a' * 43}');
        }
        expect(connections, 0);
        if (cancel) {
          await t.tap(find.byTooltip('Close account'));
          await t.pumpAndSettle();
        }
        for (var i = 0; i < 2; i++) {
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          api.trial = 'customer';
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await t.pumpAndSettle();
        }
        expect(connections, cancel ? 0 : 1);
        expect(product.installs, directProduct && !cancel ? 1 : 0);
      },
    );
  }
  testWidgets('setup waits for verified exit and duplicate reports coalesce', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'signed',
    });
    final api = JourneyApi()..trial = 'setup';
    await t.pumpWidget(AccountGate(client: api, child: const Text('Tunnel')));
    await t.pumpAndSettle();
    expect(api.confirmed, 0);
    final context = t.element(find.text('Tunnel'));
    AccountGate.verifiedExit(context);
    AccountGate.verifiedExit(context);
    await t.pumpAndSettle();
    AccountGate.verifiedExit(context);
    expect(api.confirmed, 1);
  });
}
