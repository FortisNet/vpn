import 'dart:ui' show PointerDeviceKind;
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:url_launcher/url_launcher.dart';

import 'package:material_ui/material_ui.dart';

import 'palette.dart';
import 'Service/client_history.dart';

part 'traffic_trend.dart';

typedef SessionUsage = ({int elapsed, int down, int up});

String formatTransfer(int? value) {
  if (value == null) return "—";
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  var unit = 0;
  var size = value.toDouble();
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit++;
  }
  return '${size.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

typedef Rate = ({double down, double up, int time});

double? processCpuPercent(int? cpu, int? previous, int elapsedNs) =>
    cpu != null &&
        previous != null &&
        cpu >= previous &&
        elapsedNs > 0 &&
        elapsedNs <= 15000000000
    ? (cpu - previous) * 100000 / elapsedNs
    : null;

String formatAppCpu(double? percent) =>
    percent == null ? '—' : '${percent.toStringAsFixed(1)}%';
String formatAppMemory(int? bytes) =>
    bytes == null ? '—' : '${(bytes / 1048576).toStringAsFixed(1)} MiB';

/// The tray and peak readings use one minute. The interactive graph keeps an hour.
class TrafficHistory {
  TrafficHistory({this.recorder, this.onResources});
  final void Function(double? cpu, int? memory)? onResources;
  final ClientHistory? recorder;
  int? _historyRevision;
  String? _counterSession;
  DateTime? _lastSample;
  int _sleepOffsetNs = 0;
  int? _lossPermille, _jitterMs;
  final samples = <Rate>[];
  final _trend = ListQueue<_Observation>();
  int get chartSampleCount => _trend.length;
  DateTime? firstObserved;
  void established() => connectedAt ??= DateTime.now();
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

  String get appCpu => formatAppCpu(cpuPercent);
  String get appMemory => formatAppMemory(memoryBytes);
  int _down = 0, _up = 0;
  DateTime? connectedAt;
  int? get downloaded => _time == null ? null : _down;
  int? get uploaded => _time == null ? null : _up;

  void clear() {
    _trend.clear();
    _lastSample = null;
    _sleepOffsetNs = 0;
    _counterSession = null;
    firstObserved = null;
    samples.clear();
    connectedAt = null;
    _quality(null);
    _time = _cpuMicros = memoryBytes = null;
    cpuPercent = null;
  }

