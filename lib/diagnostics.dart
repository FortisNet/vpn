import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

// Only fixed labels and numeric metadata cross this boundary. Never retain
// credentials, request bodies, exception messages, IPs or native payloads.
final diagnostics = Diagnostics();

class Diagnostics extends ChangeNotifier {
  static const capacity = 500;
  final _entries = ListQueue<String>();
  int _epoch = 0;
  int _sequence = 0;
  List<String> get newest => _entries.toList().reversed.toList();
  String export() =>
      'FortisNet VPN · ${Platform.operatingSystem} · UTC\n${_entries.join('\n')}\n';

  void clear() {
    _epoch++;
    _entries.clear();
    notifyListeners();
  }

  void _add(String text) {
    if (_entries.length == capacity) _entries.removeFirst();
    _entries.add('${DateTime.now().toUtc().toIso8601String()}  $text');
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
      final response = status == 0 ? 'no response' : 'HTTP $status';
      _add('$path · $response · ${complete == 1 ? "OK" : "failed"} · $ms ms');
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
      _add('Tunnel · $state');
    }
  }

  void startFailure(Object? code) {
    _add(switch (code) {
      1 => 'POST vpn /api/lease · failed before handshake',
      2 => 'FortisWire · handshake failed before tunnel activation',
      3 => 'FortisWire · setup timeout',
      4 => 'VPN · network settings failed',
      _ => 'VPN · startup failed',
    });
  }

  Trace exitIp() => Trace._(this, 'GET vpn /api/ip');
  Trace directory() => Trace._(this, 'GET vpn /api/nodes');
  Trace probe() => Trace._(this, 'HEAD example.com');
  Trace _native(String method) => Trace._(
    this,
    'VPN ${const {"status", "connect", "disconnect", "switch", "install", "gateways", "bundledIssuer", "activateAccount", "recoverAccount", "request", "enroll", "forget", "scope", "revocationID", "lastFailure", "start", "stop"}.contains(method) ? method : "operation"}',
  );
}

class Trace {
  final Diagnostics _log;
  final int _epoch;
  final String _label;
  final _watch = Stopwatch()..start();
  int? status;
  bool _done = false;
  Trace._(Diagnostics log, String label)
    : _log = log,
      _epoch = log._epoch,
      _label = '#${++log._sequence} $label' {
    log._add('$_label · started');
  }
  void _finish(String outcome) {
    if (_done || _epoch != _log._epoch) return;
    _done = true;
    _log._add(
      '$_label · ${status == null ? "" : "HTTP $status · "}$outcome · ${_watch.elapsedMilliseconds} ms',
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
