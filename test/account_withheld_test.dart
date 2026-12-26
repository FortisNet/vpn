import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:material_ui/material_ui.dart';

import 'automatic_access_test.dart' show Access;

class _Counted extends Access {
  final paths = <String>[];
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) {
    paths.add(path);
    return super.request(path, body);
  }
}

/// Requests hang until the client is closed.
class _HangingClient extends Fake implements HttpClient {
  _HangingClient(this.requests);
  final List<String> requests;
  final _closed = Completer<HttpClientRequest>();
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    requests.add('$method ${url.path}');
    return _closed.future;
  }

  @override
  void close({bool force = false}) {
    if (!_closed.isCompleted) {
      _closed.completeError(const HttpException('closed'));
      _closed.future.ignore();
    }
  }
}

class _Hanging extends HttpOverrides {
  _Hanging(this.requests);
  final List<String> requests;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _HangingClient(requests);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const direct = String.fromEnvironment('FORTIS_GATEWAY_CA') == 'fixture';
  final channel = MethodChannel('fortiswire/${Platform.operatingSystem}');
  late bool withheld;
  late int left;

  setUp(() {
    withheld = true;
    left = 3000;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return switch (call.method) {
            'productExpiry' =>
              DateTime.now().millisecondsSinceEpoch ~/ 1000 + left,
            'status' => 'connected',
            'bundledIssuer' => 'fixture',
            _ => null,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
  });

  Future<void> mount(WidgetTester tester, AccountClient? api) async {
    await tester.pumpWidget(
      AccountGate(
        client: api,
        withheld: () async => withheld,
        child: const Text('VPN'),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  }

  void signIn() => FlutterSecureStorage.setMockInitialValues({
    'fortis.vpn.session.v1': 'test',
    'fortis.vpn.product.v1': 'active',
  });

  // Dashboards report while building, so a frame is always under way.
  void report(WidgetTester tester, {bool verified = false}) {
    AccountGate.reportProtection(
      tester.element(find.text('VPN')),
      verified,
      disconnected: false,
    );
    tester.binding.scheduleFrame();
  }

  void resume(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  testWidgets('account reads wait for the tunnel, then run once', (t) async {
    signIn();
    final api = _Counted();
    await mount(t, api);
    resume(t);
    await t.pumpAndSettle();
    await t.pump(const Duration(minutes: 2));
    await t.pumpAndSettle();
    expect(api.paths, isEmpty);
    // The desktop dashboard registers itself and then shows the notice.
    AccountGate.bindDirectory(t.element(find.text('VPN')), () {});
    t.binding.scheduleFrame();
    await t.pumpAndSettle();
    final context = t.element(find.text('VPN'));
    // Connecting needs no account read, and nothing claims a failure.
    expect(AccountGate.hasDirectAccess(context), isTrue);
    expect(AccountGate.allowConnection(context), isTrue);
    expect(AccountGate.primaryAction(context), isNull);
    expect(AccountGate.notice(context), 'Account updates after you connect');
    // A tunnel whose exit is not verified yet releases nothing by itself.
    report(t);
    await t.pumpAndSettle();
    expect(api.paths, isEmpty);
    withheld = false;
    report(t, verified: true);
    await t.pumpAndSettle();
    expect(api.paths, ['vpn']);
    expect(
      AccountGate.notice(t.element(find.text('VPN'))),
      isNot('Account updates after you connect'),
    );
    await t.pumpWidget(const SizedBox.shrink());
  }, skip: !direct);

  testWidgets('opening My Account still reads the account', (t) async {
    signIn();
    final api = _Counted();
    await mount(t, api);
    expect(api.paths, isEmpty);
    AccountGate.showAccount(t.element(find.text('VPN')));
    await t.pumpAndSettle();
    expect(api.paths, contains('vpn'));
    await t.pumpWidget(const SizedBox.shrink());
  }, skip: !direct);

  testWidgets('an expired profile reads the account at once', (t) async {
    signIn();
    left = -10;
    final api = _Counted();
    await mount(t, api);
    expect(api.paths, contains('vpn'));
    await t.pumpWidget(const SizedBox.shrink());
  }, skip: !direct);

  testWidgets('a profile that needs the account is never held', (t) async {
    signIn();
    final api = _Counted();
    await mount(t, api);
    expect(api.paths, contains('vpn'));
    await t.pumpWidget(const SizedBox.shrink());
  }, skip: direct);

  testWidgets('nothing waits when no tunnel is wanted', (t) async {
    signIn();
    withheld = false;
    final api = _Counted();
    await mount(t, api);
    expect(api.paths, ['vpn']);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the signed-out offer waits as well', (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    final requests = <String>[];
    // Frame callbacks run outside a zone made here, so replace it globally.
    final previous = HttpOverrides.current;
    HttpOverrides.global = _Hanging(requests);
    addTearDown(() => HttpOverrides.global = previous);
    await mount(t, null);
    expect(requests, isEmpty);
    withheld = false;
    report(t, verified: true);
    await t.pump();
    await t.pump();
    expect(requests, ['GET /v1/vpn/offer']);
    AccountClient.cutReads();
    await t.pump();
    await t.pumpWidget(const SizedBox.shrink());
  });

  test('connecting cuts off reads but never a change', () async {
    final requests = <String>[];
    await HttpOverrides.runZoned(() async {
      final api = AccountClient();
      final read = expectLater(
        api.request('vpn'),
        throwsA(isA<AccountWithheld>()),
      );
      var ended = false;
      for (final path in ['vpn/play', 'vpn/bind', 'redeem']) {
        unawaited(
          api
              .request(path, {})
              .then((_) => ended = true, onError: (_) => ended = true),
        );
      }
      await Future<void>.delayed(Duration.zero);
      expect(requests, hasLength(4));
      AccountClient.cutReads();
      await read;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ended, isFalse);
    }, createHttpClient: (_) => _HangingClient(requests));
  });
}
