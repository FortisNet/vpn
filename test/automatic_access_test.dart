import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/discovery_dashboard.dart';
import 'package:material_ui/material_ui.dart';

import 'direct_product.dart';
import 'guest_checkout_test.dart' show Guest, Store, sku;

import 'package:in_app_purchase/in_app_purchase.dart';

import 'mac_session_test.dart' show FakeWorker;

final identity = List.filled(91, 1);

class Access extends AccountClient with DirectGateway {
  Completer<void>? startup;
  String state = 'active';
  bool autoRenew = false;
  int checks = 0, binds = 0;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    switch (path) {
      case 'vpn/challenge':
        return {'challenge': 'A' * 43};
      case 'vpn/bind':
        binds++;
        return bound(body);
      case 'vpn/payment-status':
        checks++;
        state = 'active';
        return {'checked': 1};
      case 'vpn':
        if (startup != null) await startup!.future;
        return {
          'account': 'A',
          'deviceActions': true,
          'devices': [
            if (state != 'revoked')
              {
                'thisDevice': true,
                'label': 'Test',
                'digest': sha256.convert(identity).toString(),
              },
          ],
          if (state == 'active') 'expires': '2099-01-01T00:00:00Z',
          'access': {
            'version': 1,
            'capabilities': [
              'checkoutActions',
              if (autoRenew) 'certificateRenewal',
            ],
            'canSubscribe': state == 'expired',
            if (state == 'pending') 'checkoutState': 'pending',
            if (state == 'expired')
              'lastPeriod': {
                'kind': 'subscription',
                'end': '2024-01-01T00:00:00Z',
              },
          },
          'commerce': {'subscriptions': true},
      'webCheckout': true,
        };
      default:
        throw StateError(path);
    }
  }
}

class Shop extends Guest with DirectGateway {
  Shop() : super(true, expired: true);
  int binds = 0;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'vpn/challenge') return {'challenge': 'A' * 43};
    if (path == 'vpn/bind') {
      expect(paid, isTrue);
      binds++;
      return bound(body);
    }
    final response = await super.request(path, body);
    if (path == 'vpn') {
      response['deviceActions'] = true;
      response['devices'] = [
        {
          'thisDevice': true,
          'label': 'Test',
          'digest': sha256.convert(identity).toString(),
        },
      ];
    }
    return response;
  }
}

class WindowApi extends Access {
  final events = <String>[];
  bool busy = false;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    events.add(path);
    if (path == 'vpn/bind') {
      expectSync(body?['connect'], true);
      if (busy) {
        throw const AccountFailure(
          'Free access is busy. Try again later. Your free time has not been used.',
        );
      }
      final plan = await super.request('vpn');
      // The fake phone and server deliberately disagree. A fresh free JWT
      // expires on the same server timeline as the window. Mixing in the
      // local date here would trigger a second bind after a successful tap.
      final issuance = bound(body);
      final start =
          DateTime.parse('2030-01-01T10:00:00Z').millisecondsSinceEpoch ~/ 1000;
      issuance['product'].addAll({
        'serverEpoch': start,
        'expires': start + 900,
        'freeUntil': start + 900,
        'freeRemainingMs': 900000,
      });
      return {
        ...issuance,
        'devices': plan['devices'],
        'sources': ['trial'],
        'access': {
          'version': 1,
          'serverTime': '2030-01-01T10:00:00Z',
          'validUntil': '2030-01-01T10:15:00Z',
        },
        'free': {
          'state': 'active',
          'minutes': 15,
          'everyMinutes': 180,
          'endsAt': '2030-01-01T10:15:00Z',
          'nextAt': '2030-01-01T13:00:00Z',
        },
      };
    }
    final result = await super.request(path, body);
    if (path == 'vpn') {
      result.remove('expires');
      result['free'] = {'state': 'ready', 'minutes': 15, 'everyMinutes': 180};
    }
    return result;
  }
}

