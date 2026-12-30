import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fortis_vpn/ios_vpn.dart';
import 'package:fortis_vpn/palette.dart';
import 'package:fortis_vpn/journey_strings.dart';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/android_lab.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'package:fortis_vpn/resource_sheet.dart';
import 'package:fortis_vpn/statistics_panel.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/resource_history.dart';
import 'package:material_ui/material_ui.dart';

import 'direct_product.dart';
import 'mobile_lifecycle.dart';
import 'manual_setup.dart';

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
  String cog = 'Settings',
}) async {
  if (label == 'Manual device setup' ||
      label == 'Ręczna konfiguracja urządzenia') {
    return openManualSetup(t, polish: cog == 'Ustawienia');
  }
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
    ResourceHistory? resources,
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
          footer: (_, _, _) => AppStatsFooter(null, resources: resources),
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

  testWidgets(
    'transfer preview opens My Client directly and closes the overlay',
    (t) async {
      final history = ResourceHistory();
      addTearDown(history.dispose);
      await home(t, resources: history);
      await t.tap(find.byKey(const ValueKey('resource-header')));
      await t.pumpAndSettle();
      expect(find.text('Data transferred'), findsOneWidget);
      await t.tap(find.byType(ClientTransferPreview));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byType(ClientStatistics), findsOneWidget);
      expect(find.byType(NetworkGlobe), findsNothing);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.byType(ResourceCharts), findsNothing);
      expect(find.byKey(const ValueKey('resource-backdrop')), findsNothing);
      await open(t, 'Statistics');
      expect(find.byType(NetworkGlobe), findsOneWidget);
      expect(find.byType(ClientStatistics), findsNothing);
    },
  );

  testWidgets('only My Client shows live protection in Statistics', (t) async {
    await home(t);
    await open(t, 'Statistics');
    final ctx = t.element(find.byType(NetworkGlobe));
    AccountGate.reportProtection(ctx, true, disconnected: false);
    await t.pumpAndSettle();
    expect(find.text('You are protected'), findsNothing);
    expect(t.widget<AppBar>(find.byType(AppBar)).bottom, isNull);
    await t.tap(find.text('My Client'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('You are protected'), findsOneWidget);
    AccountGate.reportProtection(ctx, false, disconnected: true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('VPN disconnected'), findsOneWidget);
    await t.tap(find.text('The Globe'));
    await t.pumpAndSettle();
    expect(find.text('VPN disconnected'), findsNothing);
  });

  testWidgets(
    'footer margins match and swiping preserves the separate account action',
    (t) async {
      final history = ResourceHistory();
      addTearDown(history.dispose);
      await home(t, resources: history);
      final cpu = find.descendant(
        of: find.byKey(const ValueKey('resource-header')),
        matching: find.textContaining('CPU  '),
      );
      final account = find.text('Not signed in');
      expect(t.getTopLeft(cpu).dx, 12);
      expect(390 - t.getTopRight(account).dx, closeTo(12, 1));
      expect(t.getTopLeft(find.textContaining('Memory  ')).dx, lessThan(110));
      await t.drag(cpu, const Offset(0, 60));
      await t.pumpAndSettle();
      expect(find.byType(ResourceCharts), findsNothing);
      await t.drag(cpu, const Offset(0, -90));
      await t.pumpAndSettle();
      expect(find.byType(ResourceCharts), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('resource-header')));
      await t.pumpAndSettle();
      await t.tap(account);
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(ResourceCharts), findsNothing);
    },
  );

  testWidgets('account gestures never move the slider after a downward drag', (
    t,
  ) async {
    final history = ResourceHistory();
    addTearDown(history.dispose);
    await home(t, resources: history);
    final header = find.byKey(const ValueKey('resource-header'));
    final account = find.text('Not signed in');
    final closed = t.getTopLeft(header);
    await t.tap(header);
    await t.pumpAndSettle();
    await t.drag(header, const Offset(0, 210));
    await t.pumpAndSettle();
    expect(t.getTopLeft(header), closed);
    await t.tap(account);
    await t.pumpAndSettle();
    expect(find.text('Sign in to FortisNet?'), findsOneWidget);
    expect(find.byType(ResourceCharts, skipOffstage: false), findsNothing);
    await t.tap(find.text('Not now'));
    await t.pumpAndSettle();
    await t.drag(account, const Offset(0, -110));
    await t.pumpAndSettle();
    expect(t.getTopLeft(header), closed);
    expect(find.byType(ResourceCharts), findsNothing);
  });

  testWidgets('server search uses the card gap below Quick Connect', (t) async {
    await home(t);
    final button = find.widgetWithText(FilledButton, 'Quick Connect');
    final field = find.byKey(const ValueKey('server-search-row'));
    expect(
      t.getTopLeft(field).dy - t.getBottomLeft(button).dy,
      AppTheme.cardGap(t.element(field)),
    );
  });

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
    expect(find.byKey(const ValueKey('profile-page')), findsNothing);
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
      expect(find.text('VPN disconnected'), findsNothing);
      AccountGate.showAccount(ctx);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('profile-page')), findsOneWidget);
      expect(find.byType(BackButton).hitTestable(), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(NetworkGlobe), findsOneWidget);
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
    expect(find.byKey(const ValueKey('statistics-grip')), findsOneWidget);
    await t.tap(find.text('Show in servers'));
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
      await open(t, 'Manual device setup');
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
    await t.tap(find.byTooltip('Moje konto'));
    await t.pumpAndSettle();
    expect(find.text('Dostęp'), findsOneWidget);
    expect(find.text('Płatności'), findsNothing);
    await t.tap(find.text('Urządzenia'));
    await t.pumpAndSettle();
    expect(find.text('To urządzenie'), findsOneWidget);
    expect(find.text('Przejdź do logowania'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await open(t, 'Ustawienia', cog: 'Ustawienia');
    expect(find.text('Ukryj publiczny adres IP'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await open(t, 'O nas', cog: 'Ustawienia');
    expect(find.text('Czytaj więcej'), findsNWidgets(2));
    expect(find.text('Prywatność'), findsOneWidget);
    expect(find.text('Warunki'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await open(t, 'Statystyki', cog: 'Ustawienia');
    expect(find.text('Sieć'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await open(t, 'Ręczna konfiguracja urządzenia', cog: 'Ustawienia');
    expect(find.text('Enrollment controls'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await open(t, 'Dzienniki', cog: 'Ustawienia');
    await t.pumpAndSettle();
    expect(find.byTooltip('Zapisz widoczne wpisy'), findsOneWidget);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('profile-page')), findsNothing);
  });
  testWidgets('Android rechecks blocking after wake without reusing a stale answer', (t) async {
    const channel = MethodChannel('fortiswire/android');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var policy = 'optional';
    var opens = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return 'managed';
      if (call.method == 'protectionPolicy') return policy;
      if (call.method == 'vpnSettings') { opens++; return true; }
      if (call.method == 'status') return 'active/1/aes128/1/10/20/192.0.2.1/q:0:4';
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(AccountGate(client: _Offers(), withheld: () async => false,
      child: AndroidLab(checkExit: (_) async => ExitEvidence.matched)));
    await t.pumpAndSettle();
    expect(find.text('You are protected'), findsNothing);
    expect(find.textContaining('Some Android services'), findsOneWidget);
    await t.ensureVisible(find.text('Android VPN settings').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Android VPN settings').first);
    await t.pump();
    expect(opens, 1);
    for (final next in ['continuous', 'alwaysOn', 'continuous', 'unknown']) {
      backgroundApp(t);
      await t.pump();
      policy = next;
      foregroundApp(t);
      await t.pumpAndSettle();
      expect(find.text('You are protected'), findsNothing);
      expect(find.text('VPN connected'), findsWidgets);
      expect(find.textContaining('Some Android services'), next == 'continuous' ? findsNothing : findsOneWidget);
    }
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
    await open(t, 'Manual device setup');
    await t.enterText(find.byType(TextField), 'private invitation');
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await open(t, 'Manual device setup');
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('Android keeps Connect pending during VPN consent', (t) async {
    const channel = MethodChannel('fortiswire/android');
    final messenger = t.binding.defaultBinaryMessenger;
    final reply = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return 'app';
      if (call.method == 'connect') return reply.future;
      return 'down';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: AndroidLab())));
    await t.pumpAndSettle();
    TabletVpn dashboard() => t.widget<MobileDashboard>(find.byType(MobileDashboard)).tablet!;
    dashboard().connect('192.0.2.1');
    await t.pump();
    expect(dashboard().busy, isTrue);
    reply.complete('down');
    await t.pumpAndSettle();
    expect(dashboard().busy, isFalse);
  });

  testWidgets('Android checks protection until native status arrives', (t) async {
    const channel = MethodChannel('fortiswire/android');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final reply = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return 'app';
      if (call.method == 'status') return reply.future;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(AccountGate(client: _Offers(), withheld: () async => false, child: const AndroidLab()));
    await t.pumpAndSettle();
    expect(find.text('Checking protection…'), findsWidgets);
    expect(find.text('VPN disconnected'), findsNothing);
    reply.complete('down');
    await t.pumpAndSettle();
    expect(find.text('VPN disconnected'), findsOneWidget);
  });

  testWidgets('IP popup compares observed addresses without making a request', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 820);
    addTearDown(t.view.reset);
    final connected = ValueNotifier(false);
    addTearDown(connected.dispose);
    var reads = 0;
    await t.pumpWidget(AccountGate(
      client: _Offers(),
      withheld: () async => false,
      child: ValueListenableBuilder(
        valueListenable: connected,
        builder: (_, active, _) => MobileDashboard(
          controls: const [],
          fetch: () async {
            reads++;
            return DirectorySnapshot(active ? '192.0.2.10' : '192.0.2.7', const [
              RegisteredNode('uk', 'London, UK', '192.0.2.10', 1, true),
            ]);
          },
          tablet: TabletVpn(active: active, verified: active, busy: false,
            counterSession: active ? 'existing' : null,
            sessionOrigin: (id, candidate) async {
              expect(candidate, isNull);
              return '192.0.2.7';
            },
            gateway: active ? '192.0.2.10' : null, connect: (_) {}, disconnect: () {}),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final before = reads;
    await t.tap(find.text('Visible IP · 192.0.2.7'));
    await t.pumpAndSettle();
    expect(find.text('192.0.2.7'), findsNWidgets(2));
    expect(find.textContaining('With Fortis VPN off'), findsOneWidget);
    expect(reads, before);
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    connected.value = true;
    await t.pumpAndSettle();
    final after = reads;
    await t.tap(find.text('Visible IP · 192.0.2.10'));
    await t.pumpAndSettle();
    expect(find.text('192.0.2.7'), findsOneWidget);
    expect(find.text('192.0.2.10'), findsOneWidget);
    expect(find.textContaining('Websites you visit through the VPN'), findsOneWidget);
    expect(reads, after);
    backgroundApp(t);
    foregroundApp(t);
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('cold connected launch never invents an origin or claims an unmatched exit', (t) async {
    await home(t, connected: true, width: 320, scale: 2);
    await t.tap(find.text('Visible IP · 192.0.2.7'));
    await t.pumpAndSettle();
    expect(find.text('Not available'), findsOneWidget);
    expect(find.textContaining('We could not confirm'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final hidden in [false, true]) {
    testWidgets('My Client applies hide IP = $hidden', (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.hide-ip.v1': hidden.toString(),
      });
      await home(t, connected: true);
      expect(
        find.text('Visible IP · 192.0.2.7'),
        hidden ? findsNothing : findsOneWidget,
      );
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
    final picker = find.byKey(const ValueKey('statistics-period'));
    expect(t.getSize(picker).height, greaterThanOrEqualTo(48));
    expect(t.getSize(picker).width, greaterThanOrEqualTo(48));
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
      await open(t, 'Manual device setup');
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
    await open(t, 'Manual device setup');
    await t.tap(find.text('Show device ID for revocation'));
    await t.pump();
    expect(sent, isTrue);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    id.complete('3 ${'a' * 64}');
    await t.pumpAndSettle();
    await open(t, 'Manual device setup');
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
      expect(find.byKey(const ValueKey('profile-page')), findsNothing);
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
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(api.reads, 1);
    expect(
      await AccountGate.canForget(t.element(find.byType(MobileDashboard))),
      isFalse,
    );
    api.linked = false;
    backgroundApp(t);
    foregroundApp(t);
    await t.pumpAndSettle();
    expect(api.registrations, 3);
    expect(find.text('Sign in'), findsNothing);
    await t.tap(find.byType(FilledButton).first);
    await confirm();
    await t.pumpAndSettle();
    expect(api.registrations, 4);
  }, skip: !directProduct);
}
