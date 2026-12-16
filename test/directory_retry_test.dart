import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';

void main() {
  test('a transient failure retries within the shared deadline', () async {
    final budgets = <Duration>[];
    const listing = DirectorySnapshot('198.51.100.2', []);
    final result = await readDirectoryWithRetry((timeout) async {
      budgets.add(timeout);
      if (budgets.length == 1) throw const SocketException('connection reset');
      return listing;
    });
    expect(result, same(listing));
    expect(budgets, hasLength(2));
    expect(budgets.first, const Duration(seconds: 8));
    expect(budgets.last, lessThan(budgets.first));
  });

  test('persistent transient failures stop after two attempts', () async {
    for (final error in [
      const HttpException('503'),
      TimeoutException('slow'),
    ]) {
      var calls = 0;
      await expectLater(
        readDirectoryWithRetry((_) async {
          calls++;
          throw error;
        }),
        throwsA(same(error)),
      );
      expect(calls, 2);
    }
  });

  test('never retries access denial, TLS failure or invalid data', () async {
    for (final error in [
      DirectoryRestricted(),
      HandshakeException(),
      const FormatException('Stale directory'),
    ]) {
      var calls = 0;
      await expectLater(
        readDirectoryWithRetry((_) async {
          calls++;
          throw error;
        }),
        throwsA(same(error)),
      );
      expect(calls, 1);
    }
  });
}
