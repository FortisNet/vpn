import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/device_registration.dart';
import 'package:material_ui/material_ui.dart';

class DeviceAccount extends AccountClient {
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path != 'vpn') throw StateError(path);
    return {
      'account': '304cd155-d8de-44ea-90d1-f097ad232b04',
      'trial': 'active',
      'expires': '2035-04-04T12:00:00Z',
      'devices': [
        {'digest': 'a' * 64, 'label': 'iPhone', 'thisDevice': true},
      ],
      'deviceAccount': {
        'platform': 'ios',
        'assurance': 'local',
        'registeredAt': '2035-04-01T11:59:00Z',
        'hours': 72,
        'attempts': 1,
        'startedAt': '2035-04-01T12:00:00Z',
        'trialUntil': '2035-04-04T12:00:00Z',
      },
    };
  }
}

void main() {
  test(
    'enrollment sends only public proof, binding and nonce-bound evidence',
    () async {
      final key = 'a' * 124;
      final calls = <String>[];
      final session = await registerInstallation(
        platform: 'android',
        sign: (value) async => {
          'device': key,
          'proof': value,
          'installed': 'existing secret',
        },
        bind: (_) async => 'binding',
        attest: (c) async => 'evidence-$c',
        request: (path, body) async {
          calls.add(path);
          expect(body.containsKey('installed'), false);
          if (path.endsWith('begin')) {
            return {'challenge': 'c' * 43, 'attestation': 'attested'};
          }
          expect(body['evidence'], 'evidence-${'c' * 43}');
          expect(body['proof'], body['challenge']);
          return {'session': 's' * 43, 'service': 'vpn'};
        },
      );
      expect(session, 's' * 43);
      expect(calls, ['vpn/device/begin', 'vpn/device/finish']);
    },
  );
  test('missing evidence and swapped keys stop registration', () async {
    for (final changed in [true, false]) {
      var n = 0;
      await expectLater(
        registerInstallation(
          platform: 'ios',
          sign: (_) async => {
            'device': (changed && n++ > 0 ? 'b' : 'a') * 124,
            'proof': 'proof',
          },
          bind: (_) async => 'binding',
          attest: (_) async => null,
          request: (path, body) async {
            expect(path, 'vpn/device/begin');
            return {'challenge': 'x' * 43, 'attestation': 'attested'};
          },
        ),
        throwsFormatException,
      );
    }
  });
  test('only a verified exit starts the duration, including while offline', () {
    final data = {
      'registeredAt': '2026-01-01T00:00:00Z',
      'platform': 'android',
      'hours': 72,
      'assurance': 'attested',
    };
    final now = DateTime.utc(2026, 1, 2);
    expect(DeviceProfile(data).timeLeft(now), 'Trial has not started');
    final active = DeviceProfile({
      ...data,
      'trialUntil': '2026-01-05T00:00:00Z',
    });
    expect(active.timeLeft(now), '72h 0m left');
    expect(active.timeLeft(now.add(const Duration(hours: 72))), 'Trial ended');
  });
  testWidgets(
    'small phone shows setup, privacy and recovery without a login wall',
    (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      FlutterSecureStorage.setMockInitialValues({
        'fortis.vpn.session.v1': 'guest',
      });
      await tester.pumpWidget(
        AccountGate(
          client: DeviceAccount(),
          directDistribution: true,
          child: const Text('Globe'),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        final item = find.text(text).first;
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tap('My device');
      await tap('Trial timeline');
      expect(find.text('First verified connection'), findsOneWidget);
      await tap('Registration details');
      expect(find.textContaining('Local test'), findsOneWidget);
      await tap('Purchases and recovery');
      expect(find.text('Link or create FortisNet account'), findsOneWidget);
      expect(find.text('Manage FortisNet account'), findsNothing);
      final remove = find.text('Delete device profile');
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      await tester.tap(remove);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Keep profile'));
      await tester.pumpAndSettle();
      expect(find.text('Globe'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
