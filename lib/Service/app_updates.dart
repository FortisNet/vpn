import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app_release.dart';

/// The server chooses a threshold and a destination category. It cannot
/// supply a URL, arbitrary message, or a policy for a different installation.
class AppUpdate {
  const AppUpdate._(this.required, this.target, this.link, this.revision);
  final bool required;
  final String? target;
  final Uri link;
  final int revision;

  static final _format = RegExp(
    r'^(?:0|[1-9]\d{0,5})(?:\.(?:0|[1-9]\d{0,5})){2}\+(?:0|[1-9]\d{0,9})$',
  );

  static AppUpdate parse(
    Map<String, dynamic> data, {
    required String platform,
    required String release,
  }) {
    const invalid = FormatException('Invalid update policy');
    final revision = data['revision'];
    if (data['platform'] != platform ||
        data['release'] != release ||
        revision is! int ||
        revision < 0 ||
        !_format.hasMatch(release)) {
      throw invalid;
    }
    final link = switch ((platform, data['destination'])) {
      ('ios', 'store') => Uri.https('apps.apple.com', '/app/id6847127023'),
      ('android', 'store') => Uri.https(
        'play.google.com',
        '/store/apps/details',
        {'id': 'io.fortisnet.vpn'},
      ),
      ('ios' || 'android' || 'macos', 'website') => Uri.https(
        'vpn.fortisnet.io',
        '/',
      ),
      _ => throw invalid,
    };
    final target = data['target'];
    final status = data['status'];
    if (status == 'current' && target == null) {
      return AppUpdate._(false, null, link, revision);
    }
    if ((status != 'required' && status != 'recommended') ||
        target is! String ||
        !_format.hasMatch(target)) {
      throw invalid;
    }
    final current = release.split(RegExp(r'[.+]')).map(int.parse).toList();
    final newer = target.split(RegExp(r'[.+]')).map(int.parse).toList();
    for (var i = 0; i < current.length; i++) {
      if (current[i] > newer[i]) throw invalid;
      if (current[i] < newer[i]) {
        return AppUpdate._(status == 'required', target, link, revision);
      }
    }
    throw invalid;
  }
}

typedef UpdateCheck = Future<Map<String, dynamic>> Function();

/// Keep a previously confirmed minimum during short outages. Never let a
/// stalled check, reinstall or obsolete response permanently lock the app.
class AppUpdates extends ChangeNotifier {
  AppUpdates(
    this.fetch,
    this.storage, {
    String? platform,
    String? release,
    DateTime Function()? now,
  }) : platform = platform ?? AppRelease.platform,
       release = release ?? AppRelease.release,
       now = now ?? DateTime.now;

  final UpdateCheck fetch;
  final FlutterSecureStorage storage;
  final String platform, release;
  final DateTime Function() now;
  static const _key = 'fortis.vpn.update.v1';
  static const _lifetime = Duration(hours: 24);
  AppUpdate? _policy;
  DateTime? _received;
  bool _closed = false;
  bool initial = true;
  int? _dismissed;
  Future<void>? _pending;
  Future<void> _writes = Future.value();
  bool get blocked => initial || _policy?.required == true;
  AppUpdate? get notice => _policy?.revision == _dismissed ? null : _policy;

  void dismiss() {
    if (_policy?.required == true) return;
    _dismissed = _policy?.revision;
    notifyListeners();
  }

  Future<void> refresh({Future<bool> Function()? withheld}) =>
      _pending ??= _refresh(withheld).whenComplete(() => _pending = null);

  Future<void> _refresh(Future<bool> Function()? withheld) async {
    if (initial) {
      try {
        final raw = await storage
            .read(key: _key)
            .timeout(const Duration(seconds: 1));
        if (raw != null && !_closed) {
          final saved = jsonDecode(raw) as Map<String, dynamic>;
          _apply(saved, DateTime.parse(saved['received'] as String));
        }
      } catch (_) {
        // A missing or locked vault must not prevent the public check.
      }
    }
    if (_closed) return;
    try {
      if (withheld != null && await withheld()) return;
      if (_closed) return;
      final json = await fetch().timeout(const Duration(seconds: 4));
      if (!_closed) accept(json);
    } catch (_) {
      // No network or an invalid reply cannot invent a new restriction.
    } finally {
      if (!_closed && (initial || (_received != null && !_fresh(_received!)))) {
        if (_received != null && !_fresh(_received!)) _policy = null;
        initial = false;
        notifyListeners();
      }
    }
  }

  bool _fresh(DateTime at) {
    final age = now().difference(at);
    return !age.isNegative && age < _lifetime;
  }

  bool _apply(Map<String, dynamic> json, DateTime at) {
    final policy = AppUpdate.parse(json, platform: platform, release: release);
    if (!_fresh(at) || policy.revision < (_policy?.revision ?? 0)) return false;
    _policy = policy;
    _received = at;
    return true;
  }

  // A bind can return a newer minimum while an earlier check is in flight.
  void accept(Map<String, dynamic> json) {
    if (_closed || !_apply(json, now())) return;
    initial = false;
    notifyListeners();
    // Serialize writes so a delayed save cannot undo a rollback.
    final value = _policy!.required
        ? jsonEncode({
            for (final field in [
              'release',
              'platform',
              'destination',
              'revision',
              'target',
              'status',
            ])
              field: json[field],
            'received': _received!.toUtc().toIso8601String(),
          })
        : null;
    _writes = _writes.then((_) => _persist(value));
  }

  Future<void> _persist(String? value) async {
    try {
      if (value == null) {
        await storage.delete(key: _key);
      } else {
        await storage.write(key: _key, value: value);
      }
    } catch (_) {
      // Continue enforcing the in-memory decision if the vault is locked.
    }
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
