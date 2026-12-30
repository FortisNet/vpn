import 'dart:async';
import 'dart:io';

typedef OriginExchange = Future<String?> Function(String id, String? candidate);

/// Owns the short handoff between observing the address while disconnected
/// and the provider acknowledging it. Never persist or look up an address.
class SessionOrigin {
  SessionOrigin(this.changed);
  final void Function() changed;

  String? _candidate, _id, _address;
  String? get address => _address;
  int _generation = 0, _failures = 0;
  bool _pending = false, _done = false, _masked = false;
  Timer? _retry;

  void prepare(String? address) {
    _candidate = address;
  }

  void cancelAttempt() => _candidate = null;

  void suspend() {
    _generation++;
    _pending = false;
    _failures = 0;
    _retry?.cancel();
    _retry = null;
  }

  void reset() {
    suspend();
    _id = _address = _candidate = null;
    _done = false;
  }

  void observe(String id, OriginExchange? exchange, {required bool hidden}) {
    if (_id != id || _masked != hidden) {
      final candidate = _candidate;
      reset();
      _id = id;
      _masked = hidden;
      _address = hidden ? null : candidate;
    }
    if (exchange == null ||
        _pending ||
        _done ||
        _retry != null ||
        _failures >= 4) {
      return;
    }
    unawaited(_exchange(exchange, id, _generation));
  }

  Future<void> _exchange(
    OriginExchange exchange,
    String id,
    int generation,
  ) async {
    _pending = true;
    try {
      // A missing response is transient. An empty response acknowledges a
      // provider with no origin (for example a start from system settings).
      final reply = await exchange(
        id,
        _masked ? '!' : _address,
      ).timeout(const Duration(seconds: 3));
      if (generation != _generation) return;
      if (reply == null ||
          (reply.isNotEmpty && InternetAddress.tryParse(reply) == null)) {
        throw const FormatException();
      }
      _done = true;
      final next = _masked || reply.isEmpty ? null : reply;
      if (next != _address) {
        _address = next;
        changed();
      }
    } catch (_) {
      if (generation != _generation) return;
      // Retry only this session. Returning to the foreground renews the budget.
      if (++_failures < 4) {
        _retry = Timer(Duration(seconds: 1 << (_failures - 1)), () {
          _retry = null;
          if (generation == _generation) {
            unawaited(_exchange(exchange, id, generation));
          }
        });
      }
    } finally {
      if (generation == _generation) _pending = false;
    }
  }
}
