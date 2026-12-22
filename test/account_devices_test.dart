import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/account_plan.dart';
import 'package:material_ui/material_ui.dart';

class DeviceApi extends AccountClient {
  String label = 'Phone';
  bool reserved = true, revoked = false, offline = false, approved = false;
  int reads = 0;
  final digest = 'a' * 64;
  final ticket = 'b' * 43;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'vpn') {
      reads++;
      if (offline) throw Exception();
      return {
        'account': '12345678-1234-1234-1234-123456789012',
        'expires': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 10))
            .toIso8601String(),
        'deviceActions': true,
        'portalOnly': true,
        'sources': ['apple'],
        'devices': [
          if (!revoked)
            {
              'label': label,
              'digest': digest,
              'thisDevice': true,
              'lease_until': reserved ? '2099-01-01T00:00:00Z' : null,
            },
        ],
      };
    }
    if (path == 'vpn/devices/$digest/rename') {
      label = body!['label'];
      return {};
    }
    if (path == 'vpn/devices/$digest/release') {
      reserved = false;
      return {};
    }
    if (path == 'vpn/devices/$digest/request-revoke') return {'ticket': ticket};
    if (path == 'vpn/devices/$digest/revoke' && body!['ticket'] == ticket) {
      if (!approved) throw const AccountFailure('Approval required');
      revoked = true;
      return {};
    }
    throw StateError(path);
  }
}

