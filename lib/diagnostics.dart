import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import 'Service/app_release.dart';
import 'http_preview.dart';

// Only fixed labels, numeric metadata and sanitized previews enter the ring.
// Never retain raw headers, payloads, credentials, addresses or exceptions.
final diagnostics = Diagnostics();

class DiagnosticEvent {
  DiagnosticEvent._(
    this.operation,
    this.result, {
    this.id,
    this.start,
    this.status,
    this.elapsed,
    this.headersMs,
    this.bodyMs,
    this.sent,
    this.received,
    this.native = false,
    this.requestInfo,
    this.responseInfo,
    this.requestHeaders,
    this.responseHeaders,
    this.requestBody,
    this.responseBody,
  });
  final DateTime time = DateTime.now().toUtc();
  final DateTime? start;
  final String operation, result;
  final int? id, status, elapsed, sent, received;
  final int? headersMs, bodyMs;
  final bool native;
  final String? requestInfo, responseInfo;
  final String? requestHeaders, responseHeaders, requestBody, responseBody;

  Map<String, String> get previews {
    if (!isRequest) return const {};
    final unavailable = pending ? 'Pending' : 'Unavailable';
    return {
      'Request headers': requestHeaders ?? unavailable,
      'Request body': method == 'POST' ? requestBody ?? unavailable : 'No body',
      'Response headers': responseHeaders ?? unavailable,
      'Response body': method == 'HEAD' || status == 304 || status == 204
          ? 'No body'
          : responseBody ?? unavailable,
    };
  }

  String? get method => isRequest ? operation.split(' ').first : null;
  String get description => [
    isRequest ? operation.substring(operation.indexOf(' ') + 1) : operation,
    if (status == 0) 'no response' else if (status != null) 'HTTP $status',
    if (result.isNotEmpty) result,
    if (elapsed != null) '$elapsed ms',
  ].join(' · ');
  String get summary =>
      [if (id != null) '#$id', ?method, description].join(' ');
  String get line => [
    '${time.toIso8601String()}  $summary',
    if (sent != null) 'sent $sent B',
    if (received != null) 'received $received B',
    if (headersMs != null) 'to headers $headersMs ms',
    if (bodyMs != null) 'body read $bodyMs ms',
    if (requestInfo != null) 'request $requestInfo',
    if (responseInfo != null) 'response $responseInfo',
  ].join(' · ');
  // Events are immutable. Build the search index once, only from text that
  // is already safe to display. Never index raw payloads or query parameters.
  late final String searchText = [
    line,
    source,
    ...details.values,
    ...previews.values,
    if (pending) 'pending',
    if (failed) 'failure',
    if (start != null || pending)
      (start ?? time).toLocal().toIso8601String().substring(11, 19),
  ].join('\n').toLowerCase();

  bool get isRequest =>
      operation.startsWith('GET ') ||
      operation.startsWith('POST ') ||
      operation.startsWith('HEAD ');
  bool get pending => result == 'started';
  bool get slow => (elapsed ?? 0) >= 1000;
  String get source => native ? 'Native VPN' : 'Flutter';

