// Disposable Android emulator only. Consumes one configured test slot.
// Revoke the resulting grant on the test issuer immediately after the check.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fortis_vpn/enrollment.dart';

Future<void> main() async {
  if (!kDebugMode || !Platform.isAndroid || enrollmentIssuer.isEmpty) return;
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiswire/android');
  Future<String?> call(String name, [Object? data]) =>
      channel.invokeMethod<String>(name, data);
  if (await call('scope') == 'managed') {
    throw StateError('Expected clean device');
  }
  final result = await call('enroll', enrollmentRequest(''));
  if (result != 'ok' || await call('scope') != 'managed') {
    throw StateError('Enrollment failed');
  }
  final id = await call('revocationID');
  if (id == null || !RegExp(r'^\d+ [a-f0-9]{64}$').hasMatch(id)) {
    throw StateError('Profile read failed');
  }
  if (await call('forget') != 'ok') throw StateError('Forget failed');
  debugPrint('FortisWire enrollment smoke passed');
}
