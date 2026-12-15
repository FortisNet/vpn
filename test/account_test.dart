import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:material_ui/material_ui.dart';

class FakeAccount extends AccountClient {
  bool approved = false;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    switch (path) {
      case 'pair':
        expect(body, {'service': 'vpn'});
        return {'code': '123456ABCDEF', 'secret': 'private'};
      case 'redeem':
        expect(body, {'secret': 'private'});
        return approved
            ? {'session': 'vpnonly', 'service': 'vpn'}
            : {'pending': true};
      case 'vpn':
        expect(session, 'vpnonly');
        return {'expires': '2030-01-01T00:00:00Z', 'devices': []};
      case 'auth/logout':
        return {};
      default:
        throw StateError(path);
    }
  }
}

void main() {
  testWidgets(
    'disclosure, explicit pairing, pending approval, VPN session and logout',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = FakeAccount();
      await tester.pumpWidget(
        AccountGate(
          client: client,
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
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await click('Continue and sign in');
      expect(find.text('123456ABCDEF'), findsOneWidget);
      expect(find.text('private'), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      expect(copied, isNull);
      expect(find.bySemanticsLabel('Copy pairing code'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Copy pairing code'));
      await tester.pumpAndSettle();
      expect(copied, '123456ABCDEF');
      await click('New code');
      expect(find.byType(EditableText), findsNothing);
      await click('Finish sign-in');
      expect(find.textContaining('Approve the code'), findsOneWidget);
      client.approved = true;
      await click('Finish sign-in');
      expect(find.text('Activate this device'), findsOneWidget);
      await click('Sign out');
      expect(client.session, isNull);
      await click('Open VPN controls');
      expect(find.text('Tunnel'), findsOneWidget);
      await click('FortisNet Account');
      expect(find.text('Continue and sign in'), findsOneWidget);
    },
  );
}