  late final bool failed =
      status == 0 ||
      (status ?? 0) >= 400 ||
      RegExp(
        r'failed|error|timeout|invalid|denied|wrongGateway|unconfigured|rejected|busy',
        caseSensitive: false,
      ).hasMatch(result);
  Map<String, String> get details {
    final parts = operation.split(' ');
    final host = switch (parts.elementAtOrNull(1)) {
      'vpn' => 'vpn.fortisnet.io',
      'account' => 'account.fortisnet.io',
      _ => 'example.com',
    };
    return {
      if (id != null) 'Request ID': '#$id',
      if (isRequest) ...{
        'Method': parts.first,
        'Endpoint': 'https://$host${parts.elementAtOrNull(2) ?? "/"}',
      } else
        'Operation': operation,
      if (isRequest)
        'Service': switch (host) {
          'account.fortisnet.io' => 'FortisNet account',
          'vpn.fortisnet.io' => 'Fortis VPN',
          _ => 'Connectivity check',
        },
      if (status != null && status != 0)
        'HTTP category': switch (status!) {
          >= 500 => 'Server error',
          >= 400 => 'Client error',
          >= 300 => 'Redirection',
          >= 200 => 'Success',
          _ => 'Informational',
        },
      if (slow) 'Latency': 'Slow (at least 1 second)',
      if (start != null || result == 'started')
        'Started (UTC)': (start ?? time).toIso8601String(),
      if (result != 'started')
        (start != null && !native ? 'Finished (UTC)' : 'Recorded (UTC)'): time
            .toIso8601String(),
      if (elapsed != null) 'Duration': '$elapsed ms',
      if (headersMs != null) 'Time to response headers': '$headersMs ms',
      if (bodyMs != null) 'Read response body': '$bodyMs ms',
      if (status != null)
        'Response': status == 0 ? 'No response' : 'HTTP $status',
      if (result.isNotEmpty) 'Result': result == 'started' ? 'Started' : result,
      if (sent != null) 'Request size': '$sent bytes',
      if (received != null) 'Response size': '$received bytes',
      if (sent != null && received != null)
        'Combined body size': '${sent! + received!} bytes',
      'Request fields': ?requestInfo,
      'Response summary': ?responseInfo,
      if (operation == 'GET vpn /v1/pins/….json' &&
          result == 'invalid response')
        'Next check': 'The gateway list could not be verified. Check the device clock and app version.'
      else if (status == 429)
        'Next check': 'Wait before retrying. The service is limiting requests.'
      else if ((status ?? 0) >= 500)
        'Next check': 'Check service availability and compare nearby requests.'
      else if (result == 'network error' || result == 'timeout')
        'Next check': 'Compare directory and account requests to isolate connectivity issues.'
      else if (operation == 'FortisWire' && result.contains('handshake'))
        'Next check': 'Check the active tunnel extension and gateway admission logs. An HTTP 200 lease alone does not establish a tunnel.',
    };
  }
}

class Diagnostics extends ChangeNotifier {
  static const capacity = 500;
  final _entries = ListQueue<DiagnosticEvent>();
  int _epoch = 0;
  int _sequence = 0;
  List<DiagnosticEvent> get events => _entries.toList().reversed.toList();
  // Newest first. Keep the completion with its original start time and
  // duration, even when the raw start has rolled out of the ring.
  List<DiagnosticEvent> get operations {
    final seen = <int>{};
    return [
      for (final event in events)
        if (event.id == null || seen.add(event.id!)) event,
    ];
  }

  List<String> get newest => events.map((e) => e.line).toList();
  DiagnosticEvent latest(DiagnosticEvent event) {
    if (event.id != null && event.result == 'started') {
      for (final e in _entries) {
        if (e.id == event.id && e.result != 'started') return e;
      }
    }
    return event;
  }

  static String get environment {
    const version = AppRelease.version;
    const build = AppRelease.build;
    return [
      Platform.operatingSystem,
      if (version.isNotEmpty) version,
      if (build.isNotEmpty) '($build)',
    ].join(' ');
  }

  static String exportView(List<DiagnosticEvent> rows) => [
    'FortisNet VPN · $environment · UTC · ${rows.length} operations',
    for (final event in rows.reversed)
      '${event.line} · ${event.source}${event.start == null ? "" : " · started ${event.start!.toIso8601String()}"}',
  ].join('\n');

  String export() =>
      'FortisNet VPN · ${Platform.operatingSystem} · UTC\n${_entries.map((e) => e.line).join('\n')}\n';

  void clear() {
    _epoch++;
    _entries.clear();
    notifyListeners();
  }

  void _add(DiagnosticEvent event) {
    if (_entries.length == capacity) _entries.removeFirst();
    _entries.add(event);
    notifyListeners();
  }

  Future<T> registration<T>(
    RegistrationStep step,
    Future<T> Function() run,
  ) async {
    final trace = Trace._(this, step.label);
    try {
      final value = await run();
      trace.success();
      return value;
    } catch (error) {
      trace.failure(error);
      rethrow;
    }
  }

