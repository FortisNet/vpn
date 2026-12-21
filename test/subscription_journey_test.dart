import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:material_ui/material_ui.dart';

class JourneyApi extends AccountClient {
  String trial = 'expired';
  int confirmed = 0;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == 'vpn/challenge') return {'challenge': 'challenge'};
    if (path == 'vpn/bind') {
      expect(body?['trial'], true);
      expect(body?['challenge'], 'challenge');
      trial = 'setup';
      return {};
    }
    if (path == 'vpn/checkout') return {'ticket': 'a' * 43};
    if (path == 'vpn/trial/confirm') {
      confirmed++;
      trial = 'active';
      return {};
    }
    if (path != 'vpn') throw StateError(path);
    return {
      'trial': trial,
      'webCheckout': true,
      'portalOnly': true,
      'deviceActions': trial == 'setup',
      'devices': [
        if (trial == 'setup')
          {'digest': 'd' * 64, 'label': 'phone', 'thisDevice': true},
      ],
      if (['active', 'setup', 'customer'].contains(trial))
        'expires': '2099-01-01T00:00:00Z',
    };
  }
}

void main() {
  testWidgets(
    'free setup enrolls after consent and resumes once before confirmation',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'signed',
      });
      final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'bundledIssuer' => 'testIssuer',
          'accountProof' => {'device': 'device', 'proof': 'proof'},
          'activateAccount' => 'ok',
          'gateways' => ['192.0.2.9'],
          _ => throw StateError(call.method),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final api = JourneyApi()..trial = 'eligible';
      int resumed = 0;
      await t.pumpWidget(
        AccountGate(
          client: api,
          child: Builder(
            builder: (c) => TextButton(
              onPressed: () =>
                  AccountGate.allowConnection(c, resume: () => resumed++),
              child: const Text('London'),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('London'));
      await t.pumpAndSettle();
      expect(resumed, 0);
      expect(api.trial, 'eligible');
      final start = find.text('Finish setup and connect');
      await t.ensureVisible(start);
      await t.tap(start);
      await t.pumpAndSettle();
      expect(api.trial, 'setup');
      expect(resumed, 1);
      expect(api.confirmed, 0);
      AccountGate.verifiedExit(t.element(find.text('London')));
      await t.pumpAndSettle();
      expect(api.confirmed, 1);
      expect(resumed, 1);
    },
    skip:
        !Platform.isMacOS &&
        const String.fromEnvironment('FORTISWIRE_ISSUER_SPKI').isEmpty,
  );
  for (final cancel in [false, true]) {
    testWidgets(
      'checkout resumes an explicit request once, cancelled=$cancel',
      (t) async {
        FlutterSecureStorage.setMockInitialValues({
          'fortis.vpn.session.v1': 'signed',
        });
        final api = JourneyApi();
        Uri? opened;
        var connections = 0;
        await t.pumpWidget(
          AccountGate(
            client: api,
            directDistribution: true,enablePurchases:true,
            openExternal: (uri) async {
              opened = uri;
              return true;
            },
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  AccountGate.allowConnection(
                    context,
                    resume: () => connections++,
                  );
                },
                child: const Text('Connect London'),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('Connect London'));
        await t.pumpAndSettle();
        final buy = find.text('View plans on FortisNet');
        await t.ensureVisible(buy);
        await t.tap(buy);
        await t.pumpAndSettle();
        expect(opened?.host, 'account.fortisnet.io');
        expect(opened?.query, isEmpty);
        expect(opened?.fragment, 'checkout=vpn.${'a' * 43}');
        expect(connections, 0);
        if (cancel) {
          await t.tap(find.byTooltip('Close account'));
          await t.pumpAndSettle();
        }
        for (var i = 0; i < 2; i++) {
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
          api.trial = 'customer';
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await t.pumpAndSettle();
        }
        expect(connections, cancel ? 0 : 1);
      },
    );
  }
  testWidgets('setup waits for verified exit and duplicate reports coalesce', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'fortis.vpn.session.v1': 'signed',
    });
    final api = JourneyApi()..trial = 'setup';
    await t.pumpWidget(AccountGate(client: api, child: const Text('Tunnel')));
    await t.pumpAndSettle();
    expect(api.confirmed, 0);
    final context = t.element(find.text('Tunnel'));
    AccountGate.verifiedExit(context);
    AccountGate.verifiedExit(context);
    await t.pumpAndSettle();
    AccountGate.verifiedExit(context);
    expect(api.confirmed, 1);
  });
}
