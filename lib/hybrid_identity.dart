import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'diagnostics.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

typedef _NativeBind = Int32 Function(
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Int32,
);
typedef _Bind = int Function(
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  int,
);

// Only the public binding goes to the account. The SQIsign software key is
// protected at rest by the OS vault. The hardware P-256 key stays native.
const _vaultKey = 'fortis.vpn.hybrid.v1';
const _identitySize = 718;
const _proofSize = 576;
Future<String> deviceBinding(FlutterSecureStorage vault, String device) async {
  final stored = await diagnostics.registration(
    RegistrationStep.read,
    () => vault.read(key: _vaultKey),
  );
  if (stored != null) {
    final saved = jsonDecode(stored);
    if (saved['device'] != device ||
        base64Decode(saved['proof']).length != _proofSize ||
        base64Decode(saved['identity']).length != _identitySize) {
      throw StateError(
        'Device identity changed. Remove the previous binding and pair again.',
      );
    }
    // SQIsign signatures can be randomized. Preserve the exact approved bytes.
    return saved['proof'] as String;
  }
  final record = await diagnostics.registration(
    RegistrationStep.create,
    () => Isolate.run(() => _create(device)),
  );
  await diagnostics.registration(
    RegistrationStep.save,
    () => vault.write(key: _vaultKey, value: jsonEncode(record)),
  );
  return record['proof']!;
}

Future<bool> hasDeviceBinding(FlutterSecureStorage vault) =>
    vault.containsKey(key: _vaultKey);

Future<void> removeDeviceBinding(FlutterSecureStorage vault) =>
    vault.delete(key: _vaultKey);

Map<String, String> _create(String device) {
  final der = base64Decode(device);
  if (der.length != 91) {
    throw const FormatException('Expected a P-256 device key');
  }
  final library = Platform.isAndroid
      ? DynamicLibrary.open('libfortisauth_device.so')
      : DynamicLibrary.process();
  // Release stripping can leave the code linked but invisible to Dart.
  if (!library.providesSymbol('fortis_device_bind_v1')) {
    throw const MissingDeviceBinding();
  }
  final bind = library.lookupFunction<_NativeBind, _Bind>(
    'fortis_device_bind_v1',
  );
  final spki = calloc<Uint8>(91),
      identity = calloc<Uint8>(_identitySize),
      proof = calloc<Uint8>(_proofSize);
  final secret = identity.asTypedList(_identitySize);
  try {
    spki.asTypedList(91).setAll(0, der);
    if (bind(spki, identity, proof, 1) != 1) {
      throw StateError('Hybrid device registration failed.');
    }
    return {
      'device': device,
      'identity': base64Encode(secret),
      'proof': base64Encode(proof.asTypedList(_proofSize)),
    };
  } finally {
    secret.fillRange(0, secret.length, 0);
    calloc.free(identity);
    calloc.free(spki);
    calloc.free(proof);
  }
}