void main() {
  if (directProduct) {
    for (final scenario in [
      'denied',
      'busy',
      'success',
      'resumed',
      'timeout',
      'changed',
      'cancelled',
    ]) {
      testWidgets('free Connect, permission and request count $scenario', (
        t,
      ) async {
        FlutterSecureStorage.setMockInitialValues({
          'fortis.vpn.session.v1': 'test',
        });
        final delayed = const {
          'resumed',
          'timeout',
          'changed',
          'cancelled',
        }.contains(scenario);
        final permission = Completer<String>();
        final api = WindowApi()..busy = scenario == 'busy';
        final worker = FakeWorker(), product = ProductStore();
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'prepareVpn') {
            api.events.add('permission');
            if (delayed && !permission.isCompleted) return permission.future;
            return scenario == 'denied' ? 'denied' : 'ok';
          }
          if (call.method == 'bundledIssuer') return 'fixture';
          if (call.method == 'accountProof') {
            return {'device': base64Encode(identity), 'proof': 'fixture'};
          }
          return product.call(call);
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await t.pumpWidget(
          AccountGate(
            client: api,
            child: MaterialApp(
              home: DiscoveryDashboard(
                tunnel: worker,
                fetch: () async => const DirectorySnapshot('192.0.2.2', [
                  RegisteredNode('uk', 'London, UK', '192.0.2.3', 1, true),
                ]),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(api.events, ['vpn']);
        expect(find.textContaining('15 min free every'), findsOneWidget);
        await t.tap(find.text('Quick Connect'));
        if (delayed) {
          await t.pump();
          expect(api.events, ['vpn', 'permission']);
          if (scenario == 'changed') api.session = 'different';
          final background = scenario == 'timeout' || scenario == 'resumed';
          if (background) {
            t.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
          }
          permission.complete(scenario == 'cancelled' ? 'cancelled' : 'ok');
          await t.pump();
          await t.pump(
            Duration(milliseconds: scenario == 'timeout' ? 2100 : 500),
          );
          expect(api.events, isNot(contains('vpn/challenge')));
          if (background) {
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          }
          await t.pumpAndSettle();
          if (scenario == 'timeout') {
            expect(api.events, isNot(contains('vpn/bind')));
            await t.tap(find.text('Quick Connect'));
            await t.pumpAndSettle();
          }
          final approved = scenario == 'resumed' || scenario == 'timeout';
          expect(
            api.events.where((e) => e == 'vpn/challenge').length,
            approved ? 1 : 0,
          );
          expect(
            api.events.where((e) => e == 'vpn/bind').length,
            approved ? 1 : 0,
          );
          expect(worker.starts, approved ? 1 : 0);
          await t.pumpWidget(const SizedBox.shrink());
          return;
        }
        await t.pumpAndSettle();
        expect(api.events, [
          'vpn',
          'permission',
          if (scenario != 'denied') ...['vpn/challenge', 'vpn/bind'],
        ]);
        expect(product.installs, scenario == 'success' ? 1 : 0);
        expect(worker.starts, scenario == 'success' ? 1 : 0);
        if (scenario == 'success') {
          expect(find.textContaining('free left'), findsOneWidget);
          await t.pump(const Duration(seconds: 5));
          expect(api.events.length, 4);
        }
        await t.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  for (final background in [false, true]) {
    testWidgets('Quick Connect during startup, background=$background', (
      t,
    ) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'test',
      });
      final api = Access()..startup = Completer<void>();
      final worker = FakeWorker(), product = ProductStore();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      messenger.setMockMethodCallHandler(channel, (c) async {
        return switch (c.method) {
          'bundledIssuer' => 'fixture',
          'accountProof' => {
            'device': base64Encode(identity),
            'proof': 'fixture',
          },
          _ => product.call(c),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        AccountGate(
          client: api,
          child: MaterialApp(
            home: DiscoveryDashboard(
              tunnel: worker,
              fetch: () async => const DirectorySnapshot('192.0.2.2', [
                RegisteredNode('uk', 'London, UK', '192.0.2.3', 1, true),
              ]),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Quick Connect'));
      await t.pump();
      expect(worker.peer, isNull);
      expect(find.text('Preparing FortisWire'), findsOneWidget);
      if (background) {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          t.binding.handleAppLifecycleStateChanged(state);
        }
        await t.pump();
      }
      api.startup!.complete();
      await t.pumpAndSettle();
      expect(worker.peer, background ? null : '192.0.2.3');
      expect(worker.starts, background ? 0 : 1);
      // A direct build first installs the credential it connects with.
      expect(product.installs, directProduct && !background ? 1 : 0);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets(
    'automatic certificate checks require active coverage and are throttled',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'test',
      });
      final api = Access()
        ..autoRenew = true
        ..state = 'expired';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      var checks = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'renewAccount') checks++;
        return 'current';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(
        AccountGate(client: api, child: const Text('Dashboard')),
      );
      await t.pumpAndSettle();
      expect(checks, 0);
      api.state = 'active';
      AccountGate.showAccount(t.element(find.text('Dashboard')));
      await t.pumpAndSettle();
      // Direct credentials have no certificate to check. idle_renewal_test
      // covers how they renew.
      expect(checks, directProduct ? 0 : 1);
      await t.pump(const Duration(minutes: 2));
      await t.pumpAndSettle();
      expect(checks, directProduct ? 0 : 1);
    },
  );
  for (final interruption in ['none', 'profile page', 'store']) {
    final cancel = interruption != 'none';
    testWidgets(
      'expired guest, pending receipt, verified payment and profile recovery interruption=$interruption',
      (t) async {
        FlutterSecureStorage.setMockInitialValues({
          'fortis.vpn.session.v1': 'guest',
        });
        final api = Shop(), store = Store(), worker = FakeWorker();
        final product = ProductStore();
        addTearDown(store.stream.close);
        var installed = false;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
        messenger.setMockMethodCallHandler(channel, (c) async {
          switch (c.method) {
            case 'bundledIssuer':
              return 'fixture';
            case 'accountProof':
              return {'device': base64Encode(identity), 'proof': 'fixture'};
            case 'activateAccount':
              return 'ok';
            case 'gateways':
              return <String>[];
            case 'recoverAccount':
              installed = true;
              return 'installed';
            default:
              return product.call(c);
          }
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        const data = DirectorySnapshot('192.0.2.2', [
          RegisteredNode('uk', 'London, UK', '192.0.2.3', 1, true),
        ]);
        await t.pumpWidget(
          AccountGate(
            client: api,
            enablePurchases: true,
            directDistribution: false, // This fixture exercises store checkout.
            purchaseStore: store,
            child: MaterialApp(
              home: DiscoveryDashboard(
                tunnel: worker,
                fetch: () async => data.forBrowsing(
                  installed || product.installs > 0 ? null : {},
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Renew subscription'));
        await t.pumpAndSettle();
        expect(find.text('Already subscribed? Recover access'), findsOneWidget);
        final buy = find.textContaining('£4 / month').last;
        await t.ensureVisible(buy);
        await t.tap(buy);
        await t.pumpAndSettle();
        expect(api.checks, 1);
        void event(PurchaseStatus status) => store.stream.add([
          PurchaseDetails(
            productID: sku,
            verificationData: PurchaseVerificationData(
              localVerificationData: '',
              serverVerificationData: 'fixture',
              source: 'fixture',
            ),
            transactionDate: null,
            status: status,
          ),
        ]);
        event(PurchaseStatus.pending);
        await t.pumpAndSettle();
        expect(worker.peer, isNull);
        expect(api.binds, 0);
        if (interruption == 'store') {
          event(PurchaseStatus.canceled);
          await t.pumpAndSettle();
        }
        if (interruption == 'profile page') {
          await t.tap(find.byType(BackButton));
          await t.pumpAndSettle();
        }
        event(PurchaseStatus.purchased);
        await t.pumpAndSettle();
        expect(api.paid, isTrue);
        expect(api.binds, cancel ? 0 : 1);
        expect(product.installs, directProduct && !cancel ? 1 : 0);
        expect(installed, !directProduct && !cancel);
        expect(worker.peer, cancel ? null : '192.0.2.3');
        await t.pumpWidget(const SizedBox.shrink());
      },
      skip: !Platform.isMacOS,
    );
  }
  for (final scenario in [
    'recover',
    'changed key',
    'revoked',
    'expired',
    'pending',
    'interrupted',
  ]) {
    testWidgets('quick access $scenario', (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'test',
      });
      final api = Access(), worker = FakeWorker();
      final product = ProductStore(
        reply: scenario == 'interrupted' ? 'failed' : 'ok',
      );
      if (['expired', 'pending'].contains(scenario)) api.state = scenario;
      var installed = scenario == 'pending';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      messenger.setMockMethodCallHandler(channel, (c) async {
        switch (c.method) {
          case 'bundledIssuer':
            return 'fixture';
          case 'accountProof':
            return {
              'device': base64Encode(
                scenario == 'changed key' ? [2] : identity,
              ),
              'proof': 'test',
            };
          case 'activateAccount':
            return 'ok';
          case 'gateways':
            return <String>[];
          case 'recoverAccount':
            if (scenario == 'interrupted') return 'failed';
            installed = true;
            return 'installed';
          default:
            return product.call(c);
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const data = DirectorySnapshot('192.0.2.2', [
        RegisteredNode('uk', 'London, UK', '192.0.2.3', 1, true),
      ]);
      await t.pumpWidget(
        AccountGate(
          client: api,
          enablePurchases: true,
          directDistribution: true,
          child: MaterialApp(
            home: DiscoveryDashboard(
              tunnel: worker,
              fetch: () async => data.forBrowsing(
                installed || product.installs > 0 ? null : {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      if (scenario == 'revoked') api.state = 'revoked';
      await t.tap(
        find.text(switch (scenario) {
          'expired' => 'Renew subscription',
          'pending' => 'Check payment',
          _ => 'Quick Connect',
        }),
      );
      await t.pumpAndSettle();
      if (scenario == 'expired') {
        expect(find.text('View plans on FortisNet'), findsOneWidget);
      }
      if (scenario == 'pending') expect(api.checks, 1);
      expect(
        worker.peer,
        ['recover', 'pending'].contains(scenario) ? '192.0.2.3' : null,
      );
      // A verified payment restores coverage. A direct build still has to
      // fetch its credential before it can connect.
      expect(
        api.binds,
        ['recover', 'interrupted'].contains(scenario) ||
                (directProduct && scenario == 'pending')
            ? 1
            : 0,
      );
      expect(
        product.installs,
        directProduct && ['recover', 'pending'].contains(scenario) ? 1 : 0,
      );
      if (scenario == 'interrupted') {
        expect(find.text('Recover access'), findsNothing);
        expect(
          find.textContaining(
            directProduct
                ? 'Could not install the VPN credential'
                : 'Could not renew this device certificate',
          ),
          findsOneWidget,
        );
        expect(find.text('Retry device activation'), findsOneWidget);
      }
      if (['changed key', 'revoked'].contains(scenario)) {
        expect(find.text('Recover access'), findsWidgets);
      }
      await t.pumpWidget(const SizedBox.shrink());
    }, skip: !Platform.isMacOS);
  }
}
