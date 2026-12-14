import 'package:fortis_vpn/Service/preview_vpn_service.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/fortis_link.dart';
import 'package:fortis_vpn/main.dart';

Future<void> until(FortisLink link, LinkState expected) async {
  if (link.state == expected) return;
  final done = Completer<void>();
  void changed() {
    if (link.state == expected && !done.isCompleted) done.complete();
  }

  link.addListener(changed);
  try {
    await done.future.timeout(const Duration(seconds: 25));
  } finally {
    link.removeListener(changed);
  }
}

void main() {
  test('direct agent requires internet and a valid client lease', () {
    final link = FortisLink(FortisLink.desktopPath, internet: false);
    addTearDown(link.dispose);
    expect(link.direct && link.internet, isTrue);
    for (final suffix in [1, 3, 33]) {
      expect(FortisLink.validLease(InternetAddress('192.0.2.$suffix')), isTrue);
    }
    for (final invalid in [
      '192.0.2.0',
      '192.0.2.2',
      '192.0.2.34',
      '10.0.0.1',
      '::1',
    ]) {
      expect(FortisLink.validLease(InternetAddress(invalid)), isFalse);
    }
  });
  test(
    'control socket must be absolute and cannot fall back to simulation',
    () async {
      final link = FortisLink('bad', internet: false);
      await link.toggle();
      expect(link.state, LinkState.failed);
      link.dispose();
    },
  );

  testWidgets('point mode has no preview or sample keys', (tester) async {
    await tester.pumpWidget(
      const FortisVpnApp(
        service: PreviewVpnService(),
        controlPath: '/private/missing.sock',
      ),
    );
    expect(find.text('Connect to peer'), findsOneWidget);
    expect(find.text('Simulate connection'), findsNothing);
    expect(find.byTooltip('Advanced Connect'), findsNothing);
    expect(
      find.textContaining(
        Platform.environment['FORTISWIRE_INTERNET'] == 'yes'
            ? 'desktop routes stay unchanged'
            : 'no internet exit',
      ),
      findsOneWidget,
    );
  });

  if (!Platform.isWindows) {
    group('control protocol', () {
      late Directory directory;
      late ServerSocket listener;
      late FortisLink link;
      setUp(() async {
        directory = await Directory('/tmp').createTemp('fwtest');
        final path = '${directory.path}/control';
        listener = await ServerSocket.bind(
          InternetAddress(path, type: InternetAddressType.unix),
          0,
        );
        link = FortisLink(
          path,
          internet: false,
          timeout: const Duration(seconds: 2),
        );
      });
      tearDown(() async {
        link.dispose();
        await listener.close();
        await directory.delete(recursive: true);
      });
      for (final reply in [68, 84, 69, 76]) {
        test('internet mode requires Dart TLS after response $reply', () async {
          final check = FortisLink(link.path, internet: true);
          addTearDown(check.dispose);
          final accepted = listener.first;
          await check.toggle();
          final peer = await accepted;
          expect((await peer.first).single, 67);
          peer.add([reply]);
          await peer.flush();
          await until(check, LinkState.failed);
          expect(check.active, isFalse);
          peer.destroy();
        });
      }
      test('EOF removes active route status', () async {
        final accepted = listener.first;
        await link.toggle();
        final peer = await accepted;
        expect((await peer.first).single, 67);
        peer.add([84]);
        await peer.flush();
        await until(link, LinkState.routed);
        peer.destroy();
        await until(link, LinkState.failed);
        expect(link.active, isFalse);
      });
      test('unexpected acknowledgement fails closed', () async {
        final accepted = listener.first;
        await link.toggle();
        final peer = await accepted;
        peer.add([88]);
        await peer.flush();
        await until(link, LinkState.failed);
        peer.destroy();
      });
      test('cancelling setup ignores late acknowledgements', () async {
        final accepted = listener.first;
        await link.toggle();
        final peer = await accepted;
        await link.toggle();
        expect(link.state, LinkState.down);
        await peer.drain<void>().timeout(const Duration(seconds: 2));
        peer.destroy();
        expect(link.active, isFalse);
      });
    });
  }

  final internet = Platform.environment['FORTISWIRE_INTERNET'] == 'yes';
  final path = Platform.environment['FORTISWIRE_CONTROL'];
  test('native peer verification, encrypted DNS and clean teardown', () async {
    final link = FortisLink(path!);
    addTearDown(link.dispose);
    await link.toggle();
    await until(
      link,
      internet
          ? LinkState.internet
          : Platform.environment['FORTISWIRE_TUN'] == 'yes'
          ? LinkState.routed
          : LinkState.diagnostic,
    );
    expect(link.active, isTrue);
    await link.toggle();
    await until(link, LinkState.down);
    expect(link.active, isFalse);
  }, skip: path == null);

  testWidgets('dashboard verifies the Linux route before showing Disconnect', (
    tester,
  ) async {
    await tester.pumpWidget(
      FortisVpnApp(service: const PreviewVpnService(), controlPath: path!),
    );
    Future<void> pressAndWait(String button, String expected) async {
      await tester.runAsync(() async {
        await tester.tap(find.text(button));
      });
      for (var attempt = 0; attempt < 250; attempt++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (find.text(expected).evaluate().isNotEmpty) break;
        if (find.text('Link unavailable').evaluate().isNotEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
      }
      expect(find.text(expected), findsOneWidget);
    }

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await pressAndWait(
      'Connect to peer',
      internet ? 'Internet path verified' : 'Private route active',
    );
    expect(
      find.textContaining(
        internet
            ? 'Flutter reached example.com'
            : 'Desktop traffic and DNS are unchanged',
      ),
      findsOneWidget,
    );
    await pressAndWait('Disconnect', 'Disconnected');
    await tester.pumpAndSettle();
  }, skip: path == null || Platform.environment['FORTISWIRE_TUN'] != 'yes');
}
