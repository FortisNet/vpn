import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/fortiswire.dart';

void main() {
  test('missing symbols are unavailable', () {
    expect(FortisWire.inspect(DynamicLibrary.process()), isNull);
  });
  test('missing access API denies the request', () {
    expect(
      FortisWire.canConnect('sample', library: DynamicLibrary.process()),
      isFalse,
    );
  });
  final debug = Platform.environment['FORTISWIRE_PREVIEW_LIBRARY'];
  test('native test hook accepts arbitrary UTF-8 and empty samples', () {
    final library = DynamicLibrary.open(debug!);
    for (final key in ['', 'test', '🔑', 'a\u0000b']) {
      expect(FortisWire.canConnect(key, library: library), isTrue);
    }
  }, skip: debug == null);
  final release = Platform.environment['FORTISWIRE_RELEASE_LIBRARY'];
  test('release has no test approval symbol', () {
    final library = DynamicLibrary.open(release!);
    expect(FortisWire.inspect(library), 1420);
    expect(library.providesSymbol('fw_preview_can_connect'), isFalse);
    expect(FortisWire.canConnect('test', library: library), isFalse);
  }, skip: release == null);
  final path = Platform.environment['FORTISWIRE_TEST_LIBRARY'];
  test('native codec round trip', () {
    expect(FortisWire.inspect(DynamicLibrary.open(path!)), 1420);
  }, skip: path == null);
}
