import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// The gateway intercepts this datagram on the authenticated inner route.
// Off-tunnel it contains only an opaque, single-use random challenge.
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
  final endpoint = loopback ?? InternetAddress('159.65.209.165');
  final port = testPort ?? 41972;
  final probe = Uint8List(136)..setAll(0, ascii.encode('FWTRIAL1'));
  for (var i = 0; i < 32; i++) {
    probe[8 + i] = int.parse(nonce.substring(i * 2, i * 2 + 2), radix: 16);
  }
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