  void update(
    List<String> fields, {
    bool singleProcess = false,
    String? session,
  }) {
    final quality = fields.lastOrNull?.startsWith('q:') == true
        ? fields.last
        : null;
    if (quality != null) fields = fields.sublist(0, fields.length - 1);
    DateTime? since;
    if (fields.lastOrNull?.startsWith('since:') == true) {
      final seconds = int.tryParse(fields.last.substring(6));
      if (seconds != null && seconds > 0 && seconds < 253402300800) {
        since = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
      }
      fields = fields.sublist(0, fields.length - 1);
    }
    if (fields.isEmpty) {
      firstObserved ??= DateTime.now();
      connectedAt = since ?? connectedAt;
      return;
    }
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
    final usage = recorder ?? ClientHistory.shared;
    final now = usage.clock();
    if (_counterSession != session) clear();
    // A late read within this exact counter lifetime must not rewind the
    // baseline. Otherwise the next poll would count the same bytes twice.
    if (session != null && _time != null && time <= _time!) return;
    if (since != null) connectedAt = since;
    // A status event and the chart timer can read the same observation.
    if (time == _time && down == _down && up == _up) return;
    final elapsed = time - (_time ?? time);
    if (_time != null && (elapsed <= 0 || down < _down || up < _up)) {
      clear();
    } else if (_time != null &&
        (elapsed > 15000000000 ||
            now.difference(_lastSample!) > const Duration(seconds: 15))) {
      // Apple uptime can pause during sleep. Keep the gap on the chart
      // while using only native elapsed time for rates.
      final wallNs = now.difference(_lastSample!).inMicroseconds * 1000;
      _sleepOffsetNs += math.max(0, wallNs - elapsed);
      // Preserve earlier observations, but never interpolate across a sleep.
      samples.clear();
      _time = _cpuMicros = null;
    } else if (_time != null && elapsed < 500000000) {
      return;
    }
    _counterSession = session;
    _lastSample = now;
    firstObserved ??= now;
    connectedAt = since ?? connectedAt;
    _quality(quality);
    final chartTime = time + _sleepOffsetNs;
    while (_trend.isNotEmpty && chartTime - _trend.first.time > 3600000000000) {
      _trend.removeFirst();
    }
    if (_time != null) {
      final scale = 8e9 / elapsed;
      samples.removeWhere((r) => time - r.time > 60000000000);
      final rate = (
        down: (down - _down) * scale,
        up: (up - _up) * scale,
        time: time,
      );
      samples.add(rate);
      double peakDown = 0, peakUp = 0;
      for (final sample in samples) {
        peakDown = math.max(peakDown, sample.down);
        peakUp = math.max(peakUp, sample.up);
      }
      _trend.add(
        _Observation(
          (down: rate.down, up: rate.up, time: chartTime),
          now,
          down,
          up,
          peakDown,
          peakUp,
          _lossPermille,
          _jitterMs,
        ),
      );
    }
    // CPU microseconds across all threads, measured against monotonic ns.
    // 100% is one full core. Never claim partial Apple data as the total.
    final extra = fields.skip(3).map(int.tryParse).toList();
    final valid =
        extra.length == (singleProcess ? 2 : 4) &&
        extra.every((v) => v != null && v >= 0);
    final cpu = valid ? extra[0]! + (singleProcess ? 0 : extra[2]!) : null;
    memoryBytes = valid ? extra[1]! + (singleProcess ? 0 : extra[3]!) : null;
    cpuPercent = processCpuPercent(cpu, _cpuMicros, elapsed);
    onResources?.call(cpuPercent, memoryBytes);
    final measured =
        _time != null &&
        _historyRevision == usage.revision &&
        usage.ready &&
        usage.enabled &&
        !usage.saving;
    if (session != null) {
      usage.checkpoint(session, time, down, up, measured: measured);
    }
    if (measured) {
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
    _historyRevision = usage.ready && usage.enabled && !usage.saving
        ? usage.revision
        : null;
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

class TrafficChart extends StatefulWidget {
  const TrafficChart(
    this.history,
    this.cpu, {
    super.key,
    this.connectedClients,
    this.location,
    this.gateway,
    this.usage,
  });
  final TrafficHistory history;
  final String? location, gateway;
  final SessionUsage? usage;
  List<Rate> get samples => history.samples;
  final int? connectedClients;
  final int? cpu;
  @override
  State<TrafficChart> createState() => _TrafficChartState();
}

class _TrafficChartState extends State<TrafficChart> {
  TrafficHistory get history => widget.history;
  String? get location => widget.location;
  String? get gateway => widget.gateway;
  int? get cpu => widget.cpu;
  SessionUsage? get usage => widget.usage;
  _Metric? selected;
  static const label = TextStyle(fontSize: 11, color: Palette.secondary);

  Future<void> openGateway(BuildContext context) async {
    final address = InternetAddress.tryParse(gateway ?? '');
    if (address == null) return;
    try {
      if (await launchUrl(
        Uri(scheme: 'https', host: address.address),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Browser integration may be unavailable.
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the node address.')),
      );
    }
  }

  // The dialog shares the footer's expiry timers and never polls on its own.
  ValueNotifier<(int?, int?)>? health;
  void refreshHealth() {
    if (health == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      health?.value = mounted ? (cpu, widget.connectedClients) : (null, null);
    });
  }

  @override
  void didUpdateWidget(TrafficChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cpu != cpu ||
        oldWidget.connectedClients != widget.connectedClients) {
      refreshHealth();
    }
  }

  @override
  void dispose() {
    refreshHealth();
    super.dispose();
  }

  Future<void> showHealth() async {
    if (health != null) return;
    final readings = ValueNotifier((cpu, widget.connectedClients));
    health = readings;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Node CPU'),
          scrollable: true,
          content: ValueListenableBuilder(
            valueListenable: readings,
            builder: (_, value, _) {
              final (load, clients) = value;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    load == null
                        ? 'No recent CPU reading is available for this gateway.'
                        : 'The gateway reported $load% CPU usage across all workloads. Readings expire after 30 seconds.',
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Connected clients · ${clients ?? "Unavailable"}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Counts active and standby tunnels on this node, excluding the monitor. Readings expire after 20 seconds.',
                  ),
                ],
              );
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } finally {
      health = null;
      readings.dispose();
    }
  }

