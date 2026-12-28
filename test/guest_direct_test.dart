import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:material_ui/material_ui.dart';

import 'guest_checkout_test.dart' show Guest;

class DirectFixture extends Guest {
  DirectFixture() : super(false, expired: true);
  final actions = <String>[];
  bool shared = false;
  bool hosted = false;
  int reads = 0;
  int paymentReads = 0;
  String url = 'https://checkout.stripe.com/pay';
  Map<String, dynamic>? order;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'vpn/device/action') {
      actions.add(body!['action']);
      return {'challenge': 'c' * 43};
    }
    if (path == 'vpn/checkout') {
      order = body;
      return {'ticket': 'x' * 43};
    }
    if (path == 'checkout' || path == 'vpn/device/recover') {
      order = body;
      return {'url': url};
    }
    if (path == 'vpn/device/share') {
      if (body!.containsKey('authorization')) {
        order = body;
        return {'ok': true};
      }
      return {'device': 'b' * 64, 'random': 'd' * 43, 'challenge': 'c' * 43};
    }
    if (path == 'payments') {
      paymentReads++;
      return {'payments': []};
    }
    if (path == 'vpn') reads++;
    final plan = await super.request(path, body);
    plan['access']['capabilities'] = [
      'guestCheckout',
      if (hosted) 'hostedCheckout',
      'guestRecovery',
      'guestShare',
    ];
    if (shared) {
      plan.remove('deviceAccount');
      plan['access'] = {
        'version': 1,
        'shared': true,
        'canSubscribe': false,
        'voucherEnabled': false,
      };
    }
    return {
      ...plan,
      'webCheckout': true,
      'vpnPlans': [
        {
          'months': 3,
          'amount': '8.07',
          'currency': 'USD',
          'discountPercent': 10,
        },
      ],
    };
  }
}

void main() {
  Future<void> open(WidgetTester t, DirectFixture api, List<Uri> opened) async {
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'guest',
    });
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'device': 'd' * 124,
        'proof': 'signature',
        'other': 'private',
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(
      AccountGate(
        client: api,
        enablePurchases: true,
        directDistribution: true,
        confirmOwner: (_) async => true,
        openExternal: (uri) async {
          opened.add(uri);
          return true;
        },
        child: const Text('Globe'),
      ),
    );
    await t.pumpAndSettle();
    AccountGate.showAccount(t.element(find.text('Globe')));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label).last;
    await t.ensureVisible(f);
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(f);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
  }

  testWidgets('checkout polls only in the open foreground account drawer', (
    t,
  ) async {
    final api = DirectFixture()..hosted = true;
    await open(t, api, []);
    await tap(t, 'Buy 3 months');
    final before = api.reads;
    for (var i = 1; i <= 12; i++) {
      await t.pump(const Duration(seconds: 10));
      await t.pumpAndSettle();
      expect(api.reads, before + i);
    }
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 20));
    expect(api.reads, before + 12);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(api.reads, before + 13);
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    expect(api.reads, before + 14);
    await t.tap(find.byTooltip('Close account'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 30));
    expect(api.reads, before + 14);
    AccountGate.showAccount(t.element(find.text('Globe')));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 20));
    expect(api.reads, before + 15);
  });

  testWidgets('refresh visible receipts once when checkout activates', (
    t,
  ) async {
    final api = DirectFixture()..hosted = true;
    await open(t, api, []);
    await tap(t, 'Buy 3 months');
    await tap(t, 'Payments');
    expect(api.paymentReads, 1);
    api.paid = true;
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    expect(api.paymentReads, 2);
  });

  testWidgets(
    'account checkout keeps the device session and waits for verified access',
    (t) async {
      final api = DirectFixture()..hosted = true;
      final opened = <Uri>[];
      await open(t, api, opened);
      expect(find.text('Buy'), findsNothing);
      await tap(t, 'Buy 3 months');
      expect(api.actions, ['quarter']);
      expect(api.order?['plan'], 'quarter');
      expect(api.order?['amount'], '8.07');
      expect(api.order?['authorization']['proof'], 'signature');
      expect(
        opened.single.toString(),
        'https://account.fortisnet.io/payment.html#${'x' * 43}',
      );
      expect(find.text('FortisNet VPN · Active'), findsNothing);
      final before = api.reads;
      await t.pump(const Duration(seconds: 9));
      expect(api.reads, before);
      api.paid = true;
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(find.text('FortisNet VPN · Active'), findsOneWidget);
      expect(api.session, 'guest');
      await t.pump(const Duration(seconds: 20));
      expect(api.reads, before + 1);
    },
  );

  for (final valid in [true, false]) {
    testWidgets(
      'direct guest quarterly purchase restricts checkout origin (valid=$valid)',
      (t) async {
        final api = DirectFixture(), opened = <Uri>[];
        if (!valid) api.url = 'https://checkout.stripe.com.invalid/pay';
        await open(t, api, opened);
        expect(find.text('Sign in'), findsOneWidget);
        expect(find.text('Log out'), findsNothing);
        await tap(t, 'Buy');
        await tap(t, 'Buy 3 months');
        expect(api.actions, ['quarter']);
        expect(api.order, {
          'provider': 'stripe',
          'quarterly': true,
          'displayed': {'amount': '8.07', 'currency': 'USD'},
          'authorization': {
            'challenge': 'c' * 43,
            'device': 'd' * 124,
            'proof': 'signature',
          },
        });
        expect(opened, valid ? [Uri.parse(api.url)] : isEmpty);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets('replacement signs approval and recovery without a web login', (
    t,
  ) async {
    final api = DirectFixture(), opened = <Uri>[];
    await open(t, api, opened);
    await tap(t, 'Move a paid plan here');
    await t.enterText(find.byType(TextField).first, 'a' * 43);
    await t.enterText(find.byType(TextField).last, 'b' * 20);
    await tap(t, 'Move plan');
    expect(api.actions, ['recover']);
    expect(api.order?['approval'], 'b' * 20);
    expect(opened, isEmpty);
  });
  testWidgets(
    'owner approves sharing locally after reviewing the pairing code',
    (t) async {
      final api = DirectFixture(), opened = <Uri>[];
      await open(t, api, opened);
      await tap(t, 'Devices');
      await tap(t, 'Approve another device');
      await t.enterText(find.byType(TextField), 'ABCDEF123456');
      await tap(t, 'Review code');
      expect(api.order, isNull);
      await tap(t, 'Approve device');
      expect(api.order?['code'], 'ABCDEF123456');
      expect(opened, isEmpty);
    },
  );
  testWidgets('shared device cannot buy or authorize other devices', (t) async {
    final api = DirectFixture()..shared = true;
    await open(t, api, []);
    expect(find.text('Buy 3 months'), findsNothing);
    await tap(t, 'Devices');
    expect(find.text('Approve another device'), findsNothing);
    await tap(t, 'Payments');
    expect(find.text('Only the plan owner can view payments.'), findsOneWidget);
  });
}
