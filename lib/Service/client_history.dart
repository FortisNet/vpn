import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'resource_history.dart';

typedef MinuteTransfer = ({int minute, int down, int up});

/// Numeric counters only. Never pass account, gateway or destination data here.
class UsageBucket {
  UsageBucket(this.slot);

  final int slot;
  int down = 0, up = 0, milliseconds = 0;
  int cpuTicks = 0, cpuMs = 0, peakMemory = 0;
  int lossSum = 0, lossCount = 0, jitterSum = 0, jitterCount = 0;

  double? get cpu => cpuMs == 0 ? null : cpuTicks / cpuMs / 100;
  double? get loss => lossCount == 0 ? null : lossSum / lossCount / 10;
  double? get jitter => jitterCount == 0 ? null : jitterSum / jitterCount;

  void add(UsageBucket other) {
    down += other.down;
    up += other.up;
    milliseconds += other.milliseconds;
    cpuTicks += other.cpuTicks;
    cpuMs += other.cpuMs;
    if (other.peakMemory > peakMemory) peakMemory = other.peakMemory;
    lossSum += other.lossSum;
    lossCount += other.lossCount;
    jitterSum += other.jitterSum;
    jitterCount += other.jitterCount;
  }

  List<int> toJson() => [
    slot,
    down,
    up,
    milliseconds,
    cpuTicks,
    cpuMs,
    peakMemory,
    lossSum,
    lossCount,
    jitterSum,
    jitterCount,
  ];

  factory UsageBucket.decode(Object? data) {
    if (data is! List ||
        data.length != 11 ||
        data.any((v) => v is! int || v < 0)) {
      throw const FormatException();
    }
    return UsageBucket(data[0])
      ..down = data[1]
      ..up = data[2]
      ..milliseconds = data[3]
      ..cpuTicks = data[4]
      ..cpuMs = data[5]
      ..peakMemory = data[6]
      ..lossSum = data[7]
      ..lossCount = data[8]
      ..jitterSum = data[9]
      ..jitterCount = data[10];
  }
}

