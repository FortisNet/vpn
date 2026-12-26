import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

// Only fixed labels and numeric metadata cross this boundary. Never retain
// credentials, request bodies, exception messages, IPs or native payloads.
final diagnostics = Diagnostics();

class DiagnosticEvent {
  DiagnosticEvent._(
    this.operation,
    this.result, {
    this.id,
    this.start,
    this.status,
    this.elapsed,
    this.sent,
    this.received,
    this.native = false,
  });
  final DateTime time = DateTime.now().toUtc();
  final DateTime? start;
  final String operation, result;
  final int? id, status, elapsed, sent, received;
  final bool native;

  String get summary => [
    if (id == null) operation else '#$id $operation',
    if (status == 0) 'no response' else if (status != null) 'HTTP $status',
    if (result.isNotEmpty) result,
    if (elapsed != null) '$elapsed ms',
  ].join(' · ');
  String get line => '${time.toIso8601String()}  $summary';
  bool get isRequest =>
      operation.startsWith('GET ') ||
      operation.startsWith('POST ') ||
      operation.startsWith('HEAD ');
  bool get failed =>
      (status ?? 0) >= 400 ||
      RegExp(
        r'failed|error|timeout|invalid|denied|wrongGateway|unconfigured',
        caseSensitive: false,
      ).hasMatch(summary);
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
      'Source': native ? 'Native VPN' : 'Flutter',
      if (start != null || result == 'started')
        'Started (UTC)': (start ?? time).toIso8601String(),
      if (result != 'started')
        (start != null ? 'Finished (UTC)' : 'Recorded (UTC)'): time
            .toIso8601String(),
      if (elapsed != null) 'Duration': '$elapsed ms',
      if (status != null)
        'Response': status == 0 ? 'No response' : 'HTTP $status',
      if (result.isNotEmpty) 'Result': result == 'started' ? 'Started' : result,
      if (sent != null) 'Request body': '$sent bytes',
      if (received != null) 'Response body': '$received bytes',
      if (operation == 'FortisWire' && result.contains('handshake'))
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
  List<String> get newest => events.map((e) => e.line).toList();
  DiagnosticEvent latest(DiagnosticEvent event) {
    if (event.id != null && event.result == 'started') {
      for (final e in _entries) {
        if (e.id == event.id && e.result != 'started') return e;
      }
    }
    return event;
  }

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
          'notifications/push',
          'vpn/payment-status',
          'vpn/purchase-check',
          'vpn/device/backup',
          'vpn/device/backup-confirm',
          'vpn/device/history',
          'vpn/device/link',
          'vpn/device/recovery-approval',
          'vpn/device/remove',
          'vpn/checkout',
          'vpn/trial/challenge',
          'vpn/trial/confirm',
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
    if (event case [int route, int status, int ms, int complete]) {
      final path = switch (route) {
        1 => 'POST vpn /api/enroll',
        2 => 'POST vpn /api/lease',
        3 => 'GET vpn /api/nodes',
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
          status: status,
          elapsed: ms,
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
    _add(DiagnosticEvent._(operation, result, native: true));
  }

  Trace pins() => Trace._(this, 'GET vpn /v1/pins/….json');
  Trace statistics() => Trace._(this, 'GET vpn /api/statistics/countries/…');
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
  Trace _native(String method) => Trace._(
    this,
    'VPN ${const {"status", "connect", "disconnect", "switch", "install", "gateways", "bundledIssuer", "activateAccount", "recoverAccount", "renewAccount", "request", "enroll", "forget", "scope", "revocationID", "lastFailure", "start", "stop"}.contains(method) ? method : "operation"}',
  );
}

class Trace {
  final Diagnostics _log;
  final int _epoch;
  final String _label;
  final _watch = Stopwatch()..start();
  int? status, sent, received;
  final int _id;
  late final DateTime _start;
  bool _done = false;
  Trace._(Diagnostics log, String label)
    : _log = log,
      _epoch = log._epoch,
      _id = ++log._sequence,
      _label = label {
    final event = DiagnosticEvent._(label, 'started', id: _id);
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
        status: status,
        elapsed: _watch.elapsedMilliseconds,
        sent: sent,
        received: received,
      ),
    );
  }

  void success() => _finish('OK');
  void failure(Object error) => _finish(switch (error) {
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
