import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/android_lab.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:material_ui/material_ui.dart';

import 'account_devices_test.dart' show DeviceApi;
import 'device_first_test.dart' show DeviceAccount, LinkAccount;
import 'direct_product.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final native = MethodChannel('fortiswire/${Platform.operatingSystem}');
  final device = base64Encode(List.filled(91, 1));
  const android = MethodChannel('fortiswire/android');
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'fixture',
      ...savedBinding(device),
    });
    messenger.setMockMethodCallHandler(
      native,
      (call) async => call.method == 'accountProof'
          ? {'device': device, 'proof': 'proof'}
          : null,
    );
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(native, null);
    messenger.setMockMethodCallHandler(android, null);
  });

  testWidgets('signed-in footer opens the account drawer directly', (t) async {
    await t.pumpWidget(
      AccountGate(client: DeviceApi(), child: const AppStatsFooter(null)),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Signed in'));
    await t.pumpAndSettle();
    expect(find.text('My Account'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    'a guest can decline then start linking without losing the session',
    (t) async {
      final api = LinkAccount();
      await t.pumpWidget(
        AccountGate(client: api, child: const AppStatsFooter(null)),
      );
      await t.pumpAndSettle();
      for (final proceed in [false, true]) {
        await t.tap(find.text('Not signed in'));
        await t.pumpAndSettle();
        await t.tap(find.text(proceed ? 'Sign in' : 'Not now'));
        await t.pumpAndSettle();
        expect(api.session, 'fixture');
        expect(find.byType(Drawer), proceed ? findsOneWidget : findsNothing);
      }
      expect(find.text('Review account link'), findsOneWidget);
    },
  );

  testWidgets(
    'Android phone keeps enrollment off home and updates the pushed page',
    (t) async {
      t.view.physicalSize = const Size(320, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      var scope = 'unconfigured';
      messenger.setMockMethodCallHandler(android, (call) async {
        if (call.method == 'scope') return scope;
        if (call.method == 'enroll') {
          scope = 'managed';
          return 'ok';
        }
        return 'down';
      });
      await t.pumpWidget(
        AccountGate(client: DeviceAccount(), child: const AndroidLab()),
      );
      await t.pumpAndSettle();
      expect(find.byType(NetworkGlobe), findsNothing);
      expect(find.text('Device enrollment'), findsNothing);
      await t.tap(find.byTooltip('Account and logs'));
      await t.pumpAndSettle();
      await t.tap(find.text('Device enrollment'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'app invite');
      await t.ensureVisible(find.text('Enroll this device'));
      await t.tap(find.text('Enroll this device'));
      await t.pumpAndSettle();
      expect(find.text('Forget this device'), findsNothing);
      expect(find.text('Show device ID for revocation'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('Forget this device'), findsNothing);
      expect(find.text('Servers'), findsOneWidget);
    },
  );
}
