import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fortis_vpn/trial_receipt.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('N33 probe address comes from build configuration', () {
    final source = File('lib/trial_receipt.dart').readAsStringSync();
    expect(
      source,
      contains("String.fromEnvironment('FORTIS_TRIAL_ACCOUNT_IP')"),
    );
    expect(RegExp(r"InternetAddress\('[0-9.]+'\)").hasMatch(source), isFalse);
  });
  test(
    'activation requires fresh echoed challenge and matching grant',
    () async {
      final local = InternetAddress.loopbackIPv4;
      final server = await RawDatagramSocket.bind(local, 0);
      addTearDown(server.close);
      final proof = Uint8List(104)..setAll(0, ascii.encode('FWOPEN01'));
      server.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = server.receive()!;
        expect(d.data.take(104), proof);
        final ack = d.data..setAll(0, ascii.encode('FWOPENOK'));
        server.send(Uint8List.fromList(ack)..[135] ^= 1, local, d.port);
        server.send(ack, local, d.port);
      });
      await activateSetup(
        base64Url.encode(proof).replaceAll('=', ''),
        loopback: local,
        testPort: server.port,
      );
    },
  );
  test('reject malformed challenges before opening the socket', () async {
    await expectLater(gatewayReceipt('x' * 64), throwsFormatException);
  });
  test('loopback ignores malformed and unrelated replies, relays the matching receipt', () async {
    final local = InternetAddress.loopbackIPv4;
    final server = await RawDatagramSocket.bind(local, 0);
    addTearDown(server.close);
    server.listen((event) {
      if (event != RawSocketEvent.read) return;
      final d = server.receive()!;
      expect(d.data.length, 136);
      expect(String.fromCharCodes(d.data.take(8)), 'FWTRIAL1');
      expect(d.data.sublist(8, 40), List.filled(32, 0xab));
      expect(d.data.skip(40).every((v) => v == 0), isTrue);
      final response = Uint8List.fromList(d.data)
        ..setAll(40, ascii.encode('a' * 32))
        ..fillRange(72, 136, 1);
      server.send([1], local, d.port);
      server.send(Uint8List.fromList(response)..[10] = 0, local, d.port);
      server.send(response, local, d.port);
    });
    final wire = await gatewayReceipt(
      'ab' * 32,
      loopback: local,
      testPort: server.port,
    );
    expect(wire.length, 182);
    expect(base64Url.decode('$wire==').last, 1);
  });
}