  Widget header(BuildContext context) {
    final elapsed = usage?.elapsed;
    final since = elapsed == null
        ? history.connectedAt ?? history.firstObserved
        : DateTime.now().subtract(Duration(seconds: elapsed));
    final clock = since == null
        ? '—'
        : TimeOfDay.fromDateTime(since).format(context);
    final time = since == null || DateUtils.isSameDay(since, DateTime.now())
        ? clock
        : '${MaterialLocalizations.of(context).formatShortDate(since)} · $clock';
    Widget action(
      String title,
      IconData icon,
      VoidCallback onTap,
      Widget child,
    ) => Tooltip(
      message: title,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: MediaQuery.textScalerOf(context).scale(26),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerRight,
                  fit: BoxFit.scaleDown,
                  child: child,
                ),
              ),
              const SizedBox(width: 7),
              Icon(icon, size: 15, color: Palette.secondary),
            ],
          ),
        ),
      ),
    );
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                location ?? 'VPN node',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: Palette.text,
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      elapsed == null && history.connectedAt == null
                          ? 'Observed at $time'
                          : 'Connected at $time',
                      style: label,
                    ),
                    if (elapsed != null) ...[
                      const Text(' · ', style: label),
                      Text(
                        '${elapsed ~/ 60}:${(elapsed % 60).toString().padLeft(2, '0')}',
                        style: label,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: SizedBox(
            height: 2 * MediaQuery.textScalerOf(context).scale(26),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (gateway != null)
                  action(
                    'Open node IP in browser',
                    Icons.open_in_new,
                    () => openGateway(context),
                    Text('IP · $gateway', style: label),
                  ),
                action(
                  'Percentage of total CPU time spent working across all cores '
                  'on the VPN server. Idle time and time waiting for disk I/O '
                  'are excluded from busy time. Click for connected clients.',
                  Icons.info_outline,
                  showHealth,
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Node CPU', style: label),
                      const Text(' · ', style: label),
                      SizedBox(
                        width: MediaQuery.textScalerOf(context).scale(34),
                        child: Text(
                          cpu == null ? '—' : '$cpu%',
                          style: label,
                          maxLines: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final latest = history.samples.isEmpty ? null : history._trend.lastOrNull;
    Widget metric(
      _Metric key,
      String value, [
      Color color = Palette.secondary,
    ]) {
      final active = selected == key;
      return Expanded(
        child: Tooltip(
          message:
              '${key.help}\n${active ? "Select again for download and upload." : "Select to chart this metric."}',
          child: Semantics(
            selected: active,
            button: true,
            child: InkWell(
              onTap: () => setState(() => selected = active ? null : key),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                height: MediaQuery.textScalerOf(context).scale(34),
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  color: active ? Palette.selectedNode : null,
                  border: Border.all(
                    color: active ? Palette.accent : Colors.transparent,
                  ),
                ),
                alignment: Alignment.topLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topLeft,
                        child: Text(
                          key.title,
                          style: label.copyWith(
                            color: active ? Palette.accent : color,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          value,
                          style: const TextStyle(
                            color: Palette.text,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final grid = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            metric(_Metric.down, formatRate(latest?.rate.down), Palette.accent),
            metric(_Metric.up, formatRate(latest?.rate.up), _blue),
            metric(
              _Metric.downloaded,
              formatTransfer(usage?.down ?? history.downloaded),
            ),
            metric(
              _Metric.uploaded,
              formatTransfer(usage?.up ?? history.uploaded),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            metric(_Metric.peakDown, formatRate(latest?.peakDown)),
            metric(_Metric.peakUp, formatRate(latest?.peakUp)),
            metric(_Metric.loss, history.packetLoss),
            metric(_Metric.jitter, history.jitter),
          ],
        ),
      ],
    );
    final plot = _Trend(history._trend, selected);
    return Material(
      color: Palette.sidebar,
      shape: const Border(top: BorderSide(color: Palette.line)),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: header(context),
            ),
            const Divider(color: Palette.line, height: 1, thickness: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: LayoutBuilder(
                builder: (context, box) {
                  if (box.maxWidth >= 700) {
                    return Row(
                      children: [
                        SizedBox(width: 390, child: grid),
                        const SizedBox(width: 18),
                        Expanded(child: plot),
                      ],
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [grid, const SizedBox(height: 5), plot],
                  );
                },
              ),
            ),
          ],
        ),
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
