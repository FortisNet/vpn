import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:material_ui/material_ui.dart';

const sku = 'io.fortisnet.vpn.monthly';
const owner = '304cd155-d8de-44ea-90d1-f097ad232b04';

class Guest extends AccountClient {
  Guest(this.enabled, {this.expired = false});
  final bool expired;
  final bool enabled;
  bool paid = false;
  int checks = 0;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    expect(session, 'guest');
    if (path == 'vpn/purchase-check') {
      expect(body?['sku'], sku);
      checks++;
      return {'account': owner};
    }
    if (path == 'vpn/apple' || path == 'vpn/play') {
      expect(body?['receipt'], 'fixture');
      paid = true;
      return {};
    }
    expect(path, 'vpn');
    return {
      'account': owner,
      'trial': expired ? 'customer' : 'expired',
      'devices': [],
      'expires': paid ? '2035-04-04T12:00:00Z' : null,
      'sources': [if (paid) 'apple_test'],
      'access': {
        'version': 1,
        if (expired && !paid)
          'lastPeriod': {'kind': 'subscription', 'end': '2024-02-20T12:30:00Z'},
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
      expect(find.text('Open My Account'), findsOneWidget);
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
            purchaseStore: store,
            child: const Text('Globe'),
          ),
        );
        await t.pumpAndSettle();
        AccountGate.showAccount(t.element(find.text('Globe')));
        await t.pumpAndSettle();
        final offer = find.textContaining('Monthly · £4');
        if (!enabled) {
          expect(offer, findsNothing);
          expect(
            find.text('Protect with a passkey (recommended)'),
            findsOneWidget,
          );
          return;
        }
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