class ClientHistory extends ChangeNotifier with WidgetsBindingObserver {
  ClientHistory({
    required this.file,
    required this.readEnabled,
    required this.writeEnabled,
    this.clock = DateTime.now,
  });
  static const _key = 'fortis.vpn.usage.enabled.v1';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
    mOptions: MacOsOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
      usesDataProtectionKeychain: true,
    ),
  );
  static final shared = ClientHistory(
    file: () async => File(
      '${(await getApplicationCacheDirectory()).path}/vpn-usage-v1.json',
    ),
    readEnabled: () async => await _storage.read(key: _key) != 'false',
    writeEnabled: (enabled) =>
        _storage.write(key: _key, value: enabled.toString()),
  );
  final Future<File> Function() file;
  final Future<bool> Function() readEnabled;
  final Future<void> Function(bool) writeEnabled;
  final DateTime Function() clock;
  static const capacity = 7 * 96;
  static const interval = 900000;
  int get slot => clock().millisecondsSinceEpoch ~/ interval;
  final _ring = List<UsageBucket?>.filled(capacity, null);
  // Keep minute precision for the footer without changing the on-disk
  // 15-minute history. A slot's timestamp distinguishes gaps from zero bytes.
  final _minutes = List<MinuteTransfer?>.filled(ResourceHistory.capacity, null);

  List<MinuteTransfer?> transferWindow(int endMinute) {
    return List.generate(_minutes.length, (i) {
      final minute = endMinute - _minutes.length + 1 + i;
      final point = _minutes[minute % _minutes.length];
      return point?.minute == minute ? point : null;
    }, growable: false);
  }

  void _recordMinute(int minute, int down, int up) {
    final index = minute % _minutes.length;
    final previous = _minutes[index];
    if (previous != null && previous.minute == minute) {
      down += previous.down;
      up += previous.up;
    }
    _minutes[index] = (minute: minute, down: down, up: up);
  }

  bool enabled = false, ready = false, saving = false;
  String? warning;
  Future<void>? _startup;
  Future<void> _pending = Future.value();
  Timer? _flushTimer, _expiry;
  bool _dirty = false;
  int _revision = 0;
  int get revision => _revision;

  Future<void> start() => _startup ??= _load();

  bool _valid(int n, int now) => n <= now && n > now - capacity;
  List<UsageBucket> get entries {
    final now = slot;
    return _ring
        .whereType<UsageBucket>()
        .where((b) => _valid(b.slot, now))
        .toList()
      ..sort((a, b) => a.slot.compareTo(b.slot));
  }

  Future<void> _load() async {
    try {
      enabled = await readEnabled();
      if (!enabled) {
        await _delete();
      } else {
        final cache = await file();
        final partial = File('${cache.path}.tmp');
        if (await partial.exists()) await partial.delete();
        if (await cache.exists()) {
          if (await cache.length() > 262144) throw const FormatException();
          final data = jsonDecode(await cache.readAsString());
          if (data is! List || data.length > capacity) {
            throw const FormatException();
          }
          final now = slot;
          for (final item in data) {
            final b = UsageBucket.decode(item);
            if (_valid(b.slot, now)) {
              _ring[b.slot % capacity] = b;
            } else {
              _dirty = true;
            }
          }
          if (_dirty) await flush();
        }
        _scheduleExpiry();
      }
    } on FormatException {
      _ring.fillRange(0, capacity, null);
      warning = 'Unreadable history was reset.';
      _dirty = true;
      await flush();
    } catch (_) {
      warning = 'Local history storage is unavailable.';
    }
    ready = true;
    WidgetsBinding.instance.addObserver(this);
    notifyListeners();
  }

  void record({
    required int down,
    required int up,
    required int elapsedMs,
    double? cpu,
    int? memory,
    int? lossPermille,
    int? jitterMs,
  }) {
    if (!ready || !enabled || saving || elapsedMs <= 0 || down < 0 || up < 0) {
      return;
    }
    final timestamp = clock().millisecondsSinceEpoch;
    _recordMinute(timestamp ~/ 60000, down, up);
    final now = timestamp ~/ interval;
    final index = now % capacity;
    if (_ring[index]?.slot != now) {
      _ring[index] = UsageBucket(now);
      _scheduleExpiry();
    }
    final b = _ring[index]!;
    b.down += down;
    b.up += up;
    b.milliseconds += elapsedMs;
    if (cpu != null && cpu.isFinite && cpu >= 0) {
      b.cpuTicks += (cpu * 100).round() * elapsedMs;
      b.cpuMs += elapsedMs;
    }
    if (memory != null && memory > b.peakMemory) b.peakMemory = memory;
    if (lossPermille != null && lossPermille >= 0 && lossPermille <= 1000) {
      b.lossSum += lossPermille;
      b.lossCount++;
    }
    if (jitterMs != null && jitterMs >= 0 && jitterMs <= 5000) {
      b.jitterSum += jitterMs;
      b.jitterCount++;
    }
    _dirty = true;
    _flushTimer ??= Timer(const Duration(minutes: 1), flush);
    notifyListeners();
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    final first = entries.firstOrNull;
    if (first == null) return;
    final deadline = DateTime.fromMillisecondsSinceEpoch(
      (first.slot + capacity) * interval,
    );
    _expiry = Timer(deadline.difference(clock()), () {
      final now = slot;
      for (int i = 0; i < capacity; i++) {
        final b = _ring[i];
        if (b != null && !_valid(b.slot, now)) _ring[i] = null;
      }
      _dirty = true;
      unawaited(flush());
      _scheduleExpiry();
      notifyListeners();
    });
  }

  Future<void> _delete() async {
    final cache = await file();
    for (final target in [cache, File('${cache.path}.tmp')]) {
      if (await target.exists()) await target.delete();
    }
  }

  Future<void> flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!enabled || !_dirty) return _pending;
    _dirty = false;
    _pending = _pending.then((_) async {
      if (!enabled) return;
      try {
        final cache = await file();
        final snapshot = entries;
        if (snapshot.isEmpty) {
          await _delete();
          return;
        }
        final temp = File('${cache.path}.tmp');
        await temp.writeAsString(jsonEncode(snapshot), flush: true);
        await temp.rename(cache.path);
      } catch (_) {
        _dirty = true;
        warning = 'Could not save local history.';
        notifyListeners();
      }
    });
    return _pending;
  }

  Future<void> setEnabled(bool value) async {
    if (!ready || saving) return;
    saving = true;
    enabled = false;
    _revision++;
    _flushTimer?.cancel();
    _flushTimer = null;
    _expiry?.cancel();
    _ring.fillRange(0, capacity, null);
    _minutes.fillRange(0, _minutes.length, null);
    _dirty = false;
    warning = null;
    notifyListeners();
    try {
      await _pending;
      if (!value) {
        try {
          await writeEnabled(false);
        } finally {
          await _delete();
        }
      }
      if (value) {
        await _delete();
        await writeEnabled(true);
      }
      enabled = value;
    } catch (_) {
      warning = 'Could not update local storage. Please retry.';
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(flush());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _expiry?.cancel();
    _flushTimer?.cancel();
    super.dispose();
  }
}
