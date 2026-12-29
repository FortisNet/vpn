import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/palette.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:material_ui/material_ui.dart';

import 'direct_product.dart';

const sku = 'io.fortisnet.vpn.monthly';
const owner = '304cd155-d8de-44ea-90d1-f097ad232b04';

class Guest extends AccountClient {
  Guest(this.enabled, {this.expired = false, this.linked = false});
  final bool expired;
  final bool linked;
  final bool enabled;
  bool paid = false, freeOnly = false;
  int checks = 0;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    expectSync(session, 'guest');
    if (path == 'auth/delegate/request') {
      expectSync(body?['device'], 'pub');
      expectSync(body?['binding'], directProduct ? bindingProof : null);
      return {'code': 'ABCDEF123456', 'secret': 'a' * 43, 'service': 'vpn'};
    }
    if (path == 'vpn/purchase-check') {
      expectSync(body?['sku'], sku);
      checks++;
      return {'account': owner};
    }
    if (path == 'vpn/apple' || path == 'vpn/play') {
      expectSync(body?['receipt'], 'fixture');
      paid = true;
      return {};
    }
    expectSync(path, 'vpn');
    return {
      'account': owner,
      'trial': expired ? 'customer' : 'expired',
      'devices': [],
      'expires': paid ? '2035-04-04T12:00:00Z' : null,
      'sources': [if (paid) 'apple_test'],
      'commerce': {'subscriptions': !freeOnly, 'vouchers': !freeOnly},
      'access': {
        'version': 1,
        if (expired && !paid)
          'lastPeriod': {'kind': 'subscription', 'end': '2024-02-20T12:30:00Z'},
        'freeOnly': freeOnly,
        'canSubscribe': !paid,
        'voucherEnabled': true,
        'capabilities': [
          'purchasePreflight',
          if (enabled) 'guestStorePurchase',
        ],
      },
      'storeProducts': {
        'apple': [sku],
        'play': [sku],
      },
      if (!linked)
        'deviceAccount': {
          'platform': 'ios',
          'assurance': 'local',
          'hours': 72,
          'attempts': 1,
          'registeredAt': '2024-01-01T00:00:00Z',
        },
    };
  }
}

class Store extends Fake implements InAppPurchase {
  final stream = StreamController<List<PurchaseDetails>>.broadcast();
  PurchaseParam? order;
  @override
  Stream<List<PurchaseDetails>> get purchaseStream => stream.stream;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<void> restorePurchases({String? applicationUserName}) async {}
  @override
  Future<ProductDetailsResponse> queryProductDetails(
    Set<String> identifiers,
  ) async => ProductDetailsResponse(
    productDetails: [
      ProductDetails(
        id: sku,
        title: 'Monthly',
        description: 'VPN',
        price: '£4',
        rawPrice: 4,
        currencyCode: 'GBP',
      ),
    ],
    notFoundIDs: [],
  );
  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    order = purchaseParam;
    return true;
  }
}

