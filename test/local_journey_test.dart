import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/diagnostics.dart';
import 'package:fortis_vpn/account_plan.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/network_statistics.dart';
import 'package:fortis_vpn/product_directory.dart';

void expectRelease(HttpRequest request) {
  const version = String.fromEnvironment('FLUTTER_BUILD_NAME');
  const build = String.fromEnvironment('FLUTTER_BUILD_NUMBER');
  expect(version, isNotEmpty);
  expect(build, isNotEmpty);
  expect(request.headers['X-Fortis-App'], ['$version+$build']);
  expect(request.headers['X-Fortis-Platform'], [Platform.operatingSystem]);
  expect(request.headers['X-Fortis-App-Version'], isNull);
  expect(request.headers['X-Fortis-App-Build'], isNull);
}

// Test target only. Never construct a socket from an application URL. There
// is no production fallback, browser, platform tunnel, keychain or store here.
class _FixtureClient implements HttpClient {
  _FixtureClient(this.local, this.port);
  final HttpClient local;
  final int port;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) {
    if (uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        !const {
          'account.fortisnet.io/v1/vpn',
          'account.fortisnet.io/v1/vpn/bind',
          'vpn.fortisnet.io/api/ip',
          'vpn.fortisnet.io/api/statistics/countries/1d',
          'vpn.fortisnet.io/v1/pins/192.0.2.4.json',
          'vpn.fortisnet.io/api/nodes',
        }.contains('${uri.host}${uri.path}')) {
      throw StateError('Unexpected network destination');
    }
    return local.openUrl(method, Uri.http('127.0.0.1:$port', uri.path));
  }

  @override
  Future<HttpClientRequest> getUrl(Uri uri) => openUrl('GET', uri);
  @override
  void close({bool force = false}) => local.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Unexpected HTTP operation');
}

// A fixture must have the same failure and sign-out semantics as HTTP.
class _BindingFixture extends AccountClient {
  _BindingFixture(this.status);
  final int status;
  @override
  Future<Map<String, dynamic>> request(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (status == 401) {
      session = null;
      throw const AccountFailure('Session expired. Sign in again.');
    }
    if (status == 503) {
      throw const AccountFailure(
        'Service temporarily unavailable. Retry in a moment.',
      );
    }
    if (status == 409) {
      throw const AccountFailure(
        'Free access is busy. Try again later. Your free time has not been used.',
        'free_busy',
      );
    }
    return {'accepted': true};
  }
}

