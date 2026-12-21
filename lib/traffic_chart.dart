import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'palette.dart';
import 'Service/client_history.dart';

typedef Rate = ({double down, double up, int time});

/// One minute of inner IP throughput. Never bridge a gap or a counter reset.
class TrafficHistory {
  TrafficHistory({this.recorder});
  final ClientHistory? recorder;
  int? _historyRevision;
  int? _lossPermille, _jitterMs;
  final samples = <Rate>[];
  List<TrafficPoint>? _points;
  List<TrafficPoint> get _plot => _points ??= trafficPoints(samples);
  int? _time, _cpuMicros, memoryBytes;
  double? cpuPercent;
  String packetLoss = '—', jitter = '—';

  bool degraded = false;
  void _quality(String? tag) {
    degraded = false;
    packetLoss = jitter = '—';
    _lossPermille = _jitterMs = null;
    final values = tag?.split(':');
    if (values == null || values.length != 3) return;
    final loss = int.tryParse(values[1]);
    final ms = int.tryParse(values[2]);
    degraded =
        (loss != null && loss >= 50 && loss <= 1000) ||
        (ms != null && ms >= 80 && ms <= 5000);
    if (loss != null && loss >= 0 && loss <= 1000) {
      _lossPermille = loss;
      packetLoss = '${(loss / 10).toStringAsFixed(1)}%';
    }
    if (ms != null && ms >= 0 && ms <= 5000) {
      _jitterMs = ms;
      jitter = '$ms ms';
    }
  }

  String get appCpu =>
      cpuPercent == null ? '—' : '${cpuPercent!.toStringAsFixed(1)}%';
  String get appMemory => memoryBytes == null
      ? '—'
      : '${(memoryBytes! / 1048576).toStringAsFixed(1)} MiB';
  int _down = 0, _up = 0;

  void clear() {
    _points = null;
    samples.clear();
    _quality(null);
    _time = _cpuMicros = memoryBytes = null;
    cpuPercent = null;
  }

  void update(List<String> fields, {bool singleProcess = false}) {
    final quality = fields.lastOrNull?.startsWith('q:') == true
        ? fields.last
        : null;
    if (quality != null) fields = fields.sublist(0, fields.length - 1);
    if (![3, 5, 7].contains(fields.length)) return clear();
    final time = int.tryParse(fields[0]);
    final down = int.tryParse(fields[1]);
    final up = int.tryParse(fields[2]);
    if (time == null ||
        down == null ||
        up == null ||
        time < 0 ||
        down < 0 ||
        up < 0) {
      return clear();
    }
    // A status event and the chart timer can read the same observation.
    if (time == _time && down == _down && up == _up) return;
    final elapsed = time - (_time ?? time);
    if (elapsed <= 0 || elapsed > 15000000000 || down < _down || up < _up) {
      clear();
    } else {
      if (elapsed < 500000000) return;
      final scale = 8e9 / elapsed;
      _points = null;
      samples.removeWhere((r) => time - r.time > 60000000000);
      samples.add((
        down: (down - _down) * scale,
        up: (up - _up) * scale,
        time: time,
      ));
    }
    _quality(quality);
    // CPU microseconds across all threads, measured against monotonic ns.
    // 100% is one full core. Never claim partial Apple data as the total.
    final extra = fields.skip(3).map(int.tryParse).toList();
    final valid =
        extra.length == (singleProcess ? 2 : 4) &&
        extra.every((v) => v != null && v >= 0);
    final cpu = valid ? extra[0]! + (singleProcess ? 0 : extra[2]!) : null;
    memoryBytes = valid ? extra[1]! + (singleProcess ? 0 : extra[3]!) : null;
    cpuPercent =
        cpu != null && _cpuMicros != null && cpu >= _cpuMicros! && elapsed > 0
        ? (cpu - _cpuMicros!) * 100000 / elapsed
        : null;
    final usage = recorder ?? ClientHistory.shared;
    if (_time != null && _historyRevision == usage.revision && usage.enabled) {
      usage.record(
        down: down - _down,
        up: up - _up,
        elapsedMs: elapsed ~/ 1000000,
        cpu: cpuPercent,
        memory: memoryBytes,
        lossPermille: _lossPermille,
        jitterMs: _jitterMs,
      );
    }
    _historyRevision = usage.revision;
    _cpuMicros = cpu;
    _time = time;
    _up = up;
    _down = down;
  }
}

