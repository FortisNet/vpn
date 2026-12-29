import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'Service/resource_history.dart';
import 'journey_strings.dart';
import 'palette.dart';
import 'traffic_chart.dart';

class ResourceCharts extends StatefulWidget {
  const ResourceCharts(this.history, {super.key, this.transfer});
  final Widget Function(int minute, int? selected)? transfer;
  final ResourceHistory history;

  // Reserve the same space for labels and dates at every screen size.
  static const _labels = 136.0;
  static const transferHeight = 124.0;
  static double panelHeight(double screenHeight, double footerHeight) {
    final plot = ((screenHeight * .5 - footerHeight - _labels) / 4).clamp(
      20.0,
      70.0,
    );
    return _labels + 2 * plot;
  }

  @override
  State<ResourceCharts> createState() => _ResourceChartsState();
}

class _ResourceChartsState extends State<ResourceCharts>
    with WidgetsBindingObserver {
  int? selected;
  late final Timer refresh;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Advance the time axis even when no new counters are available.
    refresh = Timer.periodic(
      const Duration(minutes: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() => selected = null);
  }

  @override
  void dispose() {
    refresh.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pl = JourneyStrings.of(context).polish;
    return ListenableBuilder(
      listenable: widget.history,
      builder: (context, _) {
        final snapshot = widget.history.snapshot();
        final now = snapshot.minute;
        final start = now - ResourceHistory.capacity + 1;
        final cursor = selected == null ? now : selected!.clamp(start, now);
        final samples = {for (final p in snapshot.points) p.minute: p};
        String time(int minute) {
          final date = DateTime.fromMillisecondsSinceEpoch(minute * 60000);
          return TimeOfDay.fromDateTime(date).format(context);
        }

        return LayoutBuilder(
          builder: (context, box) {
            final graphHeight =
                ((box.maxHeight -
                            ResourceCharts._labels -
                            (widget.transfer == null
                                ? 0
                                : ResourceCharts.transferHeight)) /
                        2)
                    .clamp(20.0, 70.0);
            void select(Offset position) => setState(() {
              final fraction = (position.dx / (box.maxWidth - 40)).clamp(
                0.0,
                1.0,
              );
              selected = start + ((now - start) * fraction).round();
            });
            Widget plot(
              String label,
              Color color,
              double? Function(ResourceSample) read,
              String Function(double?) format,
            ) {
              final data = List<double?>.generate(ResourceHistory.capacity, (
                i,
              ) {
                final sample = samples[start + i];
                return sample == null ? null : read(sample);
              });
              final values = data.whereType<double>();
              final peak = values.isEmpty ? null : values.reduce(math.max);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(
                        '$label  ${format(data[cursor - start])}',
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        '${pl ? "Maks." : "Peak"}  ${format(peak)}',
                        style: _caption,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    key: ValueKey('resource-plot-$label'),
                    height: graphHeight,
                    child: peak == null
                        ? Center(
                            child: Text(
                              pl
                                  ? 'Oczekiwanie na pomiar…'
                                  : 'Waiting for a reading…',
                              style: _caption,
                            ),
                          )
                        : CustomPaint(
                            painter: _ResourcePlot(
                              data,
                              color,
                              peak,
                              cursor - start,
                            ),
                          ),
                  ),
                ],
              );
            }

            return SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      selected != null
                          ? time(cursor)
                          : pl
                          ? 'Ostatnie 2 godziny · co minutę'
                          : 'Last 2 hours · Every minute',
                      style: _caption,
                    ),
                  ),
                  const SizedBox(height: 14),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (d) => select(d.localPosition),
                    onHorizontalDragUpdate: (d) => select(d.localPosition),
                    onHorizontalDragEnd: (_) => setState(() => selected = null),
                    onHorizontalDragCancel: () =>
                        setState(() => selected = null),
                    onLongPressStart: (d) => select(d.localPosition),
                    onLongPressMoveUpdate: (d) => select(d.localPosition),
                    onLongPressEnd: (_) => setState(() => selected = null),
                    child: Column(
                      children: [
                        plot('CPU', Palette.accent, (p) => p.cpu, formatAppCpu),
                        const SizedBox(height: 16),
                        plot(
                          pl ? 'Pamięć' : 'Memory',
                          Palette.muted,
                          (p) => p.memory?.toDouble(),
                          (n) => formatAppMemory(n?.round()),
                        ),
                        if (widget.transfer case final transfer?) ...[
                          const Divider(height: 22, color: Palette.line),
                          transfer(now, selected == null ? null : cursor),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final label in [
                        time(start),
                        time(now - 60),
                        pl ? 'Teraz' : 'Now',
                      ])
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(label, style: _caption),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

const _caption = TextStyle(fontSize: 12, color: Palette.secondary);

/// Both plots share minute positions. Each has its own zero baseline and
/// scale, since CPU can exceed one core and memory is measured in bytes.
class _ResourcePlot extends CustomPainter {
  _ResourcePlot(this.data, this.color, this.peak, this.cursor);
  final List<double?> data;
  final Color color;
  final double peak;
  final int cursor;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = Palette.line;
    final line = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    double x(int i) => size.width * i / (data.length - 1);
    for (final t in [0.0, .5, 1.0]) {
      canvas.drawLine(
        Offset(0, size.height * t),
        Offset(size.width, size.height * t),
        grid,
      );
    }
    for (final t in [.25, .5, .75]) {
      canvas.drawLine(
        Offset(size.width * t, 0),
        Offset(size.width * t, size.height),
        grid,
      );
    }
    canvas.drawLine(
      Offset(x(cursor), 0),
      Offset(x(cursor), size.height),
      Paint()..color = Palette.secondary,
    );
    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: .22), color.withValues(alpha: .01)],
      ).createShader(Offset.zero & size);
    Offset? previous;
    for (var i = 0; i < data.length; i++) {
      final value = data[i];
      if (value == null) {
        previous = null;
        continue;
      }
      final point = Offset(
        x(i),
        size.height - 4 - (size.height - 8) * value / math.max(1.0, peak),
      );
      if (previous != null) {
        canvas.drawPath(
          Path()
            ..moveTo(previous.dx, size.height)
            ..lineTo(previous.dx, previous.dy)
            ..lineTo(point.dx, point.dy)
            ..lineTo(point.dx, size.height)
            ..close(),
          fill,
        );
        canvas.drawLine(previous, point, line);
      } else {
        canvas.drawCircle(point, 2, line);
      }
      if (i == cursor) canvas.drawCircle(point, 4, line);
      previous = point;
    }
  }

  @override
  bool shouldRepaint(_ResourcePlot oldDelegate) => true;
}
