import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/account_plan.dart';
import 'package:fortis_vpn/help_desk.dart';
import 'package:fortis_vpn/section_tabs.dart';
import 'package:material_ui/material_ui.dart';

import 'section_tabs_checks.dart';

class DeviceApi extends AccountClient {
  String label = 'Phone';
  bool reserved = true, revoked = false, offline = false, approved = false;
  int reads = 0;
  int registrationLimit = 10;
  int receiptReads = 0;
  bool receiptsOffline = false;
  Completer<void>? pendingRead;
  final digest = 'a' * 64;
  final ticket = 'b' * 43;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'payments') {
      receiptReads++;
      if (receiptsOffline) throw Exception();
      return {'payments': []};
    }
    if (path == 'vpn') {
      reads++;
      if (pendingRead != null) await pendingRead!.future;
      if (offline) throw Exception();
      return {
        'account': '12345678-1234-1234-1234-123456789012',
        'expires': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 10))
            .toIso8601String(),
        'deviceActions': true,
        'registrationLimit': registrationLimit,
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
  for (final scale in [1.0, 2.0]) {
    testWidgets('signed-out tabs show local information at scale $scale', (t) async {
      FlutterSecureStorage.setMockInitialValues({});
      final api = DeviceApi();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.reset);
      await t.pumpWidget(AccountGate(
        client: api,
        enablePurchases: false,
        child: const Text('Home'),
      ));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('My Account'));
      await t.pumpAndSettle();
      expectSectionTabs(t, count: 3, selected: 0, width: 320);
      final summary = find.text('Sign in to use an existing VPN plan.');
      final disclosure = find.textContaining('FortisNet processes');
      expect(summary, findsOneWidget);
      expect(disclosure, findsNothing);
      await t.tap(summary);
      await t.pumpAndSettle();
      expect(disclosure, findsOneWidget);
      await t.tap(summary);
      await t.pumpAndSettle();
      expect(disclosure, findsNothing);
      await t.tap(find.text('Payments'));
      await t.pumpAndSettle();
      expect(summary, findsNothing);
      expectSectionTabs(t, count: 3, selected: 1);
      expect(find.text('Sign in to see your payment history.'), findsOneWidget);
      expect(find.text('No Payments'), findsNothing);
      await t.tap(find.text('Devices'));
      await t.pumpAndSettle();
      expectSectionTabs(t, count: 3, selected: 2);
      expect(find.text('This device'), findsOneWidget);
      expect(find.textContaining(' · Fortis VPN'), findsOneWidget);
      expect(find.text('No Devices'), findsNothing);
      expect(find.text('Sign in to see your payment history.'), findsNothing);
      expect(find.text('Continue and sign in'), findsOneWidget);
      expect(api.session, isNull);
      expect(api.reads, 0);
      expect(api.receiptReads, 0);
      expect(t.takeException(), isNull);
    });
  }


  testWidgets('About us is public and opens the websites and legal links', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 610);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.reset);
    final opened = <Uri>[];
    await t.pumpWidget(
      AccountGate(
        client: DeviceApi(),
        openExternal: (url) async {
          opened.add(url);
          return url.path != '/terms';
        },
        child: const Text('Dashboard'),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Settings'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('About us'));
    await t.pumpAndSettle();
    await t.tap(find.text('About us'));
    await t.pumpAndSettle();
    expect(find.text('FortisNet VPN'), findsOneWidget);
    expect(opened, isEmpty);
    final more = find.text('Read more');
    expect(more, findsNWidgets(2));
    final privacy = find.text('Privacy');
    final terms = find.text('Terms');
    expect(t.getCenter(privacy).dy, t.getCenter(terms).dy);
    expect(t.getCenter(privacy).dx, lessThan(t.getCenter(terms).dx));
    for (final link in [more.first, more.last, privacy, terms]) {
      await t.ensureVisible(link);
      await t.pumpAndSettle();
      await t.tap(link);
      await t.pumpAndSettle();
    }
    expect(opened.map((u) => u.toString()), [
      'https://fortisnet.io/',
      'https://vpn.fortisnet.io/',
      'https://vpn.fortisnet.io/privacy',
      'https://vpn.fortisnet.io/terms',
    ]);
    expect(find.text('https://vpn.fortisnet.io/terms'), findsOneWidget);
    expect(find.byIcon(Icons.copy_outlined), findsOneWidget);
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.text('Dashboard'), findsOneWidget);
  });

  testWidgets('cog menu shows support below logs and the build caption last', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 610);
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({});
    final opened = <Uri>[];
    await tester.pumpWidget(
      AccountGate(
        client: DeviceApi(),
        openExternal: (uri) async {
          opened.add(uri);
          return opened.length <= 2;
        },
        child: const Text('Globe'),
      ),
    );
    await tester.pumpAndSettle();
    for (var attempt = 0; attempt < 3; attempt++) {
      final profile = find.byTooltip('My Account');
      final settings = find.byTooltip('Settings');
      expect(tester.getCenter(profile).dy, tester.getCenter(settings).dy);
      expect(tester.getCenter(profile).dx, lessThan(tester.getCenter(settings).dx));
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(find.text('My Account'), findsNothing);
      expect(find.text('My VPN'), findsNothing);
      final version = find.textContaining('Version ');
      expect(version, findsOneWidget);
      expect(
        tester
            .widget<PopupMenuItem>(
              find.ancestor(
                of: version,
                matching: find.byWidgetPredicate(
                  (widget) => widget is PopupMenuItem,
                ),
              ),
            )
            .enabled,
        isFalse,
      );
      double y(Finder item) => tester.getCenter(item).dy;
      expect(y(find.text('Help Desk')), greaterThan(y(find.text('Logs'))));
      expect(find.text('support@fortisnet.io'), findsNothing);
      expect(y(version), greaterThan(y(find.text('Help Desk'))));
      expect(
        tester.widget<PopupMenuDivider>(find.byType(PopupMenuDivider)).color,
        tester.widget<Text>(version).style!.color,
      );
      await tester.tap(find.text('Help Desk'));
      await tester.pumpAndSettle();
      expect(opened, hasLength(attempt));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.text('Globe'), findsNothing);
      expect(find.textContaining('Visit vpn.fortisnet.io'), findsOneWidget);
      expect(find.text('support@fortisnet.io'), findsOneWidget);
      final web = attempt == 0;
      await tester.tap(find.text(web ? 'Visit website' : 'Send email'));
      await tester.pumpAndSettle();
      expect(
        opened.last.toString(),
        web ? 'https://vpn.fortisnet.io/' : 'mailto:support@fortisnet.io',
      );
      expect(find.text('Help Desk'), findsOneWidget);
      if (attempt < 2) {
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('Globe'), findsOneWidget);
      }
    }
    expect(find.textContaining('Could not open an email app'), findsOneWidget);
    await tester.tap(find.text('Visit website'));
    await tester.pumpAndSettle();
    expect(find.text('https://vpn.fortisnet.io/'), findsOneWidget);
    expect(find.textContaining('Could not open a browser'), findsOneWidget);
    expect(find.byIcon(Icons.copy_outlined), findsNWidgets(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Globe'), findsOneWidget);
  });

  testWidgets('Help Desk scrolls at large text and permits Back while opening', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 560);
    addTearDown(t.view.reset);
    final launch = Completer<void>();
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(body: Builder(builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => HelpDeskPage(openExternal: (_) => launch.future),
          )),
          child: const Text('Open'),
        ))),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Visit website'), 150);
    await t.pumpAndSettle();
    await t.tap(find.text('Visit website'));
    await t.pumpAndSettle();
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    launch.completeError(Exception('No browser'));
    await t.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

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

  test('introduction comes from the current device offer',(){
    expect(signupPeriod({'deviceFirst':true,'free':{'firstMinutes':60}}),'1 hour');
    expect(signupPeriod({'deviceFirst':true,'free':{'firstMinutes':90}}),'90 min');
    expect(signupPeriod({'deviceFirst':true,'free':{'firstMinutes':0}}),isNull);
    expect(signupPeriod({'free':{'firstMinutes':60}}),isNull);
  });
  testWidgets(
    'profile fills the route, resizes and returns to the same dashboard',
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
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Advanced'), findsNothing);
      expect(find.text('Manual device setup'), findsNothing);
      await tester.tap(find.text('Logs'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Save visible logs'), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.element(find.text('Globe')), same(globe));
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Hide public IP'), findsOneWidget);
      expect(find.text('Privacy'), findsNothing);
      expect(find.text('Terms'), findsNothing);
      expect(find.text('Continue and sign in'), findsNothing);
      expect(find.byType(Drawer), findsNothing);
      expect(find.text('Manual device setup'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('My Account'));
      await tester.pumpAndSettle();
      final profile = find.byKey(const ValueKey('profile-page'));
      expect(find.byType(Drawer), findsNothing);
      expect(find.text('Globe'), findsNothing);
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.text('Hide public IP'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      for (final width in [1200.0, 640.0, 390.0, 300.0]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpAndSettle();
        expect(tester.getSize(profile).width, width);
        for (final tab in [
          'Subscriptions',
          'Payments',
          'Devices',
        ]) {
          expect(find.text(tab).hitTestable(), findsOneWidget);
        }
        expect(tester.getTopRight(profile).dx, width);
        expect(tester.element(find.text('Globe', skipOffstage: false)), same(globe));
      }
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(profile, findsNothing);
      expect(tester.element(find.text('Globe')), same(globe));
    },
  );

  test('signup trial uses one server deadline and shows the final day', () {
    final now = DateTime.utc(2030);
    final plan = AccountPlan.fromJson({
      'sources':['trial'],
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
  testWidgets('opening and pulling each account tab fetches current data', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = DeviceApi();
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'vpnonly',
    });
    await tester.pumpWidget(
      AccountGate(client: api, child: const Text('Globe')),
    );
    await tester.pumpAndSettle();
    var reads = api.reads;
    Future<void> open() async {
      await tester.tap(find.byTooltip('My Account'));
      await tester.pumpAndSettle();
      expect(api.reads, ++reads);
      expect(find.text('Refresh account'), findsNothing);
    }

    await open();
    for (final tab in ['Subscriptions', 'Payments', 'Devices']) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(find.text('Back to VPN'), findsNothing);
      expect(find.byType(BackButton).hitTestable(), findsOneWidget);
      expect(api.reads, reads);
      if (tab == 'Payments') {
        expect(api.receiptReads, 1);
        expect(find.text('No Payments'), findsOneWidget);
        expect(find.text('VPN payment history'), findsNothing);
        final icon = find.byIcon(Icons.receipt_long_outlined);
        final viewport = tester.getCenter(find.byType(RefreshIndicator));
        expect(tester.getCenter(icon).dx, viewport.dx);
        expect(tester.getCenter(icon).dy, lessThan(viewport.dy));
        expect(
          tester.getCenter(find.text('No Payments')).dy,
          greaterThan(viewport.dy),
        );
      }
      final slot = find.byKey(const ValueKey('account-refresh-slot'));
      final progress = find.descendant(
        of: slot,
        matching: find.byType(LinearProgressIndicator),
      );
      final body = find.byType(RefreshIndicator);
      final initial = tester.getRect(body);
      final bar = tester.getRect(slot);
      expect(bar.width, tester.getSize(body).width);
      expect(
        bar.top,
        tester.getBottomLeft(find.byType(SectionTabs)).dy,
      );
      expect(bar.bottom, initial.top);
      expect(progress, findsNothing);
      api.pendingRead = Completer<void>();
      api.label = 'Updated phone';
      await tester.drag(
        find.byType(RefreshIndicator),
        const Offset(0, 420),
        kind: tab == 'Devices'
            ? PointerDeviceKind.mouse
            : PointerDeviceKind.touch,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(tester.getRect(progress), bar, reason: tab);
      expect(tester.getRect(body), initial, reason: tab);
      api.pendingRead!.complete();
      api.pendingRead = null;
      await tester.pumpAndSettle();
      expect(progress, findsNothing);
      expect(tester.getRect(body), initial, reason: tab);
      expect(api.reads, ++reads, reason: tab);
      if (tab == 'Devices') {
        expect(find.byTooltip('Manage Updated phone'), findsOneWidget);
      }
    }
    await tester.tap(find.text('Payments'));
    await tester.pumpAndSettle();
    expect(api.receiptReads, 2, reason: 'First view and pull only');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await open();
    api.receiptsOffline = true;
    expect(api.receiptReads, 2);
    await tester.tap(find.text('Payments'));
    await tester.pumpAndSettle();
    expect(api.receiptReads, 3);
    expect(find.textContaining('Could not load payments'), findsOneWidget);
    expect(find.text('No Payments'), findsNothing);
    api.receiptsOffline = false;
    await tester.drag(find.byType(RefreshIndicator), const Offset(0, 420));
    await tester.pumpAndSettle();
    expect(api.receiptReads, 4);
    expect(find.text('No Payments'), findsOneWidget);
  });

  testWidgets('opening while syncing queues one read for the same session', (
    tester,
  ) async {
    final api = DeviceApi();
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'vpnonly',
    });
    await tester.pumpWidget(
      AccountGate(client: api, child: const Text('Globe')),
    );
    await tester.pumpAndSettle();
    final before = api.reads;
    api.pendingRead = Completer<void>();
    await tester.pump(const Duration(minutes: 2));
    expect(api.reads, before + 1);
    final context = tester.element(find.text('Globe'));
    AccountGate.showAccount(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(api.reads, before + 1);
    await tester.tap(find.text('Payments'));
    await tester.pump();
    expect(api.receiptReads, 0);
    api.pendingRead!.complete();
    await tester.pumpAndSettle();
    expect(api.reads, before + 2);
    expect(api.receiptReads, 1);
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
      await click(find.byTooltip('My Account'));
    }
    expect(find.text('This device'), findsNothing);
    await click(find.text('Manage Apple subscription'));
    expect(opened?.host, 'apps.apple.com');
    await click(find.text('Devices'));
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('1 / 3 connections reserved'), findsOneWidget);
    expect(find.textContaining('Devices ·'), findsNothing);
    expect(find.textContaining('Device limit reached'), findsNothing);
    api.registrationLimit = 1;
    expect(find.text('Manage Apple subscription'), findsNothing);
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
    expect(find.textContaining('Device limit reached'), findsOneWidget);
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
    expect(find.text('No Devices'), findsOneWidget);
    expect(find.textContaining('Device limit reached'), findsNothing);
    expect(find.byIcon(Icons.devices_outlined), findsOneWidget);
    expect(find.textContaining('connections reserved'), findsNothing);
    expect(find.text('Approve another device'), findsOneWidget);
    await click(find.byType(BackButton));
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