String formatRate(double? n) {
  if (n == null) return '—';
  if (n >= 1e9) return '${(n / 1e9).toStringAsFixed(2)} Gbps';
  if (n >= 1e6) return '${(n / 1e6).toStringAsFixed(2)} Mbps';
  return '${(n / 1e3).toStringAsFixed(1)} kbps';
}

const _blue = Color(0xff94baff);

class TrafficChart extends StatelessWidget {
  const TrafficChart(this.history, this.cpu, {super.key, this.showNode = true});
  final TrafficHistory history;
  final bool showNode;
  List<Rate> get samples => history.samples;
  final int? cpu;
  @override
  Widget build(BuildContext context) {
    final newest = samples.lastOrNull;
    Widget metric(String title, String value, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: color, fontSize: 12)),
          FittedBox(
            child: Text(
              value,
              style: const TextStyle(
                color: Palette.text,
                fontWeight: FontWeight.w600,
                fontSize: 16,
              ),
            ),
          ),
        ],
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: Palette.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Row(
            children: [
              metric('↓ Download', formatRate(newest?.down), Palette.accent),
              metric('↑ Upload', formatRate(newest?.up), _blue),
              if (showNode)
                metric(
                  'Node CPU',
                  cpu == null ? 'Unavailable' : '$cpu%',
                  Palette.secondary,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              metric('App CPU', history.appCpu, Palette.secondary),
              metric('App memory', history.appMemory, Palette.secondary),
            ],
          ),
          const SizedBox(height: 10),
          Tooltip(
            message: 'Estimated from incoming VPN gateway heartbeats. Loss covers up to 32 heartbeats. Jitter measures variation in arrival time.',
            child: Row(
              children: [
                metric('Packet loss', history.packetLoss, Palette.secondary),
                metric('Network jitter', history.jitter, Palette.secondary),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: newest == null
                ? const Center(
                    child: Text(
                      'Waiting for traffic samples…',
                      style: TextStyle(color: Palette.secondary, fontSize: 12),
                    ),
                  )
                : CustomPaint(painter: _Plot(history._plot)),
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '60s ago',
                style: TextStyle(fontSize: 11, color: Palette.secondary),
              ),
              Text(
                'Now',
                style: TextStyle(fontSize: 11, color: Palette.secondary),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// Shared, unit-square coordinates for the Flutter and macOS renderers.
typedef TrafficPoint = ({double x, double down, double up});
List<TrafficPoint> trafficPoints(List<Rate> data) {
  final peak = data.fold<double>(
    1,
    (p, r) => math.max(p, math.max(r.down, r.up)),
  );
  return [
    for (final r in data)
      (
        x: 1 - (data.last.time - r.time) / 6e10,
        down: r.down / peak,
        up: r.up / peak,
      ),
  ];
}

class _Plot extends CustomPainter {
  _Plot(this.points);
  final List<TrafficPoint> points;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = Palette.line;
    for (var i = 0; i <= 2; i++) {
      final y = 2 + (size.height - 4) * i / 2;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    void draw(Color color, double Function(TrafficPoint) value) {
      final path = Path();
      late Offset last;
      for (final r in points) {
        last = Offset(
          (size.width - 6) * r.x + 3,
          size.height - 2 - (size.height - 4) * value(r),
        );
        if (r == points.first) {
          path.moveTo(last.dx, last.dy);
        } else {
          path.lineTo(last.dx, last.dy);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawCircle(last, 2.5, Paint()..color = color);
    }

    draw(Palette.accent, (r) => r.down);
    draw(_blue, (r) => r.up);
  }

  @override
  bool shouldRepaint(_Plot old) => points != old.points;
}
