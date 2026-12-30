import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'package:fortis_vpn/connection_intent.dart';
import 'package:fortis_vpn/dashboard_notice.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'automatic_access_test.dart' show Access, WindowApi, identity;
import 'consumer_hardening_test.dart' show open;
import 'mobile_lifecycle.dart';
import 'direct_product.dart';

const directory = DirectorySnapshot('192.0.2.2', [
  RegisteredNode('uk', 'London, UK', '192.0.2.3', 1, true, false, 2),
]);

// The server accepts a bind immediately but the response is in transit
// while the user changes pages or the process loses foreground focus.
class DelayedBind extends AccountClient {
  DelayedBind(this.free) : backend = free ? WindowApi() : Access();
  final bool free;
  final Access backend;
  Object? pinsError;
  Completer<void>? pendingPins;
  int binds = 0;
  final release = Completer<void>();
  @override
  Future<Object?> pins(String? preferred) async {
    if (pinsError case final error?) throw error;
    await pendingPins?.future;
    return backend.pins(preferred);
  }

  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final result = await backend.request(path, body);
    if (path == 'vpn/bind') {
      binds++;
      await release.future;
    }
    if (path == 'vpn' && free) {
      result['deviceAccount'] = {
        'platform': 'ios',
        'assurance': 'local',
        'registeredAt': '2026-01-01T00:00:00Z',
      };
      if (release.isCompleted) {
        result.remove('free');
        result['expires'] = '2099-01-01T00:00:00Z';
      }
    }
    return result;
  }
}

class Registering extends WindowApi {
  final finish = Completer<void>();
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'vpn/offer') {
      return {
        'deviceFirst': true,
        'devicePlatforms': [Platform.operatingSystem],
        'free': {'firstMinutes': 60},
      };
    }
    if (path == 'vpn/device/begin') {
      return {'challenge': 'A' * 43, 'attestation': 'local'};
    }
    if (path == 'vpn/device/finish') {
      events.add(path);
      await finish.future;
      return {'service': 'vpn', 'session': 'G' * 43};
    }
    final data = await super.request(path, body);
    if (path == 'vpn') {
      data['deviceAccount'] = {
        'platform': 'ios',
        'assurance': 'local',
        'registeredAt': '2026-01-01T00:00:00Z',
      };
    }
    return data;
  }
}