  Trace trialStart() => Trace._(this, 'Free start tap to verified gateway');

  Trace account(String path, bool post) {
    final route = path.split('?').first;
    final safe =
        const {
          'vpn',
          'vpn/play',
          'vpn/apple',
          'vpn/challenge',
          'vpn/bind',
          'vpn/offer',
          'vpn/app-update',
          'notifications/push',
          'vpn/payment-status',
          'vpn/purchase-check',
          'vpn/device/begin',
          'vpn/device/finish',
          'vpn/device/advert',
          'vpn/device/backup',
          'vpn/device/backup-confirm',
          'vpn/device/history',
          'vpn/device/link',
          'vpn/device/recovery-approval',
          'vpn/device/remove',
          'vpn/checkout',
          'auth/logout',
          'auth/delegate/request',
          'vpn/vouchers/claim',
          'payments',
          'pair',
          'redeem',
        }.contains(route)
        ? route
        : route.startsWith('vpn/devices/')
        ? 'vpn/devices/…'
        : '…';
    return Trace._(this, '${post ? 'POST' : 'GET'} account /v1/$safe');
  }

  void exchange(Object? event) {
    if (event case [
      int route,
      int status,
      int ms,
      int complete,
      ...final preview,
    ]) {
      int? headers, request, response;
      DateTime? started;
      int? size;
      if (preview case [int flags, int sent, int received, ...final timing]) {
        if (timing case [int epochMs, int bytes]) {
          if (epochMs < 0 ||
              epochMs > 253402300799999 ||
              bytes < -1 ||
              bytes > 65536) {
            return;
          }
          started = DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true);
          if (bytes >= 0) size = bytes;
        } else if (timing.isNotEmpty) {
          return;
        }
        if (flags < 0 ||
            flags > 15 ||
            sent < 0 ||
            sent > 32767 ||
            received < 0 ||
            received > 32767) {
          return;
        }
        headers = flags;
        request = sent;
        response = received;
      } else if (preview.isNotEmpty) {
        return;
      }
      final path = switch (route) {
        1 => 'POST vpn /api/enroll',
        2 => 'POST vpn /api/lease',
        3 => 'GET vpn /api/nodes',
        4 => 'POST account /v1/vpn/renew',
        _ => null,
      };
      if (path == null ||
          status < 0 ||
          status > 599 ||
          ms < 0 ||
          ms > 86400000) {
        return;
      }
      _add(
        DiagnosticEvent._(
          path,
          complete == 1 ? 'OK' : 'failed',
          id: ++_sequence,
          status: status,
          elapsed: ms,
          start: started,
          received: size,
          requestHeaders: headers == null
              ? null
              : HttpPreview.nativeHeaders(headers, outgoing: true),
          responseHeaders: headers == null || status == 0
              ? null
              : HttpPreview.nativeHeaders(headers, outgoing: false),
          requestBody: request == null ? null : HttpPreview.nativeBody(request),
          responseBody: response == null
              ? null
              : HttpPreview.nativeBody(response),
          native: true,
        ),
      );
    }
  }

  void tunnelState(String state) {
    if (const {
      'connected',
      'connecting',
      'disconnecting',
      'disconnected',
      'recovering',
      'unknown',
    }.contains(state)) {
      _add(DiagnosticEvent._('Tunnel', state, native: true));
    }
  }

  void startFailure(Object? code) {
    final (operation, result) = switch (code) {
      1 => ('POST vpn /api/lease', 'failed before handshake'),
      2 => ('FortisWire', 'handshake failed before tunnel activation'),
      3 => ('FortisWire', 'setup timeout'),
      4 => ('VPN', 'network settings failed'),
      5 => ('VPN', 'access rejected'),
      6 => ('VPN', 'credentials invalid'),
      _ => ('VPN', 'startup failed'),
    };
    _add(
      DiagnosticEvent._(
        operation,
        result,
        native: true,
        id: code == 1 ? ++_sequence : null,
      ),
    );
  }

  Trace pins() => Trace._(this, 'GET vpn /v1/pins/….json');
  Trace statistics({bool detailed = false}) => Trace._(
    this,
    detailed
        ? 'GET vpn /api/statistics/network/…'
        : 'GET vpn /api/statistics/countries/…',
  );
  Trace exitIp() => Trace._(this, 'GET vpn /api/ip');
  Trace directory([String path = '/api/nodes']) => Trace._(
    this,
    path == '/api/nodes'
        ? 'GET vpn /api/nodes'
        : path.startsWith('/api/nodes/near/')
        ? 'GET vpn /api/nodes/near/…'
        : 'GET vpn /api/nodes/…',
  );
  Trace probe() => Trace._(this, 'HEAD example.com');
  Trace _native(String method) {
    const allowed = {
      'accountProof',
      'prepareVpn',
      'productExpiry',
      'status',
      'connect',
      'disconnect',
      'switch',
      'install',
      'gateways',
      'bundledIssuer',
      'activateAccount',
      'recoverAccount',
      'renewAccount',
      'request',
      'enroll',
      'forget',
      'scope',
      'revocationID',
      'lastFailure',
      'start',
      'stop',
      'coverageExtended',
      'devicePublicKey',
      'evidence',
      'lastAdmission',
      'processMetrics',
      'protection',
      'protectionPolicy',
      'reconnectPreference',
      'setReconnect',
      'sync',
      'vpnSettings',
      'withholdRequests',
    };
    return Trace._(
      this,
      'VPN ${allowed.contains(method) ? method : "operation"}',
      fromNative: true,
    );
  }
}

