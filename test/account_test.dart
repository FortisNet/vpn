import 'dart:io';

import 'package:qr_flutter/qr_flutter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:material_ui/material_ui.dart';

import 'direct_product.dart';

class FakeAccount extends AccountClient {
  bool approved = false;
  bool push = false;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    switch (path) {
      case 'auth/delegate/request':
        expect(body, {
          'device': 'pub',
          if (directProduct) 'binding': bindingProof,
        });
        return {
          'code': 'ABCDEF123456',
          'secret': 'do-not-sharexxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
          'service': 'vpn',
        };
      case 'pair':
        expect(body, {'service': 'vpn'});
        return {'code': '123456ABCDEF', 'secret': 'private'};
      case 'redeem':
        if (body?['secret'] == 'do-not-sharexxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx') {
          expect(body, {
            'secret': 'do-not-sharexxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
            'device': 'pub',
            'signature': 'signature',
          });
          return directProduct && approved
              ? {'session': 'vpnonly', 'service': 'vpn'}
              : {'pending': true};
        }
        expect(body, {'secret': 'private'});
        return approved
            ? {'session': 'vpnonly', 'service': 'vpn'}
            : {'pending': true};
      case 'notifications/push':
        expect(body!['channel'], 'apns');
        expect(body['refresh'], false);
        push = body['token'] != null;
        return {};
      case 'vpn':
        expect(session, 'vpnonly');
        return {
          'expires': '2030-01-01T00:00:00Z',
          'devices': [],
          'pushChannels': ['apns'],
          if (push) 'pushChannel': 'apns',
          'notifications': [
            {
              'store': 'apple',
              'kind': 'renewed',
              'receivedAt': '2026-01-01T12:00:00Z',
            },
          ],
        };
      case 'vpn/vouchers/claim':
        expect(body, {'code': 'test-code'});
        return {
          'receipt': {
            'type': 'voucher',
            'product': 'Fortis VPN',
            'amount': '0.00',
            'currency': 'USD',
            'duration': 'P1M',
            'status': 'redeemed',
            'receiptId': 'example-reference',
            'service': 'vpn',
            'redeemedAt': '2026-12-16T09:00:00Z',
            'startsAt': '2026-12-16T09:00:00Z',
            'endsAt': '2027-01-16T09:00:00Z',
          },
        };
      case 'payments':
        return {
          'payments': [
            {
              'type': 'crypto',
              'amount': '0.000000000000000001',
              'currency': 'ETH',
              'service': 'vpn',
              'amount2': '2.30',
              'currency2': 'USD',
              'transactionId': '0xabc',
              'chainId': 'eip155:1',
              'product': 'Personal',
              'duration': 'P30D',
              'tax': '0',
              'vat': '0.10',
            },
          ],
          'next': '12345678-1234-1234-1234-123456789012',
        };
      case 'payments?before=12345678-1234-1234-1234-123456789012':
        return {
          'payments': [
            {'type': 'apple_iap', 'amount': '2.990', 'currency': 'GBP'},
          ],
        };
      case 'auth/logout':
        return {};
      default:
        throw StateError(path);
    }
  }
}

