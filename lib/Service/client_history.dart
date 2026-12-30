import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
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
  // A pause has a byte delta, but no trustworthy per-minute rate. Keep
  // separate start times so a range can include only the second pause.
  static const maxGaps = 16;
  final gaps = <({int start, int down, int up})>[];

  void recover(int start, int down, int up) {
    if (gaps.length == maxGaps) {
      // On unusually frequent wakeups merge only the oldest pair. The
      // earlier start prevents overstating totals for a partial interval.
      final first = gaps.removeAt(0);
      final second = gaps.first;
      gaps[0] = (
        start: first.start < second.start ? first.start : second.start,
        down: first.down + second.down,
        up: first.up + second.up,
      );
    }
    gaps.add((start: start, down: down, up: up));
  }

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
    for (final gap in gaps) ...[gap.start, gap.down, gap.up],
  ];

  factory UsageBucket.decode(Object? data) {
    if (data is! List ||
        data.length < 11 ||
        data.length > 11 + 3 * maxGaps ||
        (data.length - 11) % 3 != 0 ||
        data.any((v) => v is! int || v < 0)) {
      throw const FormatException();
    }
    final bucket = UsageBucket(data[0])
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
    for (var i = 11; i < data.length; i += 3) {
      bucket.recover(data[i], data[i + 1], data[i + 2]);
    }
    return bucket;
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
  // Only the last two hours need minute precision. Older data stays
  // in quarter-hour buckets. Empty minutes remain unknown after a restart.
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

  // The hash only matches a random counter lifetime. It cannot identify a
  // gateway, user or device. Store it atomically with the totals it covers.
  ({String hash, int at, int tick, int down, int up})? _checkpoint;

  ({int down, int up}) recoveredSince(int startMs) {
    var down = 0, up = 0;
    final now = slot;
    for (final b in _ring.whereType<UsageBucket>()) {
      if (!_valid(b.slot, now)) continue;
      for (final gap in b.gaps) {
        if (gap.start < startMs || !_valid(gap.start ~/ interval, now)) {
          continue;
        }
        down += gap.down;
        up += gap.up;
      }
    }
    return (down: down, up: up);
  }

  // Called once per accepted mobile sample. A normal measurement is
  // recorded by record() below. Only fill gaps when that path did not run.
  void checkpoint(
    String session,
    int tick,
    int down,
    int up, {
    required bool measured,
  }) {
    if (!enabled || !ready || saving) return;
    final hash = sha256.convert(utf8.encode(session)).toString();
    final at = clock().millisecondsSinceEpoch;
    final last = _checkpoint;
    _checkpoint = (hash: hash, at: at, tick: tick, down: down, up: up);
    // Establish a durable baseline quickly, then batch steady-state writes.
    if (last?.hash != hash) {
      _flushTimer?.cancel();
      _flushTimer = Timer(const Duration(seconds: 2), flush);
    }
    _markDirty();
    if (last == null) _scheduleExpiry();
    if (measured ||
        last == null ||
        hash != last.hash ||
        tick <= last.tick ||
        at < last.at ||
        !_valid(last.at ~/ interval, slot) ||
        down < last.down ||
        up < last.up ||
        (down == last.down && up == last.up)) {
      return;
    }
    final bucket = _bucket(at ~/ interval);
    bucket.recover(last.at, down - last.down, up - last.up);
    notifyListeners();
  }

  UsageBucket _bucket(int now) {
    final index = now % capacity;
    if (_ring[index]?.slot != now) {
      _ring[index] = UsageBucket(now);
      _scheduleExpiry();
    }
    return _ring[index]!;
  }

  void _markDirty() {
    _dirty = true;
    _flushTimer ??= Timer(const Duration(minutes: 1), flush);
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
          if (await cache.length() > 1048576) throw const FormatException();
          final saved = jsonDecode(await cache.readAsString());
          // Older installations stored only the quarter-hour list.
          final data = saved is Map ? saved['buckets'] : saved;
          if (saved is Map) _restoreRecent(saved);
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
      _minutes.fillRange(0, _minutes.length, null);
      _checkpoint = null;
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

  void _restoreRecent(Map data) {
    final minutes = data['minutes'];
    final now = clock().millisecondsSinceEpoch ~/ 60000;
    if (data['version'] != 2 ||
        minutes is! List ||
        minutes.length > _minutes.length) {
      throw const FormatException();
    }
    for (final line in minutes) {
      if (line is! List ||
          line.length != 3 ||
          line.any((v) => v is! int || v < 0)) {
        throw const FormatException();
      }
      final int minute = line.first;
      if (minute <= now && minute > now - _minutes.length) {
        _recordMinute(minute, line[1], line[2]);
      } else {
        _dirty = true;
      }
    }
    switch (data['checkpoint']) {
      case null:
        break;
      case [String hash, int at, int tick, int down, int up]
          when RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) &&
              at >= 0 &&
              tick >= 0 &&
              down >= 0 &&
              up >= 0:
        if (_valid(at ~/ interval, slot)) {
          _checkpoint = (hash: hash, at: at, tick: tick, down: down, up: up);
        } else {
          _dirty = true;
        }
      default:
        throw const FormatException();
    }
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
    final firstMinute = _minutes.every((point) => point == null);
    _recordMinute(timestamp ~/ 60000, down, up);
    if (firstMinute) _scheduleExpiry();
    final b = _bucket(timestamp ~/ interval);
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
    _markDirty();
    notifyListeners();
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    final deadlines = [
      if (entries.firstOrNull case final first?)
        (first.slot + capacity) * interval,
      if (_checkpoint case final last?)
        (last.at ~/ interval + capacity) * interval,
      for (final point in _minutes.whereType<MinuteTransfer>())
        (point.minute + _minutes.length) * 60000,
    ];
    if (deadlines.isEmpty) return;
    final deadline = DateTime.fromMillisecondsSinceEpoch(
      deadlines.reduce((a, b) => a < b ? a : b),
    );
    _expiry = Timer(deadline.difference(clock()), () {
      final now = slot;
      final minute = clock().millisecondsSinceEpoch ~/ 60000;
      for (final (i, point) in _minutes.indexed) {
        if (point != null &&
            (minute < point.minute ||
                minute - point.minute >= _minutes.length)) {
          _minutes[i] = null;
        }
      }
      if (_checkpoint case final last? when !_valid(last.at ~/ interval, now)) {
        _checkpoint = null;
      }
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
        final recent = transferWindow(clock().millisecondsSinceEpoch ~/ 60000);
        final last = _checkpoint;
        if (snapshot.isEmpty && last == null) {
          await _delete();
          return;
        }
        final temp = File('${cache.path}.tmp');
        await temp.writeAsString(
          jsonEncode({
            'version': 2,
            'buckets': snapshot,
            'minutes': [
              for (final p in recent.whereType<MinuteTransfer>())
                [p.minute, p.down, p.up],
            ],
            if (last != null && _valid(last.at ~/ interval, slot))
              'checkpoint': [last.hash, last.at, last.tick, last.down, last.up],
          }),
          flush: true,
        );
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
    _checkpoint = null;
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
