// Explicit live Mac test. Run only against a test issuer. Leaves the enrolled
// Mac key in Keychain so subsequent connections use the same device slot.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/mac_session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final listing = await fetchDirectory();
    final node = listing.nodes.singleWhere((n) => n.probeEnabled);
    for (var i = 0; i < 2; i++) {
      final worker = NativeMacSession();
      final status = ProbeStatus(node.ip);
      try {
        await for (final event in worker.start(node.ip)) {
          stdout.writeln(event);
          status.receive(event);
          if (status.verified) break;
        }
        if (!status.verified) throw StateError('Unverified session');
      } finally {
        await worker.stop();
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    stdout.writeln('Mac tunnel and reconnect passed');
    exit(0);
  } catch (e) {
    stderr.writeln('Mac test failed: ${e.runtimeType}');
    exit(1);
  }
}