class CoolingDown extends Access {
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final result = await super.request(path, body);
    if (path == 'vpn') {
      result.remove('expires');
      result['free'] = {
        'state': 'waiting',
        'nextAt': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 2))
            .toIso8601String(),
        'minutes': 15,
        'everyMinutes': 180,
      };
    }
    return result;
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('a later frame cannot launch a cancelled or replaced tap', () async {
    final intent = ConnectionIntent();
    var runs = 0;
    intent.replace(() => runs++);
    intent.submit('session', 'owner');
    intent.installed('session', 'owner');
    expect(intent.matches('other', 'owner'), false);
    expect(intent.matches('session', 'other'), false);
    final frame = Completer<void>();
    final dispatch = intent.dispatch(
      frame: () => frame.future,
      foreground: () => true,
      valid: () => true,
    );
    intent.replace(() => runs++);
    frame.complete();
    await dispatch;
    expect(runs, 0);
    expect(intent.pending, true);
    expect(intent.submitted, false);
  });
  for (final free in [true, false]) {
    for (final route in [
      'Home',
      'Logs',
      'Statistics',
      'Manual device setup',
      'Background',
      'Session changed',
      if (free) ...[
        'Setup denied',
        'Rejected catalogue',
        'Offline catalogue',
        'Statistics during pins',
      ],
    ]) {
      testWidgets('submitted bind free=$free, $route', (t) async {
        final device = base64Encode(identity);
        FlutterSecureStorage.setMockInitialValues({
          'fortis.vpn.session.v1': 'fixture',
          ...savedBinding(device),
        });
        final api = DelayedBind(free);
        if (route == 'Statistics during pins') {
          api.pendingPins = Completer<void>();
        }
        api.pinsError = switch (route) {
          'Rejected catalogue' => const FormatException(
            'Invalid gateway trust update',
          ),
          'Offline catalogue' => const SocketException('offline'),
          _ => null,
        };
        final store = ProductStore();
        final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
        final messenger = t.binding.defaultBinaryMessenger;
        var approvals = 0;
        var settings = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'openAppSettings') return ++settings > 1;
          if (call.method == 'prepareVpn') {
            approvals++;
            return route == 'Setup denied' && approvals < 3 ? 'denied' : 'ok';
          }
          if (call.method == 'bundledIssuer') return 'fixture';
          if (call.method == 'accountProof') {
            return {'device': device, 'proof': 'fixture'};
          }
          return store.call(call);
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final started = <String>[];
        await t.pumpWidget(
          AccountGate(
            client: api,
            withheld: () async => false,
            child: MobileDashboard(
              controls: const [],
              fetch: () async => directory,
              tablet: TabletVpn(
                active: false,
                busy: false,
                connect: started.add,
                disconnect: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Quick Connect'));
        if (free) {
          await t.pumpAndSettle();
          expect(api.binds, 0);
          expect(find.text('Use 15 min free?'), findsOneWidget);
          await t.tap(find.widgetWithText(FilledButton, 'Connect').last);
          await t.pumpAndSettle();
        }
        if (route == 'Setup denied') {
          final card = find.byType(DashboardNotice);
          expect(card, findsOneWidget);
          expect(t.widget<DashboardNotice>(card).kind, NoticeKind.warning);
          expect(
            find.text(
              'Allow VPN setup before connecting. No free time was used.',
            ),
            findsOneWidget,
          );
          expect(
            t.getBottomLeft(card).dy,
            lessThanOrEqualTo(t.getTopLeft(find.byType(ServerAtlas)).dy),
          );
          expect(settings, 0);
          await t.tap(find.text('Open app settings'));
          await t.pumpAndSettle();
          expect(find.text('Could not open app settings.'), findsOneWidget);
          await t.tap(find.text('Open app settings'));
          await t.pumpAndSettle();
          expect(settings, 2);
          expect(approvals, 1);
          await t.tap(find.text('Allow VPN setup'));
          await t.pumpAndSettle();
          expect(card, findsOneWidget);
          await t.tap(find.text('Allow VPN setup'));
          await t.pumpAndSettle();
          expect(card, findsNothing);
          expect(approvals, 3);
          expect(api.binds, 0);
          expect(started, isEmpty);
          return;
        }
        if (api.pendingPins case final pending?) {
          await open(t, 'Statistics');
          pending.complete();
          await t.pumpAndSettle();
          await t.pageBack();
          await t.pumpAndSettle();
          expect(
            find.textContaining('Tap Connect to continue'),
            findsOneWidget,
          );
          expect(api.binds, 0);
          expect(started, isEmpty);
          return;
        }
        if (api.pinsError != null) {
          await t.pumpAndSettle();
          expect(
            find.textContaining(
              api.pinsError is FormatException
                  ? 'Secure update failed'
                  : 'Check connectivity',
            ),
            findsOneWidget,
          );
          expect(api.binds, 0);
          expect(store.installs, 0);
          expect(started, isEmpty);
          return;
        }
        await t.pump();
        expect(api.binds, 1);
        if (route == 'Statistics' ||
            route == 'Manual device setup' ||
            route == 'Logs') {
          await open(t, route);
        }
        if (route == 'Background') {
          backgroundApp(t);
        }
        if (route == 'Session changed') api.session = 'changed';
        api.release.complete();
        await t.pump();
        if (route == 'Background') {
          expect(started, isEmpty);
          foregroundApp(t);
        }
        await t.pumpAndSettle();
        expect(started, route == 'Session changed' ? [] : ['192.0.2.3']);
        expect(store.installs, route == 'Session changed' ? 0 : 1);
        expect(api.binds, 1);
      }, skip: !directProduct);
    }
  }
  for (final size in [
    const Size(320, 568),
    const Size(375, 667),
    const Size(390, 844),
    const Size(844, 390),
    const Size(820, 1180),
    const Size(1180, 820),
    const Size(960, 610),
    const Size(841, 673),
    const Size(1024, 768),
  ]) {
    for (final scale in [1.0, 1.12, 1.24, 1.3, 1.4, 1.5, 2.0, 3.0]) {
      testWidgets('Disconnect remains actionable at $size, $scale', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        if (size.shortestSide > 600) {
          t.view.padding = const FakeViewPadding(top: 24, bottom: 20);
        }
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        var stopped = false;
        final history = TrafficHistory();
        await t.pumpWidget(
          AccountGate(
            client: Access(),
            child: MobileDashboard(
              controls: const [],
              fetch: () async => directory,
              footer: (_, _, _) =>
                  AppStatsFooter(history, gateway: '192.0.2.3'),
              tablet: TabletVpn(
                active: true,
                verified: true,
                gateway: '192.0.2.3',
                message: scale == 1.0 ? 'Protected · Verified exit · 192.0.2.3' : 'Protected',
                busy: false,
                connect: (_) {},
                disconnect: () => stopped = true,
              ),
            ),
          ),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.textContaining('Verified exit'), findsNothing);
        expect(find.text('Protected'), findsNothing);
        final button = find.text('Disconnect');
        await t.ensureVisible(button);
        await t.pump();
        await t.tap(button.hitTestable());
        expect(stopped, true);
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets('pending checkout remains actionable during a cooldown', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'fixture',
      ...savedBinding(base64Encode(identity)),
    });
    final api = CoolingDown()..state = 'pending';
    await t.pumpWidget(
      AccountGate(
        client: api,
        child: MobileDashboard(
          controls: const [],
          fetch: () async => directory,
          tablet: TabletVpn(
            active: false,
            busy: false,
            connect: (_) => fail('waiting'),
            disconnect: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Check payment'));
    await t.pumpAndSettle();
    expect(api.checks, 1);
    expect(api.binds, 0);
  });
  testWidgets('cooldown has a disabled button and no profile page', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'fixture',
      ...savedBinding(base64Encode(identity)),
    });
    final api = CoolingDown();
    await t.pumpWidget(
      AccountGate(
        client: api,
        child: MobileDashboard(
          controls: const [],
          fetch: () async => directory,
          tablet: TabletVpn(
            active: false,
            busy: false,
            connect: (_) => fail('waiting'),
            disconnect: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('Next free'), findsOneWidget);
    final button = find.widgetWithText(FilledButton, 'Waiting for free access');
    expect(t.widget<FilledButton>(button).onPressed, isNull);
    await t.tap(find.text('United Kingdom'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('profile-page')), findsNothing);
    expect(api.binds, 0);
  });
  for (final route in ['Background', 'Statistics', 'Manual device setup']) {
    testWidgets(
      '$route during registration saves identity but needs a new tap',
      (t) async {
        final device = base64Encode(identity);
        FlutterSecureStorage.setMockInitialValues(savedBinding(device));
        final api = Registering();
        final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
        final messenger = t.binding.defaultBinaryMessenger;
        var permissions = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'accountProof') {
            return {'device': device, 'proof': 'fixture'};
          }
          if (call.method == 'prepareVpn') permissions++;
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await t.pumpWidget(
          AccountGate(
            client: api,
            withheld: () async => false,
            child: MobileDashboard(
              controls: const [],
              fetch: () async => directory,
              tablet: TabletVpn(
                active: false,
                busy: false,
                connect: (_) => fail('unexpected start'),
                disconnect: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byType(FilledButton).first);
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(FilledButton, 'Connect').last);
        await t.pumpAndSettle();
        expect(api.events, contains('vpn/device/finish'));
        if (route == 'Background') {
          backgroundApp(t);
        } else {
          await open(t, route);
        }
        api.finish.complete();
        await t.pumpAndSettle();
        if (route == 'Background') {
          foregroundApp(t);
        } else {
          await t.pageBack();
        }
        await t.pumpAndSettle();
        expect(find.textContaining('Tap Connect to continue'), findsOneWidget);
        expect(api.session, 'G' * 43);
        expect(permissions, 0);
        expect(api.binds, 0);
      },
      skip: !directProduct,
    );
  }
  testWidgets('offline cold start retries the directory without connecting', (
    t,
  ) async {
    var attempts = 0;
    await t.pumpWidget(
      AccountGate(
        client: Access(),
        child: MobileDashboard(
          controls: const [],
          fetch: () async {
            if (++attempts == 1) throw const SocketException('offline');
            return directory;
          },
          tablet: TabletVpn(
            active: false,
            busy: false,
            connect: (_) => fail('no explicit tap'),
            disconnect: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(attempts, 1);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('United Kingdom'), findsOneWidget);
  });
}
