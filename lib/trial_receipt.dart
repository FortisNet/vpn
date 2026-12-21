import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

// The gateway intercepts this datagram on the authenticated inner route.
// Off-tunnel it contains only an opaque, single-use random challenge.
const _accountIp = String.fromEnvironment('FORTIS_TRIAL_ACCOUNT_IP');
final _trialProbe = InternetAddress(_accountIp, type: InternetAddressType.IPv4);

Future<String> gatewayReceipt(
  String nonce, {
  InternetAddress? loopback,
  int? testPort,
}) async {
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(nonce) ||
      (loopback != null && !loopback.isLoopback) ||
      (testPort != null && loopback == null)) {
    throw const FormatException('Invalid trial challenge');
  }
  final endpoint = loopback ?? _trialProbe;
  final port = testPort ?? 41972;
  final probe = Uint8List(136)..setAll(0, ascii.encode('FWTRIAL1'));
  for (var i = 0; i < 32; i++) {
    probe[8 + i] = int.parse(nonce.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return _exchange(probe, endpoint, port, false);
}

Future<void> activateSetup(
  String proof, {
  InternetAddress? loopback,
  int? testPort,
}) async {
  if ((loopback != null && !loopback.isLoopback) ||
      (testPort != null && loopback == null) ||
      proof.length != 139) {
    throw const FormatException();
  }
  final bytes = base64Url.decode(base64Url.normalize(proof));
  if (bytes.length != 104 ||
      String.fromCharCodes(bytes.take(8)) != 'FWOPEN01') {
    throw const FormatException();
  }
  final random = Random.secure();
  final probe = Uint8List(136)
    ..setAll(0, bytes)
    ..setAll(104, List.generate(32, (_) => random.nextInt(256)));
  await _exchange(
    probe,
    loopback ?? _trialProbe,
    testPort ?? 41972,
    true,
  );
}

Future<String> _exchange(
  Uint8List probe,
  InternetAddress endpoint,
  int port,
  bool opening,
) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    socket.writeEventsEnabled = false;
    final reply = Completer<String>();
    socket.listen(
      (event) {
        if (event != RawSocketEvent.read || reply.isCompleted) return;
        final packet = socket.receive();
        if (packet == null ||
            packet.address != endpoint ||
            packet.port != port ||
            packet.data.length != 136) {
          return;
        }
        if (opening) {
          if (String.fromCharCodes(packet.data.take(8)) != 'FWOPENOK') return;
          for (var i = 8; i < 136; i++) {
            if (packet.data[i] != probe[i]) return;
          }
          reply.complete('ok');
          return;
        }
        for (var i = 0; i < 40; i++) {
          if (packet.data[i] != probe[i]) return;
        }
        if (!RegExp(r'^[a-f0-9]{32}$')
            .hasMatch(String.fromCharCodes(packet.data, 40, 72))) {
          return;
        }
        // The account checks the signature, live grant, exit pin and session.
        reply.complete(base64Url.encode(packet.data).replaceAll('=', ''));
      },
      onError: (Object error) {
        if (!reply.isCompleted) reply.completeError(error);
      },
    );
    for (var i = 0; i < 3; i++) {
      socket.send(probe, endpoint, port);
      try {
        return await reply.future.timeout(const Duration(milliseconds: 900));
      } on TimeoutException {
        if (i == 2) rethrow;
      }
    }
    throw StateError('Missing gateway response');
  } finally {
    socket.close();
  }
}