enum RegistrationStep {
  read('Read device binding'),
  create('Create device binding'),
  save('Save device binding'),
  register('Register device'),
  session('Save guest session');

  const RegistrationStep(this.label);
  final String label;
}

class MissingDeviceBinding implements Exception {
  const MissingDeviceBinding();
}

class Trace {
  final Diagnostics _log;
  final int _epoch;
  final String _label;
  final _watch = Stopwatch()..start();
  int? status, sent, received;
  int? _headersMs, _bodyMs;

  // These measure client-observed phases, not server CPU time. A timeout
  // before the end of the body must leave its duration unknown.
  void responseStarted(int code) {
    status = code;
    _headersMs = _watch.elapsedMilliseconds;
  }

  void responseRead() {
    if (_headersMs case final start?) {
      _bodyMs = _watch.elapsedMilliseconds - start;
      received ??= 0;
    }
  }

  String? _requestInfo, _responseInfo;
  String? _requestHeaders, _responseHeaders, _requestBody, _responseBody;

  void sending(HttpClientRequest request) {
    _requestHeaders = HttpPreview.headers(request.headers, outgoing: true);
  }

  void responding(HttpClientResponse response) {
    responseStarted(response.statusCode);
    _responseHeaders = HttpPreview.headers(response.headers, outgoing: false);
  }

  void responseText(String text) => _responseBody = HttpPreview.text(text);
  void responseJson(Object? value) => _responseBody = HttpPreview.body(value);

  // Copy only known field names and fixed outcomes. Never retain a map,
  // a server-supplied message, or any part of the actual proof or session.
  void requestFields(Map<String, dynamic> body) {
    _requestBody = HttpPreview.body(body);
    final keys = switch (_label) {
      'POST account /v1/vpn/bind' => const [
        'device',
        'challenge',
        'proof',
        'connect',
        'product',
        'adaptive',
      ],
      'POST account /v1/vpn/device/begin' => const [
        'platform',
        'device',
        'binding',
      ],
      'POST account /v1/vpn/device/finish' => const [
        'device',
        'proof',
        'challenge',
        'binding',
        'evidence',
      ],
      _ => const <String>[],
    };
    if (keys.isNotEmpty) _requestInfo = keys.where(body.containsKey).join(', ');
  }