void main() {
  test('restoring coverage cannot revive a withdrawn device proof', () {
    final now = DateTime.utc(2030);
    AccountPlan plan(int hours, {bool local = true}) => AccountPlan.fromJson({
      'expires': now.add(Duration(hours: hours)).toIso8601String(),
      'devices': [
        {'digest': 'a' * 64, 'label': 'device', 'thisDevice': local},
      ],
    });
    expect(plan(1).invalidatesProduct(null, now), isFalse);
    expect(plan(0).invalidatesProduct(plan(1), now), isTrue);
    expect(plan(72).invalidatesProduct(plan(-1), now), isTrue);
    expect(plan(72).invalidatesProduct(plan(1), now), isFalse);
    expect(plan(1, local: false).invalidatesProduct(plan(1), now), isTrue);
  });

  test('signup duration comes from the current server offer', () {
    String? label(int hours) =>
        signupPeriod({'startsAt': 'account_creation', 'freeHours': hours});
    expect(label(72), '3 days');
    expect(label(1), '1 hour');
    expect(label(37), '37 hours');
    expect(label(24), '1 day');
    expect(label(0), isNull);
    expect(label(8761), isNull);
    expect(signupPeriod({'freeDays': 7}), isNull);
    expect(
      signupPeriod({
        'deviceFirst': true,
        'startsAt': 'verified_exit',
        'freeHours': 72,
      }),
      '3 days',
    );
    expect(
      signupPeriod({
        'deviceFirst': false,
        'startsAt': 'verified_exit',
        'freeHours': 72,
      }),
      isNull,
    );
  });
  testWidgets(
    'account slides from right, resizes with the window and leaves globe mounted',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.reset);
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'vpnonly',
      });
      await tester.pumpWidget(
        AccountGate(client: DeviceApi(), child: const Text('Globe')),
      );
      await tester.pumpAndSettle();
      final globe = tester.element(find.text('Globe'));
      expect(find.text('Logs'), findsNothing);
      expect(find.text('My Account'), findsNothing);
      await tester.tap(find.byTooltip('Account and logs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Logs'));
      await tester.pumpAndSettle();
      expect(find.text('Save logs'), findsOneWidget);
      await tester.tap(find.byTooltip('Close logs'));
      await tester.pumpAndSettle();
      expect(tester.element(find.text('Globe')), same(globe));
      await tester.tap(find.byTooltip('Account and logs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('My Account'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final drawer = find.byType(Drawer);
      expect(tester.getTopLeft(drawer).dx, greaterThan(600));
      await tester.pumpAndSettle();
      expect(find.text('Hide public IP'), findsOneWidget);
      for (final (width, expected) in [
        (1200.0, 600.0),
        (640.0, 320.0),
        (390.0, 320.0),
        (300.0, 300.0),
      ]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpAndSettle();
        expect(tester.getSize(drawer).width, expected);
        expect(tester.getTopRight(drawer).dx, width);
        expect(tester.element(find.text('Globe')), same(globe));
      }
      await tester.tap(find.byTooltip('Close account'));
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
      expect(tester.element(find.text('Globe')), same(globe));
    },
  );

  test('signup trial uses one server deadline and shows the final day', () {
    final now = DateTime.utc(2030);
    final plan = AccountPlan.fromJson({
      'trial': 'active',
      'expires': now.add(const Duration(hours: 72)).toIso8601String(),
      'devices': [],
    });
    expect(plan.free, isTrue);
    expect(plan.eligible, isFalse);
    expect(plan.reminder(now), contains('3 days left'));
    expect(
      plan.reminder(now.add(const Duration(hours: 49))),
      contains('24 hours'),
    );
    expect(plan.active(now.add(const Duration(hours: 72))), isFalse);
  });

  test('expiry, reminder thresholds and malformed identifiers', () {
    final now = DateTime.utc(2030);
    AccountPlan plan(int hours) => AccountPlan.fromJson({
      'expires': now.add(Duration(hours: hours)).toIso8601String(),
      'devices': [],
    });
    expect(plan(169).reminder(now), isNull);
    expect(plan(168).reminder(now), contains('7 days'));
    expect(plan(24).reminder(now), contains('24 hours'));
    expect(plan(0).active(now), isFalse);
    expect(plan(-1).reminder(now), contains('expired'));
    expect(
      () => AccountDevice.parse({'digest': '../bad', 'label': 'x'}),
      throwsFormatException,
    );
  });
  testWidgets('manage devices and require browser approval before retirement', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(350, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = DeviceApi();
    Uri? opened;
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'vpnonly',
    });
    await tester.pumpWidget(
      AccountGate(
        client: api,
        openExternal: (uri) async {
          opened = uri;
          return true;
        },
        child: const Text('Globe'),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> click(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    if (find.text('Globe').evaluate().isNotEmpty) {
      await click(find.byTooltip('Account and logs'));
      await click(find.text('My Account'));
    }
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('1 / 3 connections reserved'), findsOneWidget);
    await click(find.text('Manage Apple subscription'));
    expect(opened?.host, 'apps.apple.com');
    await click(find.byTooltip('Manage Phone'));
    await click(find.text('Rename'));
    await tester.enterText(find.byType(TextFormField), '  Tablet  ');
    await click(find.text('Save'));
    expect(api.label, 'Tablet');
    await click(find.byTooltip('Manage Tablet'));
    await click(find.text('Release connection'));
    await click(find.text('Cancel'));
    expect(api.reserved, isTrue);
    await click(find.byTooltip('Manage Tablet'));
    await click(find.text('Release connection'));
    await click(find.text('Release'));
    expect(find.text('0 / 3 connections reserved'), findsOneWidget);
    await click(find.byTooltip('Manage Tablet'));
    await click(find.text('Revoke key'));
    await click(find.text('Open browser'));
    expect(opened?.fragment, 'revoke=${api.digest}.${api.ticket}');
    expect(opened?.host, 'account.fortisnet.io');
    await click(find.text('Finish revocation'));
    expect(api.revoked, isFalse);
    expect(find.text('Approval required'), findsOneWidget);
    api.approved = true;
    await click(find.text('Finish revocation'));
    expect(find.text('No devices registered.'), findsOneWidget);
    await click(find.text('Back to VPN'));
    expect(
      find.textContaining('24 hours'),
      findsNothing,
      reason: 'Unknown store renewal is not a confirmed expiry',
    );
    final before = api.reads;
    api.offline = true;
    await tester.pump(const Duration(minutes: 2));
    await tester.pumpAndSettle();
    expect(api.reads, before + 1);
    expect(find.text('Account sync failed'), findsOneWidget);
    api.offline = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 4));
    expect(api.reads, before + 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(api.reads, before + 2);
    expect(find.text('Account sync failed'), findsNothing);
  });
}