void main() {
  testWidgets('same installation refreshes free, store and free again', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'guest',
    });
    final api = Guest(true, expired: true)..freeOnly = true;
    final store = Store();
    addTearDown(store.stream.close);
    await t.pumpWidget(
      AccountGate(
        client: api,
        enablePurchases: true,
        directDistribution: false, // This fixture exercises store checkout.
        purchaseStore: store,
        child: const Text('Globe'),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('£4'), findsNothing);
    for (final free in [false, true]) {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      api.freeOnly = free;
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.textContaining('£4'), free ? findsNothing : findsOneWidget);
    }
    expect(store.order, isNull);
    expect(api.checks, 0);
  });

  for (final linked in [true, false]) {
    testWidgets('expired plan opens ${linked ? "account" : "guest sign-in"}', (
      t,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'guest',
        ...savedBinding('pub'),
      });
      final store = Store();
      addTearDown(store.stream.close);
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'accountProof');
        return {'device': 'pub', 'proof': 'signature'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        AccountGate(
          client: Guest(true, expired: true, linked: linked),
          enablePurchases: true,
          directDistribution: false, // This fixture exercises store checkout.
          purchaseStore: store,
          child: const Text('Globe'),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Subscription expired'));
      await t.pumpAndSettle();
      await t.tap(find.text(linked ? 'Open My Account' : 'Sign in'));
      await t.pumpAndSettle();
      expect(
        find.text(linked ? 'Subscriptions' : 'Review account link'),
        findsOneWidget,
      );
      expect(store.order, isNull);
    });
  }
  testWidgets(
    'expired plan shows local date, store price, account and voucher',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'guest',
      });
      final api = Guest(true, expired: true), store = Store();
      addTearDown(store.stream.close);
      await t.pumpWidget(
        AccountGate(
          client: api,
          enablePurchases: true,
          directDistribution: false, // This fixture exercises store checkout.
          purchaseStore: store,
          child: const Text('Globe'),
        ),
      );
      await t.pumpAndSettle();
      final expired = find.textContaining('Subscription expired');
      expect(expired, findsOneWidget);
      expect(t.widget<Text>(expired).data, contains('2024'));
      expect(t.widget<Text>(expired).data, contains('£4'));
      await t.tap(expired);
      await t.pumpAndSettle();
      expect(find.text('OR'), findsNWidgets(2));
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Open My Account'), findsNothing);
      for (final text in t.widgetList<Text>(find.text('OR'))) {
        expect(text.style?.color, Palette.secondary);
      }
      final lines = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Divider),
      );
      expect(lines, findsNWidgets(4));
      for (final line in t.widgetList<Divider>(lines)) {
        expect(line.color, Palette.secondary);
      }
      await t.ensureVisible(find.text('Use voucher'));
      await t.tap(find.text('Use voucher'));
      await t.pumpAndSettle();
      expect(find.text('VPN voucher code'), findsOneWidget);
      expect(store.order, isNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      await t.tap(expired);
      await t.pumpAndSettle();
      final buy = find.textContaining('£4 / month').last;
      await t.ensureVisible(buy);
      await t.tap(buy);
      await t.pumpAndSettle();
      expect(store.order?.applicationUserName, owner);
      expect(api.checks, 1);
    },
  );
  for (final enabled in [true, false]) {
    testWidgets(
      enabled
          ? 'expired guest buys on this profile and can link after verification'
          : 'older service keeps the link step',
      (t) async {
        FlutterSecureStorage.setMockInitialValues({
          'fortis.vpn.session.v1': 'guest',
        });
        final api = Guest(enabled), store = Store();
        addTearDown(store.stream.close);
        await t.pumpWidget(
          AccountGate(
            client: api,
            enablePurchases: true,
            directDistribution: false, // This fixture exercises store checkout.
            purchaseStore: store,
            child: const Text('Globe'),
          ),
        );
        await t.pumpAndSettle();
        AccountGate.showAccount(t.element(find.text('Globe')));
        await t.pumpAndSettle();
        final offer = find.text('Buy 1 month');
        if (!enabled) {
          expect(offer, findsNothing);
          expect(
            find.text('Protect with a passkey (recommended)'),
            findsOneWidget,
          );
          return;
        }
        await t.tap(find.text('Buy'));
        await t.pumpAndSettle();
        expect(offer, findsOneWidget);
        await t.ensureVisible(offer);
        await t.pumpAndSettle();
        await t.tap(offer);
        await t.pumpAndSettle();
        expect(api.checks, 1);
        expect(store.order?.applicationUserName, owner);
        expect(api.paid, false);
        store.stream.add([
          PurchaseDetails(
            productID: sku,
            verificationData: PurchaseVerificationData(
              localVerificationData: '',
              serverVerificationData: 'fixture',
              source: 'fixture',
            ),
            transactionDate: null,
            status: PurchaseStatus.purchased,
          ),
        ]);
        await t.pumpAndSettle();
        expect(api.paid, true);
        expect(offer, findsNothing);
        expect(
          find.text('Link account for recovery and sharing'),
          findsOneWidget,
        );
        expect(api.session, 'guest');
      },
    );
  }
}
