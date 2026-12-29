import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/commerce_policy.dart';
import 'package:material_ui/material_ui.dart';

import 'guest_checkout_test.dart' show Guest, Store;

class PolicyApi extends Guest {
  PolicyApi({required super.linked}) : super(true);
  bool history = false;
  int reads = 0;

  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'payments') {
      reads++;
      return {'payments': []};
    }
    final data = await super.request(path, body);
    data['access']['hasPayments'] = history;
    data['commerce']['payments'] = history || !freeOnly;
    return data;
  }
}

void main() {
  test('unknown and shared profiles cannot expose offers or receipts', () {
    for (final data in <Map<String, dynamic>>[
      {},
      {'commerce': 'unexpected'},
      {
        'access': {'shared': true},
        'commerce': {'subscriptions': true, 'payments': true, 'vouchers': true},
      },
    ]) {
      final policy = CommercePolicy.read(data);
      expect(policy.billing || policy.vouchers || policy.payments, isFalse);
    }
  });
  for (final linked in [true, false]) {
    testWidgets('no commercial controls on free device, linked=$linked', (
      t,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'guest',
      });
      final api = PolicyApi(linked: linked)..freeOnly = true;
      final store = Store();
      addTearDown(store.stream.close);
      await t.pumpWidget(
        AccountGate(
          client: api,
          enablePurchases: true,
          purchaseStore: store,
          child: const Text('Home'),
        ),
      );
      await t.pumpAndSettle();
      AccountGate.showAccount(t.element(find.text('Home')));
      await t.pumpAndSettle();
      void free() {
        for (final s in [
          'Subscriptions',
          'Payments',
          'Buy',
          'Voucher',
          'Purchases and recovery',
          'Restore purchases',
          'Move a paid plan here',
        ]) {
          expect(find.text(s), findsNothing, reason: s);
        }
        expect(find.textContaining('£4'), findsNothing);
        expect(find.text('Access'), findsOneWidget);
        expect(find.text('Devices'), findsOneWidget);
      }

      free();
      expect(api.reads, 0);
      api.freeOnly = false;
      await t.pump(const Duration(minutes: 2));
      await t.pumpAndSettle();
      expect(find.text('Buy'), findsOneWidget);
      await t.tap(find.text('Payments'));
      await t.pumpAndSettle();
      expect(api.reads, 1);
      api.freeOnly = true;
      await t.pump(const Duration(minutes: 2));
      await t.pumpAndSettle();
      free();
      expect(t.takeException(), isNull);
      api.history = true;
      api.paid = true;
      await t.pump(const Duration(minutes: 2));
      await t.pumpAndSettle();
      expect(find.text('Payments'), findsOneWidget);
      expect(find.text('Restore purchases'), findsOneWidget);
      expect(find.text('Buy'), findsNothing);
      expect(store.order, isNull);
    });
  }
}
