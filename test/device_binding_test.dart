import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';

void main() {
  for (final phase in [
    'challenge',
    'proof',
    'bind',
    'cancel',
    'wrong device',
    'background',
    'approved',
  ]) {
    test('device binding with $phase', () async {
      var session = true, signed = 0, requests = 0;
      final binding = DeviceBinding(
        challenge: () async {
          if (phase == 'challenge') session = false;
          return {'challenge': 'nonce'};
        },
        prove: (nonce) async {
          expect(nonce, 'nonce');
          signed++;
          if (phase == 'proof') session = false;
          return const {
            'installed': 'legacy',
            'device': 'AQ==',
            'connect': 'unexpected',
          };
        },
        bind: (body) async {
          requests++;
          expect(body.containsKey('installed'), false);
          expect(body['connect'], phase == 'background' ? null : true);
          expect(body['adaptive'], true);
          if (phase == 'bind') session = false;
          return {'ok': true};
        },
      );
      final reply = binding.request(
        direct: true,
        adaptive: true,
        expectedDevice: phase == 'wrong device' ? 'wrong' : null,
        sameSession: () => session,
        connect: phase == 'background' ? null : () => phase != 'cancel',
      );
      if (['challenge', 'proof', 'wrong device'].contains(phase)) {
        await expectLater(reply, throwsA(isA<AccountFailure>()));
      } else {
        expect(
          await reply,
          ['cancel', 'bind'].contains(phase) ? null : {'ok': true},
        );
      }
      expect(signed, phase == 'challenge' ? 0 : 1);
      expect(
        requests,
        ['bind', 'background', 'approved'].contains(phase) ? 1 : 0,
      );
    });
  }
  for (final phase in [
    'unchanged',
    'renewed',
    'connected',
    'signed out',
    'ready',
    'failure',
  ]) {
    test('idle replacement when $phase', () async {
      var active = true, installs = 0;
      final result = installDirectCredential(
        product: {'expires': phase == 'unchanged' ? 100 : 200},
        replacing: 100,
        current: () => active,
        expiry: () async => phase == 'renewed' ? 150 : 100,
        status: () async {
          if (phase == 'signed out') active = false;
          return phase == 'connected' ? 'connected' : 'installed';
        },
        install: (product) async {
          installs++;
          return phase != 'failure';
        },
      );
      if (phase == 'failure') {
        await expectLater(result, throwsA(isA<AccountFailure>()));
      } else {
        expect(await result, phase == 'ready' ? 200 : null);
      }
      expect(installs, ['ready', 'failure'].contains(phase) ? 1 : 0);
    });
  }
}