void main() {
  testWidgets('shared tester identity warns without a blocking prompt', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    await t.pumpWidget(
      AccountGate(client: FakeAccount(), child: const Text('Dashboard')),
    );
    await t.pumpAndSettle();
    expect(
      find.textContaining('shares the app ID'),
      const bool.fromEnvironment('FORTIS_TESTER')
          ? findsOneWidget
          : findsNothing,
    );
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });
  testWidgets(
    'disclosure, explicit pairing, pending approval, VPN session and logout',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues(savedBinding('pub'));
      final client = FakeAccount();
      // A direct build signs in with its device key and shows the QR code at once.
      final code = directProduct ? 'ABCDEF123456' : '123456ABCDEF';
      final links = <Uri>[];
      await tester.pumpWidget(
        AccountGate(
          client: client,
          openExternal: (uri) async {
            links.add(uri);
            return true;
          },
          directDistribution: true,
          enablePurchases: true,
          child: const MaterialApp(home: Text('Tunnel')),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> click(String name) async {
        await tester.ensureVisible(find.text(name));
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final method = MethodChannel('fortiswire/${Platform.operatingSystem}');
      messenger.setMockMethodCallHandler(method, (call) async {
        expect(call.method, 'accountProof');
        return {'device': 'pub', 'proof': 'signature'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(method, null));
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.byTooltip('Account and logs'));
      await tester.pumpAndSettle();
      await click('My Account');
      await click('Recover account');
      expect(links.single.toString(), 'https://account.fortisnet.io/#recover');
      await click('Continue and sign in');
      expect(find.text(code), findsOneWidget);
      expect(find.text('private'), findsNothing);
      expect(find.textContaining('do-not-share'), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      expect(copied, isNull);
      expect(find.bySemanticsLabel('Copy pairing code'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Copy pairing code'));
      await tester.pumpAndSettle();
      expect(copied, code);
      final copyLink = find.bySemanticsLabel('Copy sign-in link');
      await tester.ensureVisible(copyLink);
      await tester.tap(copyLink);
      await tester.pumpAndSettle();
      expect(
        copied,
        directProduct
            ? delegationUrl(code)
            : 'https://account.fortisnet.io/?pair=vpn',
      );
      expect(find.text('sign-in link copied'), findsOneWidget);
      if (directProduct) {
        expect(find.text('Show QR code instead'), findsNothing);
      } else {
        await click('Show QR code instead');
      }
      expect(find.byType(QrImageView), findsOneWidget);
      expect(
        delegationUrl("ABCDEF123456"),
        'https://account.fortisnet.io/?pair=vpn#delegate=ABCDEF123456',
      );
      await click('Finish sign-in');
      expect(find.textContaining('Approve the code'), findsOneWidget);
      await click('New code');
      expect(find.byType(EditableText), findsNothing);
      await click('Finish sign-in');
      expect(find.textContaining('Approve the code'), findsOneWidget);
      client.approved = true;
      await click('Finish sign-in');
      expect(find.text('Activate this device'), findsOneWidget);
      expect(find.text('View VPN payments'), findsNothing);
      await click('Payments');
      expect(find.text('0.000000000000000001 ETH'), findsOneWidget);
      expect(find.text('Activate this device'), findsNothing);
      expect(find.textContaining('App Store · VPN renewed'), findsOneWidget);
      await click('Settings');
      if (Platform.isMacOS) {
        const channel = MethodChannel('io.fortisnet.vpn/notifications');
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'token');
          expect(call.arguments, true);
          return 'aa' * 32;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        expect(client.push, isFalse);
        await click('Enable subscription alerts');
        expect(client.push, isTrue);
        await click('Disable subscription alerts');
        expect(client.push, isFalse);
      }
      await click('Recovery settings');
      await click('Delete FortisNet account');
      expect(
        links.last.toString(),
        'https://account.fortisnet.io/#delete-account',
      );
      expect(
        links[1].toString(),
        'https://account.fortisnet.io/#recovery-settings',
      );
      expect(client.session, isNotNull);
      await click('Subscriptions');
      await click('Voucher');
      await tester.enterText(find.byType(TextField), 'test-code');
      await click('Redeem voucher');
      expect(find.text('Voucher redeemed'), findsOneWidget);
      expect(find.text('Duration · 1 month'), findsOneWidget);
      expect(find.text('Receipt · example-reference'), findsOneWidget);
      expect(find.text('test-code'), findsNothing);
      await click('Done');
      await click('Payments');
      expect(find.text('View VPN payments'), findsNothing);
      expect(find.text('Hide payments'), findsNothing);
      await click('0.000000000000000001 ETH');
      expect(find.text('Converted amount · 2.30 USD'), findsOneWidget);
      expect(find.text('Tax · 0 ETH'), findsOneWidget);
      expect(find.text('VAT · 0.10 ETH'), findsOneWidget);
      expect(find.text('Duration · 30 days'), findsOneWidget);
      expect(find.text('0xabc'), findsOneWidget);
      await click('Show older payments');
      expect(find.text('Apple In-App Purchase'), findsOneWidget);
      final scroll = find
          .descendant(
            of: find.byType(RefreshIndicator),
            matching: find.byType(Scrollable),
          )
          .first;
      tester.state<ScrollableState>(scroll).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(RefreshIndicator), const Offset(0, 320));
      await tester.pumpAndSettle();
      expect(find.text('Apple In-App Purchase'), findsNothing);
      expect(find.text('Show older payments'), findsOneWidget);
      await click('Settings');
      await click('Sign out');
      expect(find.text('0xabc'), findsNothing);
      expect(client.session, isNull);
      await tester.tap(find.byTooltip('Close account'));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(find.text('Tunnel'), findsOneWidget);
      await tester.tap(find.byTooltip('Account and logs'));
      await tester.pumpAndSettle();
      await click('My Account');
      expect(find.text('Continue and sign in'), findsOneWidget);
    },
  );
}
