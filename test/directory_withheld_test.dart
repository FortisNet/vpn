import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/network_statistics.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:material_ui/material_ui.dart';

/// Every request hangs until the client is closed, then fails as a cut
/// connection does.
class _HangingClient extends Fake implements HttpClient {
  _HangingClient(this.requests);
  final List<Uri> requests;
  final _closed = Completer<HttpClientRequest>();
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    requests.add(url);
    return _closed.future;
  }

  @override
  void close({bool force = false}) {
    if (!_closed.isCompleted) {
      _closed.completeError(const HttpException('Connection closed'));
      _closed.future.ignore();
    }
  }
}

class _RefusingClient extends _HangingClient {
  _RefusingClient(super.requests);
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url);
    throw const SocketException('refused');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('route change closes report sockets, including a fresh read after wake', () async {
    final requests = <Uri>[];
    await HttpOverrides.runZoned(() async {
      for (var cycle = 1; cycle <= 2; cycle++) {
        final report = expectLater(fetchStatistics('1h'), throwsA(isA<HttpException>()));
        await Future<void>.delayed(Duration.zero);
        expect(requests, hasLength(cycle));
        abortListings();
        abortListings();
        await report.timeout(const Duration(seconds: 1));
      }
    }, createHttpClient: (_) => _HangingClient(requests));
  });

  Future<void> aborted(
    HttpClient Function(List<Uri>) client,
    Duration wait,
  ) async {
    final requests = <Uri>[];
    await HttpOverrides.runZoned(() async {
      final result = expectLater(
        fetchDirectory(),
        throwsA(isA<DirectoryWithheld>()),
      );
      await Future<void>.delayed(wait);
      expect(requests, hasLength(1));
      abortListings();
      await result;
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }, createHttpClient: (_) => client(requests));
    expect(requests, hasLength(1));
  }

  test('connecting cuts off a listing in flight without a retry', () {
    return aborted(_HangingClient.new, const Duration(milliseconds: 20));
  });

  test('connecting also stops a listing that waits for its retry', () {
    return aborted(_RefusingClient.new, const Duration(milliseconds: 100));
  });

  const node = RegisteredNode('jp', 'Tokyo, JP', '192.0.2.3', 0, true);
  late int fetches;
  late bool withheld;
  Future<void> mount(WidgetTester tester) async {
    fetches = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ServerAtlas(
              withheld: () async => withheld,
              fetch: () async {
                fetches++;
                return const DirectorySnapshot('192.0.2.12', [node]);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void resume(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  testWidgets('nothing is requested on open, resume or timer while withheld', (
    tester,
  ) async {
    withheld = true;
    await mount(tester);
    expect(fetches, 0);
    expect(find.text('Not connected. Refresh to load servers.'), findsOneWidget);
    resume(tester);
    await tester.pumpAndSettle();
    await tester.pump(directoryRefreshInterval);
    await tester.pumpAndSettle();
    expect(fetches, 0);
  });

  testWidgets('the user can still ask for the list', (tester) async {
    withheld = true;
    await mount(tester);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(fetches, 1);
  });

  testWidgets('loads by itself again once nothing is withheld', (tester) async {
    withheld = true;
    await mount(tester);
    withheld = false;
    resume(tester);
    await tester.pumpAndSettle();
    expect(fetches, 1);
    // Rows already on screen survive a later withheld resume.
    withheld = true;
    resume(tester);
    await tester.pumpAndSettle();
    expect(fetches, 1);
    expect(find.textContaining('Connect checks availability'), findsNothing);
    expect(find.byTooltip('Expand Japan'), findsOneWidget);
  });
}