void main() {
  for (final status in [200, 401, 409, 503]) {
    test('fixture and loopback agree on bind $status', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        expectRelease(request);
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/vpn/bind');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer fixture',
        );
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'connect': true,
        });
        request.response.headers.set('set-cookie', 'session=SECRET');
        request.response.headers.set('x-SECRET', 'SECRET');
        request.response.statusCode = status;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(
            status == 200
                ? {'accepted': true}
                : {'error': status == 409 ? 'free_busy' : 'unavailable'},
          ),
        );
        await request.response.close();
      });
      Future<Object> result(AccountClient api) async {
        api.session = 'fixture';
        try {
          return [
            await api.request('vpn/bind', {'connect': true}),
            api.session,
          ];
        } on AccountFailure catch (e) {
          return [e.message, e.code, api.session];
        }
      }

      final actual = await HttpOverrides.runZoned(
        () => result(AccountClient()),
        createHttpClient: (context) => _FixtureClient(
          _Local().createHttpClient(context)..findProxy = (_) => 'DIRECT',
          server.port,
        ),
      );
      final event = diagnostics.operations.first;
      expect(jsonDecode(event.requestHeaders!)['authorization'], '[masked]');
      expect(jsonDecode(event.requestHeaders!)['x-fortis-app'], contains('+'));
      expect(jsonDecode(event.responseHeaders!)['set-cookie'], '[masked]');
      expect(jsonDecode(event.requestBody!), {'connect': true});
      expect(
        jsonDecode(event.responseBody!),
        status == 200
            ? {'accepted': true}
            : {'error': status == 409 ? 'free_busy' : 'unavailable'},
      );
      expect(event.previews.toString(), isNot(contains('SECRET')));
      expect(event.previews.toString(), isNot(contains('fixture')));
      expect(Diagnostics.exportView([event]), isNot(contains('authorization')));
      expect(actual, await result(_BindingFixture(status)));
    });
  }

  final port = Platform.environment['LOCAL_ACCOUNT_PORT'];
  if (port != null) {
    test(
      'trial, expiry, pending purchase, payment, renewal and refund',
      () async {
        final api = AccountClient()
          ..session = Platform.environment['LOCAL_ACCOUNT_SESSION']!;
        await HttpOverrides.runZoned(
          () async {
            Future<AccountPlan> plan() async =>
                AccountPlan.fromJson(await api.request('vpn'));
            expect((await plan()).free, isTrue);
            expect((await plan()).active(DateTime.now()), isFalse);
            final pending = await plan();
            expect(pending.pendingCheckout, isTrue);
            expect(pending.canSubscribe, isFalse);
            final paid = await plan();
            expect(paid.active(DateTime.now()), isTrue);
            expect(paid.canSubscribe, isFalse);
            final renewed = await plan();
            expect(renewed.expires!.isAfter(paid.expires!), isTrue);
            expect((await plan()).active(DateTime.now()), isFalse);
          },
          createHttpClient: (context) => _FixtureClient(
            _Local().createHttpClient(context)..findProxy = (_) => 'DIRECT',
            int.parse(port),
          ),
        );
      },
    );
  }
  test(
    'statistics and pin requests send the release even on failure',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final paths = <String>[];
      server.listen((request) async {
        expectRelease(request);
        paths.add(request.uri.path);
        request.response.statusCode = 503;
        await request.response.close();
      });
      await HttpOverrides.runZoned(
        () async {
          await expectLater(fetchStatistics('1d'), throwsFormatException);
          await expectLater(gatewayGroup(null), throwsA(isA<HttpException>()));
          await expectLater(
            gatewayGroup('192.0.2.4'),
            throwsA(isA<HttpException>()),
          );
        },
        createHttpClient: (context) => _FixtureClient(
          _Local().createHttpClient(context)..findProxy = (_) => 'DIRECT',
          server.port,
        ),
      );
      expect(paths, [
        '/api/statistics/countries/1d',
        '/api/nodes',
        '/api/nodes', // One retry on transient listing failure.
        '/v1/pins/192.0.2.4.json',
      ]);
    },
  );

  test('isolated account, discovery and independent exit check', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <String>[];
    server.listen((request) async {
      expectRelease(request);
      calls.add(request.uri.path);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(
          request.uri.path == '/v1/vpn'
              ? {'trial': 'eligible', 'devices': []}
              : {
                  'clientIp': '192.0.2.4',
                  'version': 1,
                  'nodes': [],
                  'serverTime': DateTime.now().millisecondsSinceEpoch ~/ 1000,
                },
        ),
      );
      await request.response.close();
    });
    final overrides = HttpOverrides.current;
    HttpClient create(SecurityContext? context) => _FixtureClient(
      (overrides?.createHttpClient(context) ??
            _Local().createHttpClient(context))
        ..findProxy = (_) => 'DIRECT',
      server.port,
    );
    await HttpOverrides.runZoned(() async {
      expect((await AccountClient().request('vpn'))['trial'], 'eligible');
      await fetchScope('/api/nodes');
      expect(await verifyExit('192.0.2.4'), ExitEvidence.matched);
      expect(await verifyExit('192.0.2.5'), ExitEvidence.mismatch);
      expect(
        () => HttpClient().getUrl(Uri.https('example.invalid', '/')),
        throwsStateError,
      );
    }, createHttpClient: create);
    expect(calls, ['/v1/vpn', '/api/nodes', '/api/ip', '/api/ip']);
  });
}

class _Local extends HttpOverrides {}