  void responseFields(Map<String, dynamic> body) {
    responseJson(body);
    final error = body['error'];
    if (error is String &&
        const {
          'update_required',
          'already_linked',
          'binding_changed',
          'hybrid_required',
          'attestation_required',
          'device_retired',
          'missing_identity',
          'profile_recovered',
          'gateway_full',
          'gateway_busy',
          'issuer_unavailable',
          'free_busy',
          'invalid_challenge',
          'invalid_proof',
        }.contains(error)) {
      _responseInfo = error;
    } else if (_label == 'POST account /v1/vpn/challenge' && status == 200) {
      _responseInfo =
          'challenge ${body["challenge"] is String ? "present" : "missing"}';
    } else if (_label == 'POST account /v1/vpn/bind' && status == 200) {
      _responseInfo =
          'product ${body["product"] is Map ? "present" : "absent"}, profile ${body.containsKey("profile") ? "present" : "absent"}';
    } else if (_label == 'POST account /v1/vpn/device/begin' && status == 200) {
      final policy = switch (body['attestation']) {
        'local' => 'local',
        'signed' => 'signed',
        'attested' => 'attested',
        _ => 'unknown',
      };
      _responseInfo =
          'challenge ${body["challenge"] is String ? "present" : "missing"}, policy $policy';
    } else if (_label == 'POST account /v1/vpn/device/finish' &&
        status == 200) {
      _responseInfo =
          'VPN service ${body["service"] == "vpn" ? "yes" : "no"}, session ${body["session"] is String ? "present" : "missing"}';
    } else if (_label == 'GET account /v1/vpn/offer' && status == 200) {
      _responseInfo =
          'device first ${body["deviceFirst"] == true}, free offer ${body["free"] is Map}';
    }
  }

  final int _id;
  late final DateTime _start;
  bool _done = false;
  final bool fromNative;
  Trace._(Diagnostics log, String label, {this.fromNative = false})
    : _log = log,
      _epoch = log._epoch,
      _id = ++log._sequence,
      _label = label {
    final event = DiagnosticEvent._(
      label,
      'started',
      id: _id,
      native: fromNative,
    );
    _start = event.time;
    _log._add(event);
  }
  void _finish(String outcome) {
    if (_done || _epoch != _log._epoch) return;
    _done = true;
    _log._add(
      DiagnosticEvent._(
        _label,
        outcome,
        id: _id,
        start: _start,
        native: fromNative,
        status: status,
        elapsed: _watch.elapsedMilliseconds,
        headersMs: _headersMs,
        bodyMs: _bodyMs,
        requestHeaders: _requestHeaders,
        responseHeaders: _responseHeaders,
        requestBody: _requestBody,
        responseBody: _responseBody,
        requestInfo: _requestInfo,
        responseInfo: _responseInfo,
        sent: sent,
        received: received,
      ),
    );
  }

  void success() => _finish('OK');
  void failure(Object error) => _finish(switch (error) {
    MissingDeviceBinding() => 'failed · native binding unavailable',
    PlatformException(code: 'key') => 'failed · device key unavailable',
    PlatformException() => 'failed · platform error',
    StateError() => 'failed · invalid state',
    TimeoutException() => 'timeout',
    TlsException() => 'TLS failed',
    SocketException() => 'network error',
    FormatException() => 'invalid response',
    _ => 'failed',
  });
  void native(Object? reply) {
    final state = reply is String ? reply.split(RegExp(r'[ /]')).first : '';
    const allowed = {
      'connected',
      'connecting',
      'recovering',
      'disconnecting',
      'disconnected',
      'active',
      'down',
      'unknown',
      'denied',
      'busy',
      'installed',
      'current',
      'failed',
      'invalid',
      'recoveryFailed',
      'unconfigured',
      'enrollmentFailed',
      'wrongGateway',
      'transport',
      'profile',
      'key',
      'stopped',
      'leaseFailed',
      'handshakeFailed',
      'noDetail',
    };
    _finish(
      allowed.contains(state)
          ? state
          : reply == null
          ? 'no result'
          : 'completed',
    );
  }
}

class VpnChannel extends MethodChannel {
  const VpnChannel(super.name);
  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    final event = diagnostics._native(method);
    try {
      final result = await super.invokeMethod<T>(method, arguments);
      event.native(result);
      return result;
    } catch (error) {
      event.failure(error);
      rethrow;
    }
  }
}
