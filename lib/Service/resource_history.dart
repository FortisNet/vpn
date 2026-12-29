import 'dart:collection';

import 'package:flutter/foundation.dart';

typedef ResourceSample = ({int minute, double? cpu, int? memory});

/// One snapshot per UTC minute. Changing gateways or disconnecting resets
/// traffic counters, but must not erase the app's own resource history.
class ResourceHistory extends ChangeNotifier {
  ResourceHistory({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;
  static const capacity = 120;
  final _points = ListQueue<ResourceSample>(capacity);

  int get _minute => _clock().millisecondsSinceEpoch ~/ 60000;

  void _expire(int now) {
    // A backwards clock correction must not leave future samples in the chart.
    while (_points.isNotEmpty && _points.last.minute > now) {
      _points.removeLast();
    }
    while (_points.isNotEmpty && now - _points.first.minute >= capacity) {
      _points.removeFirst();
    }
  }

  ({int minute, List<ResourceSample> points}) snapshot() {
    final now = _minute;
    _expire(now);
    return (minute: now, points: _points.toList(growable: false));
  }

  void record(double? cpu, int? memory) {
    final now = _minute;
    _expire(now);
    if (cpu != null && (!cpu.isFinite || cpu < 0)) cpu = null;
    if (memory != null && memory < 0) memory = null;
    if (cpu == null && memory == null) return;
    if (_points.isNotEmpty && _points.last.minute == now) {
      // CPU needs two counter reads. Fill a missing first value once the
      // second read arrives, without adding another sample for this minute.
      final old = _points.last;
      cpu = old.cpu ?? cpu;
      memory = old.memory ?? memory;
      if (cpu == old.cpu && memory == old.memory) return;
      _points.removeLast();
    }
    _points.add((minute: now, cpu: cpu, memory: memory));
    notifyListeners();
  }
}
