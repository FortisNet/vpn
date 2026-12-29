import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fortis_vpn/ios_vpn.dart';
import 'package:fortis_vpn/journey_strings.dart';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/android_lab.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:material_ui/material_ui.dart';

import 'direct_product.dart';

class _Offers extends AccountClient {
  final offer = Completer<Map<String, dynamic>>();
  int reads = 0, registrations = 0;
  bool linked = false;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) {
    if (path == 'vpn/device/begin') {
      registrations++;
      if (linked) {
        return Future.error(
          const AccountFailure('Device already linked.', 'already_linked'),
        );
      }
      return Future.error(
        const AccountFailure('Device verification unavailable. Try again.'),
      );
    }
    expect(path, 'vpn/offer');
    reads++;
    return offer.future;
  }
}

Future<void> open(
  WidgetTester t,
  String label, {
  String cog = 'Account and logs',
}) async {
  await t.tap(find.byTooltip(cog));
  await t.pumpAndSettle();
  await t.tap(find.text(label));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  Future<_Offers> home(
    WidgetTester t, {
    double width = 390,
    double scale = 1,
    bool connected = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 820);
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final api = _Offers();
    await t.pumpWidget(
      AccountGate(
        client: api,
        withheld: () async => false,
        child: MobileDashboard(
          controls: const [Text('Controls')],
          enrollment: const [Text('Enrollment controls')],
          footer: (_, _, _) => const AppStatsFooter(null),
          fetch: () async => const DirectorySnapshot('192.0.2.7', [
            RegisteredNode('uk', 'London, UK', '192.0.2.10', 1, true, false, 2),
          ]),
          tablet: TabletVpn(
            active: connected,
            verified: connected,
            gateway: connected ? "192.0.2.10" : null,
            busy: false,
            connect: (_) => fail('unexpected tunnel'),
            disconnect: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    return api;
  }

  testWidgets('unavailable offer keeps Connect retryable without login', (
    t,
  ) async {
    final api = await home(t);
    await t.tap(find.text('Quick Connect'));
    await t.pump();
    expect(api.reads, 1);
    api.offer.completeError(const AccountFailure('503'));
    await t.pumpAndSettle();
    expect(find.textContaining('Could not check free access'), findsOneWidget);
    expect(find.text('Sign in to connect'), findsNothing);
    expect(find.byType(Drawer), findsNothing);
    await t.tap(find.text('Retry connection'));
    await t.pumpAndSettle();
    expect(api.reads, 2);
  }, skip: !directProduct);

  testWidgets(
    'leaving home cancels delayed offer and account opens above Statistics',
    (t) async {
      final api = await home(t);
      await t.tap(find.text('Quick Connect'));
      await t.pump();
      await open(t, 'Statistics');
      api.offer.completeError(const AccountFailure('503'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      final ctx = t.element(find.byType(NetworkGlobe));
      AccountGate.reportProtection(ctx, true, disconnected: false);
      await t.pumpAndSettle();
      AccountGate.reportProtection(ctx, false, disconnected: true);
      await t.pumpAndSettle();
      expect(find.text('VPN disconnected'), findsOneWidget);
      AccountGate.showAccount(ctx);
      await t.pumpAndSettle();
      expect(find.byTooltip('Close account').hitTestable(), findsOneWidget);
    },
    skip: !directProduct,
  );

  testWidgets('guest selection names city and never starts VPN', (t) async {
    final api = await home(t);
    await t.tap(find.text('Quick Connect'));
    await t.pump();
    await open(t, 'Statistics');
    api.offer.complete({
      'deviceFirst': true,
      'devicePlatforms': [Platform.operatingSystem],
      'free': {'firstMinutes': 60},
    });
    await t.pumpAndSettle();
    final globe = t.widget<NetworkGlobe>(find.byType(NetworkGlobe));
    globe.onSelect(globe.nodes.first);
    await t.pumpAndSettle();
    expect(find.text('Connect to London'), findsOneWidget);
  }, skip: !directProduct);

  for (final width in [320.0, 390.0]) {
    testWidgets('phone $width supports doubled text', (t) async {
      await home(t, width: width, scale: 2);
      await t.tap(find.text('Not signed in'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Not now'));
      await t.tap(find.text('Not now'));
      await t.pumpAndSettle();
      await open(t, 'Statistics');
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await open(t, 'Device enrollment');
      expect(find.text('Enrollment controls'), findsOneWidget);
    });
  }
  test('Polish device, reservation and registration actions', () {
    const text = JourneyStrings(Locale('pl'));
    expect(text.localize('No reservation'), 'Brak rezerwacji');
    expect(text.localize('Reserved until'), 'Rezerwacja do');
    expect(text.localize('Create recovery code'), 'Utwórz kod odzyskiwania');
    expect(text.localize('Rename device'), 'Zmień nazwę urządzenia');
    expect(text.localize('Check payment'), 'Sprawdź płatność');
    expect(
      text.localize('Tap Connect to continue. No free time was used.'),
      contains('Połącz'),
    );
  });
  testWidgets('Polish mobile navigation', (t) async {
    t.platformDispatcher.localesTestValue = const [Locale('pl')];
    addTearDown(t.platformDispatcher.clearLocalesTestValue);
    await home(t);
    await t.tap(find.text('Niezalogowany'));
    await t.pumpAndSettle();
    await t.tap(find.text('Nie teraz'));
    await t.pumpAndSettle();
    await open(t, 'Moje konto', cog: 'Konto i dzienniki');
    expect(find.text('Chroń swoje połączenie'), findsOneWidget);
    expect(find.text('Przejdź do logowania'), findsOneWidget);
    await t.tap(find.text('Ustawienia'));
    await t.pumpAndSettle();
    expect(find.text('Ukryj publiczny adres IP'), findsOneWidget);
    await t.tap(find.byTooltip('Zamknij panel konta'));
    await t.pumpAndSettle();
    await open(t, 'Statystyki', cog: 'Konto i dzienniki');
    expect(find.text('Sieć'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await open(t, 'Rejestracja urządzenia', cog: 'Konto i dzienniki');
  });
  testWidgets('tablet retains both panels', (t) async {
    await home(t, width: 1180);
    expect(find.byType(NetworkGlobe), findsOneWidget);
    await t.tap(find.text('Device'));
    await t.pumpAndSettle();
    expect(find.text('Controls'), findsOneWidget);
  });
  testWidgets('manual enrollment clears input on back', (t) async {
    const channel = MethodChannel('fortiswire/android');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'scope' ? 'unconfigured' : 'down',
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(
      AccountGate(client: _Offers(), child: const AndroidLab()),
    );
    await t.pumpAndSettle();
    await open(t, 'Device enrollment');
    await t.enterText(find.byType(TextField), 'private invitation');
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await open(t, 'Device enrollment');
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  for (final hidden in [false, true]) {
    testWidgets('My Client applies hide IP = $hidden', (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.hide-ip.v1': hidden.toString(),
      });
      await home(t, connected: true);
      await open(t, 'Statistics');
      await t.tap(find.text('My Client'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('192.0.2.10'), hidden ? findsNothing : findsOneWidget);
    });
  }
  testWidgets('markers and time controls have 48 point targets', (t) async {
    await home(t);
    await open(t, 'Statistics');
    expect(
      t.getSize(find.byKey(const ValueKey('globe-node-uk'))),
      const Size.square(48),
    );
    await t.tap(find.text('The network'));
    await t.pumpAndSettle();
    final periods = find.byType(ChoiceChip);
    expect(periods, findsWidgets);
    for (final chip in periods.evaluate()) {
      expect(chip.size!.height, greaterThanOrEqualTo(48));
      expect(chip.size!.width, greaterThanOrEqualTo(48));
    }
  });
  testWidgets(
    'Android failed removal does not suggest checking an invitation',
    (t) async {
      const channel = MethodChannel('fortiswire/android');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'scope' ? 'managed' : 'down',
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        AccountGate(client: _Offers(), child: const AndroidLab()),
      );
      await t.pumpAndSettle();
      await open(t, 'Device enrollment');
      await t.tap(find.text('Forget this device'));
      await t.pumpAndSettle();
      await t.tap(find.text('Remove'));
      await t.pumpAndSettle();
      expect(
        find.textContaining('Could not remove device credentials'),
        findsOneWidget,
      );
    },
  );
  testWidgets('iOS ignores a device ID delivered after leaving enrollment', (
    t,
  ) async {
    const channel = MethodChannel('fortiswire/ios');
    final messenger = t.binding.defaultBinaryMessenger;
    final id = Completer<String>();
    var sent = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'revocationID') {
        sent = true;
        return id.future;
      }
      return 'disconnected';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(
      AccountGate(client: _Offers(), child: const IosVpnApp()),
    );
    await t.pumpAndSettle();
    await open(t, 'Device enrollment');
    await t.tap(find.text('Show device ID for revocation'));
    await t.pump();
    expect(sent, isTrue);
    await t.pageBack();
    await t.pumpAndSettle();
    id.complete('3 ${'a' * 64}');
    await t.pumpAndSettle();
    await open(t, 'Device enrollment');
    expect(find.text('a' * 64), findsNothing);
    expect(find.textContaining('Slot 3'), findsNothing);
  });

  testWidgets(
    'free offer is on demand for Quick Connect and country, Cancel spends nothing',
    (t) async {
      final api = await home(t);
      api.offer.complete({
        'deviceFirst': true,
        'devicePlatforms': [Platform.operatingSystem],
        'free': {'firstMinutes': 60, 'minutes': 15, 'everyMinutes': 180},
      });
      await t.pumpAndSettle();
      expect(find.textContaining('Eligible new devices'), findsNothing);
      for (final action in ['Quick Connect', 'United Kingdom', 'London']) {
        if (action == 'London') {
          await t.tap(find.byTooltip('Expand United Kingdom'));
          await t.pumpAndSettle();
        }
        expect(find.text(action), findsOneWidget, reason: action);
        await t.tap(find.text(action));
        await t.pumpAndSettle();
        expect(find.text('Use 1 hour free?'), findsOneWidget);
        expect(find.textContaining('15 min every 3 hours'), findsOneWidget);
        expect(find.textContaining('not signed in'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(api.registrations, 0);
        expect(find.byType(AlertDialog), findsNothing);
      }
    },
    skip: !directProduct,
  );
  testWidgets('guest registration retries inline using the same installation', (
    t,
  ) async {
    final device = base64Encode(List.filled(91, 1));
    FlutterSecureStorage.setMockInitialValues(savedBinding(device));
    final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'accountProof'
          ? {'device': device, 'proof': 'fixture'}
          : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final api = await home(t);
    api.offer.complete({
      'deviceFirst': true,
      'devicePlatforms': [Platform.operatingSystem],
      'free': {'firstMinutes': 60},
    });
    Future<void> confirm() async {
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Connect').last);
      await t.pumpAndSettle();
    }

    for (final label in ['Quick Connect', 'Retry connection']) {
      await t.tap(find.text(label));
      await confirm();
      await t.pumpAndSettle();
      expect(find.byType(Drawer), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.textContaining('Device verification unavailable'),
        findsOneWidget,
      );
    }
    expect(api.registrations, 2);
    api.linked = true;
    await t.tap(find.text('Retry connection'));
    await confirm();
    await t.pumpAndSettle();
    expect(find.text('Retry connection'), findsNothing);
    await t.tap(find.text('Sign in'));
    await t.pumpAndSettle();
    expect(find.text('Continue and sign in'), findsOneWidget);
    expect(find.text('Set up this device'), findsNothing);
    expect(api.registrations, 3);
    await t.tap(find.byTooltip('Close account'));
    await t.pumpAndSettle();
    expect(api.reads, 1);
    expect(
      await AccountGate.canForget(t.element(find.byType(MobileDashboard))),
      isFalse,
    );
    api.linked = false;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(api.registrations, 3);
    expect(find.text('Sign in'), findsNothing);
    await t.tap(find.byType(FilledButton).first);
    await confirm();
    await t.pumpAndSettle();
    expect(api.registrations, 4);
  }, skip: !directProduct);
}
