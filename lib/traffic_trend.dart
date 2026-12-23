part of 'traffic_chart.dart';

enum _Metric {
  down(
    '↓ Download',
    'Speed of data arriving through the VPN during the last sample.',
  ),
  up('↑ Upload', 'Speed of data sent through the VPN during the last sample.'),
  downloaded(
    'Downloaded',
    'Total data received through this tunnel since it started.',
  ),
  uploaded('Uploaded', 'Total data sent through this tunnel since it started.'),
  peakDown(
    'Peak down',
    'Highest sampled download speed in the preceding 60 seconds.',
  ),
  peakUp(
    'Peak up',
    'Highest sampled upload speed in the preceding 60 seconds.',
  ),
  loss(
    'Packet loss',
    'Estimated percentage of missing gateway heartbeats, using up to 32 heartbeats. Lower is better.',
  ),
  jitter(
    'Network jitter',
    'Variation in the arrival times of gateway heartbeats. Lower jitter means more consistent timing.',
  );

  const _Metric(this.title, this.help);
  final String title, help;

  double? read(_Observation point) => switch (this) {
    down => point.rate.down,
    up => point.rate.up,
    downloaded => point.down.toDouble(),
    uploaded => point.up.toDouble(),
    peakDown => point.peakDown,
    peakUp => point.peakUp,
    loss => point.loss == null ? null : point.loss! / 10,
    jitter => point.jitter?.toDouble(),
  };

  String format(double? value) {
    if (value == null) return '—';
    return switch (this) {
      downloaded || uploaded => formatTransfer(value.toInt()),
      loss => '${value.toStringAsFixed(1)}%',
      jitter => '${value.toInt()} ms',
      _ => formatRate(value),
    };
  }
}

class _Observation {
  const _Observation(
    this.rate,
    this.wallTime,
    this.down,
    this.up,
    this.peakDown,
    this.peakUp,
    this.loss,
    this.jitter,
  );
  final Rate rate;
  int get time => rate.time;
  final DateTime wallTime;
  final int down, up;
  final double peakDown, peakUp;
  final int? loss, jitter;
}

class _Trend extends StatefulWidget {
  const _Trend(this.data, this.metric);
  final ListQueue<_Observation> data;
  final _Metric? metric;
  @override
  State<_Trend> createState() => _TrendState();
}

class _TrendState extends State<_Trend> {
  double? cursor;
  _Series? cached;
  static const label = _TrafficChartState.label;

