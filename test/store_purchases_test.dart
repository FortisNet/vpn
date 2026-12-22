import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/store_purchases.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

PurchaseDetails item(
  String receipt, {
  PurchaseStatus status = PurchaseStatus.purchased,
  String id = 'io.fortisnet.vpn.monthly',
}) => PurchaseDetails(
  productID: id,
  verificationData: PurchaseVerificationData(
    localVerificationData: '',
    serverVerificationData: receipt,
    source: 'fixture',
  ),
  transactionDate: null,
  status: status,
)..pendingCompletePurchase = true;

void main() {
  test('old six-month purchases restore without being offered again', () {
    const old = 'io.fortisnet.vpn.semiannual';
    const current = 'io.fortisnet.vpn.quarterly';
    expect(
      availableProducts({
        'apple': [old, current],
      }, 'apple'),
      {current},
    );
    expect(
      PurchaseInbox().add(
        item('receipt', id: old, status: PurchaseStatus.restored),
      ),
      isTrue,
    );
  });
  test('savings use the actual store prices in one currency', () {
    ProductDetails plan(String id, double amount, [String currency = 'USD']) =>
        ProductDetails(
          id: 'io.fortisnet.vpn.$id',
          title: id,
          description: id,
          price: amount.toStringAsFixed(2),
          rawPrice: amount,
          currencyCode: currency,
        );
    final offers = [
      plan('monthly', 2.99),
      plan('quarterly', 8.07),
      plan('yearly', 28.70),
    ];
    expect(storePrice(offers.first, offers), '2.99 / month');
    expect(storePrice(offers[1], offers), '8.07 / 3 months · Save 10%');
    expect(storePrice(offers.last, offers), '28.70 / 12 months · Save 20%');
    expect(storePrice(plan('yearly', 23, 'EUR'), offers), '23.00 / 12 months');
    expect(storePrice(offers.last, [offers.last]), '28.70 / 12 months');
  });
  test(
    'another owner is retried only after explicit restore or account change',
    () async {
      final inbox = PurchaseInbox()
        ..selectOwner('A')
        ..add(item('other'));
      var calls = 0;
      Future<void> check() async {
        await inbox.deliver(
          sameSession: () => true,
          verify: (_) async {
            calls++;
            throw const WrongStoreOwner();
          },
          finishApple: null,
        );
      }

      await check();
      inbox.add(item('other'));
      await check();
      expect(calls, 1);
      inbox.selectOwner('A', manual: true);
      await check();
      expect(calls, 2);
      inbox.selectOwner('B');
      await check();
      expect(calls, 3);
    },
  );
  test('platform-specific offers require both server and client approval', () {
    const catalogue = {
      'apple': ['io.fortisnet.vpn.monthly', 'unknown'],
      'play': ['io.fortisnet.vpn.yearly', null],
    };
    expect(availableProducts(catalogue, 'apple'), {'io.fortisnet.vpn.monthly'});
    expect(availableProducts(catalogue, 'play'), {'io.fortisnet.vpn.yearly'});
    expect(availableProducts(null, 'play'), isEmpty);
    expect(availableProducts({'apple': 'bad'}, 'apple'), isEmpty);
  });

  test('ignore pending, canceled, unknown and empty proof events', () {
    final queue = PurchaseInbox();
    for (final state in [
      PurchaseStatus.pending,
      PurchaseStatus.canceled,
      PurchaseStatus.error,
    ]) {
      expect(queue.add(item('a', status: state)), isFalse);
    }
    expect(queue.add(item('a', id: 'unrelated')), isFalse);
    expect(queue.add(item('')), isFalse);
    expect(queue.isNotEmpty, isFalse);
  });

  test(
    'Apple finishes after successful verification and retries only failures',
    () async {
      final queue = PurchaseInbox()
        ..add(item('old', status: PurchaseStatus.restored))
        ..add(item('new'))
        ..add(item('new'));
      final events = <String>[];
      var offline = true;
      Future<({int verified, Object? failure})> deliver() => queue.deliver(
        sameSession: () => true,
        verify: (receipt) async {
          events.add('verify $receipt');
          if (receipt == 'old' && offline) throw StateError('offline');
        },
        finishApple: (purchase) async {
          events.add(
            'finish ${purchase.verificationData.serverVerificationData}',
          );
        },
      );
      final first = await deliver();
      expect(first.verified, 1);
      expect(first.failure, isA<StateError>());
      expect(events, ['verify old', 'verify new', 'finish new']);
      expect(queue.isNotEmpty, isTrue);
      offline = false;
      expect((await deliver()).verified, 1);
      expect(events.last, 'finish old');
      expect(queue.isNotEmpty, isFalse);
    },
  );

  test('failure to finish and a changed session both preserve unfinished purchases', () async {
    final queue = PurchaseInbox()..add(item('a'));
    var same = true;
    final changed = await queue.deliver(
      sameSession: () => same,
      verify: (_) async {
        same = false;
      },
      finishApple: (_) async => fail('session changed'),
    );
    expect(changed.verified, 0);
    expect(changed.failure, isNull);
    final failed = await queue.deliver(
      sameSession: () => true,
      verify: (_) async {},
      finishApple: (_) async => throw StateError('store offline'),
    );
    expect(failed.failure, isA<StateError>());
    expect(queue.isNotEmpty, isTrue);
  });

  test(
    'Play relies on server acknowledgement and accepts restored events',
    () async {
      final queue = PurchaseInbox()
        ..add(item('android', status: PurchaseStatus.restored));
      final verified = <String>[];
      final result = await queue.deliver(
        sameSession: () => true,
        verify: (receipt) async {
          verified.add(receipt);
        },
        finishApple: null,
      );
      expect(verified, ['android']);
      expect(result.verified, 1);
      expect(queue.isNotEmpty, isFalse);
    },
  );
}
