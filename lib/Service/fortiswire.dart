import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'dart:io';

/// Only inspects the bundled codec. This never opens a tunnel.
class FortisWire {
  static int? inspect(DynamicLibrary library) {
    try {
      int call(String symbol) =>
          library.lookupFunction<Uint32 Function(), int Function()>(symbol)();
      if (call('fw_abi_version') != 1 || call('fw_self_test') != 1) return null;
      final mtu = call('fw_inner_mtu');
      return mtu == 1420 ? mtu : null;
    } on ArgumentError {
      return null;
    }
  }

  static int? bundledMtu() {
    final library = _bundled();
    return library == null ? null : inspect(library);
  }

  /// Test keys are local fixtures. Never call this for a real tunnel.
  static bool canConnect(String testKey, {DynamicLibrary? library}) {
    if (!kDebugMode) return false;
    final native = library ?? _bundled();
    if (native == null || inspect(native) == null) return false;
    try {
      final check = native
          .lookupFunction<
            Uint32 Function(Pointer<Uint8>, Uint32),
            int Function(Pointer<Uint8>, int)
          >('fw_preview_can_connect');
      final bytes = utf8.encode(testKey);
      final key = calloc<Uint8>(bytes.length + 1);
      try {
        key.asTypedList(bytes.length).setAll(0, bytes);
        return check(key, bytes.length) == 1;
      } finally {
        key.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
        calloc.free(key);
      }
    } on ArgumentError {
      return false;
    }
  }

  static DynamicLibrary? _bundled() {
    final base = File(Platform.resolvedExecutable).parent.path;
    final String path;
    if (Platform.isLinux) {
      path = '$base/lib/libfortiswire.so';
    } else if (Platform.isMacOS) {
      path = '$base/../Frameworks/libfortiswire.dylib';
    } else {
      return null;
    }
    try {
      return DynamicLibrary.open(path);
    } on ArgumentError {
      return null;
    }
  }
}