  @override
  void didUpdateWidget(_Trend old) {
    super.didUpdateWidget(old);
    if (old.metric != widget.metric || widget.data.isEmpty) cursor = null;
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final selected = widget.metric;
    final axisHeight = MediaQuery.textScalerOf(context).scale(18);
    if (data.isEmpty) {
      return SizedBox(
        height: 50 + axisHeight,
        child: const Center(
          child: Text('Waiting for traffic samples…', style: label),
        ),
      );
    }
    // Pointer events move the cursor, but do not rescan an hour of samples.
    if (cached?.last != data.last || cached?.selected != selected) {
      cached = _Series(data, selected);
    }
    final graph = cached!;
    final seconds = (graph.span / 1e9).ceil();
    final range = seconds >= 3600
        ? '1h'
        : seconds >= 60
        ? '${seconds ~/ 60}m ${seconds % 60}s'
        : '${seconds}s';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 50,
          child: LayoutBuilder(
            builder: (context, box) {
              void inspect(Offset p) {
                final next = ((p.dx - 3) / math.max(1, box.maxWidth - 6)).clamp(
                  0.0,
                  1.0,
                );
                if (cursor != next) setState(() => cursor = next);
              }

              void dismiss() {
                if (cursor != null) setState(() => cursor = null);
              }

              final sample = cursor == null ? null : graph.nearest(cursor!);
              return MouseRegion(
                cursor: SystemMouseCursors.precise,
                onEnter: (e) => inspect(e.localPosition),
                onHover: (e) => inspect(e.localPosition),
                onExit: (_) => dismiss(),
                child: GestureDetector(
                  key: const ValueKey('traffic-history'),
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (e) => inspect(e.localPosition),
                  onTapUp: (e) {
                    if (e.kind != PointerDeviceKind.mouse) dismiss();
                  },
                  onHorizontalDragStart: (e) => inspect(e.localPosition),
                  onHorizontalDragUpdate: (e) => inspect(e.localPosition),
                  onHorizontalDragEnd: (_) => dismiss(),
                  onHorizontalDragCancel: dismiss,
                  onLongPressStart: (e) => inspect(e.localPosition),
                  onLongPressMoveUpdate: (e) => inspect(e.localPosition),
                  onLongPressEnd: (_) => dismiss(),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(painter: _TrendPainter(graph)),
                      ),
                      if (graph.maxValue == null)
                        const Center(
                          child: Text('No readings yet', style: label),
                        ),
                      if (sample != null) ...[
                        Positioned(
                          left: 3 + graph.fraction(sample) * (box.maxWidth - 6),
                          top: 0,
                          bottom: 0,
                          width: 1,
                          child: const ColoredBox(color: Palette.secondary),
                        ),
                        Align(
                          alignment: cursor! > .5
                              ? Alignment.centerLeft
                              : Alignment.centerRight,
                          child: _reading(sample, selected),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        SizedBox(
          height: axisHeight,
          child: Row(
            children: [
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text('$range ago', style: label),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  selected?.title ?? 'Download / Upload',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: label,
                ),
              ),
              const Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text('Now', style: label),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _reading(_Observation point, _Metric? selected) {
    final clock = point.wallTime.toIso8601String().substring(11, 19);
    final details = selected == null
        ? '↓ ${formatRate(point.rate.down)}   ↑ ${formatRate(point.rate.up)}'
        : '${selected.title}  ${selected.format(selected.read(point))}';
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Palette.background,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: Palette.line),
        ),
        child: Text(
          '$clock   $details\nDownloaded ${formatTransfer(point.down)}   Uploaded ${formatTransfer(point.up)}',
          style: const TextStyle(
            fontSize: 11,
            height: 1.4,
            color: Palette.text,
          ),
        ),
      ),
    );
  }
}

class _Series {
  _Series(this.data, this.selected)
    : last = data.last,
      span = math.max(1000000000, data.last.time - data.first.time);
  final ListQueue<_Observation> data;
  final _Observation last;
  final int span;
  final _Metric? selected;
  late final double? maxValue = _peak();

  double? _peak() {
    double? highest;
    for (final point in data) {
      final value = selected == null
          ? math.max(point.rate.up, point.rate.down)
          : selected!.read(point);
      if (value != null) highest = math.max(highest ?? 0.0, value);
    }
    return highest;
  }

  double fraction(_Observation point) => 1 - (last.time - point.time) / span;

  _Observation nearest(double x) {
    final target = last.time - (1 - x) * span;
    int low = 0, high = data.length - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (data.elementAt(mid).time < target) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final next = data.elementAt(low);
    if (low == 0) return next;
    final prev = data.elementAt(low - 1);
    return target - prev.time <= next.time - target ? prev : next;
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.graph);
  final _Series graph;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = Palette.line;
    for (var i = 0; i <= 2; i++) {
      final y = 2 + (size.height - 4) * i / 2;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final peak = graph.maxValue;
    if (peak == null) return;
    void draw(_Metric metric, Color color) {
      final paint = Paint()..color = color;
      final path = Path();
      int? previous;
      Offset? end;
      for (final point in graph.data) {
        final value = metric.read(point);
        if (value == null ||
            (previous != null && point.time - previous > 15000000000)) {
          if (end != null) canvas.drawCircle(end, 1.5, paint);
          end = null;
        }
        if (value == null) continue;
        final x = 3 + (size.width - 6) * graph.fraction(point);
        final y =
            size.height -
            2 -
            (size.height - 4) * value / (peak == 0 ? 1 : peak);
        if (end == null) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
        end = Offset(x, y);
        previous = point.time;
      }
      if (end != null) canvas.drawCircle(end, 2.5, paint);
      canvas.drawPath(
        path,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7
          ..strokeJoin = StrokeJoin.round,
      );
    }

    draw(graph.selected ?? _Metric.down, Palette.accent);
    if (graph.selected == null) draw(_Metric.up, _blue);
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      graph.last != old.graph.last || graph.selected != old.graph.selected;
}
