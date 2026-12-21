import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'Service/network_statistics.dart';
import 'Service/client_history.dart';
import 'palette.dart';

const _muted = TextStyle(color: Palette.secondary, fontSize: 12, height: 1.4);
const _heading = TextStyle(
  fontWeight: FontWeight.bold,
  fontSize: 17,
  color: Palette.text,
);
const _tabs = ['The Globe', 'The network statistics', 'My Client Statistics'];

class StatisticsPanel extends StatefulWidget {
  const StatisticsPanel({
    super.key,
    required this.globe,
    this.showTabs = true,
    this.fetch = fetchStatistics,
    this.history,
  });
  final Widget globe;
  final bool showTabs;
  final Future<NetworkStatistics> Function() fetch;
  final ClientHistory? history;
  @override
  State<StatisticsPanel> createState() => _StatisticsPanelState();
}

class _StatisticsPanelState extends State<StatisticsPanel> {
  int index = 0;

  @override
  void initState() {
    super.initState();
    // main() is not re-run when this panel is added by hot reload.
    unawaited((widget.history ?? ClientHistory.shared).start());
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.showTabs ? index : 0;
    return Column(
      children: [
        if (widget.showTabs)
          LayoutBuilder(
            builder: (context, box) {
              final compact = box.maxWidth < 350;
              return Row(
                children: [
                  for (var i = 0; i < _tabs.length; i++)
                    Expanded(
                      flex: compact
                          ? 1
                          : i == 0
                          ? 6
                          : 10,
                      child: Semantics(
                        selected: i == active,
                        button: true,
                        child: InkWell(
                          onTap: () => setState(() => index = i),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 6,
                            ),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  width: 2,
                                  color: active == i
                                      ? Palette.accent
                                      : Palette.line,
                                ),
                              ),
                            ),
                            child: Text(
                              _tabs[i],
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: compact ? 11 : 13,
                                fontWeight: FontWeight.w600,
                                color: active == i
                                    ? Palette.accent
                                    : Palette.secondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Offstage(
                offstage: active != 0,
                child: TickerMode(enabled: active == 0, child: widget.globe),
              ),
              if (active == 1) _NetworkView(fetch: widget.fetch),
              if (active == 2)
                ClientStatistics(
                  history: widget.history ?? ClientHistory.shared,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

String _pct(num? value) => value == null ? '—' : '${value.toStringAsFixed(1)}%';
String _ms(num? value) =>
    value == null ? '—' : '${value.toStringAsFixed(1)} ms';
String _stamp(DateTime time) => time.toLocal().toString().substring(0, 16);
String _size(int bytes) {
  var number = bytes.toDouble();
  var unit = 0;
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  while (number >= 1024 && unit < units.length - 1) {
    number /= 1024;
    unit++;
  }
  return '${number.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

Widget _card(List<Widget> items) => Container(
  margin: const EdgeInsets.only(top: 12),
  padding: const EdgeInsets.all(14),
  decoration: BoxDecoration(
    color: Palette.surface,
    border: Border.all(color: Palette.line),
    borderRadius: BorderRadius.circular(14),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: items,
  ),
);

Widget _metrics(Map<String, String> values) => LayoutBuilder(
  builder: (context, box) {
    final columns = box.maxWidth >= 440
        ? 3
        : box.maxWidth >= 190
        ? 2
        : 1;
    return Wrap(
      children: [
        for (final e in values.entries)
          SizedBox(
            width: box.maxWidth / columns,
            child: Padding(
              padding: const EdgeInsets.only(top: 10, right: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.key, style: _muted),
                  Text(
                    e.value,
                    style: const TextStyle(
                      color: Palette.text,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  },
);

Widget _periods(
  Map<String, String> choices,
  String selected,
  ValueChanged<String> change,
) => Wrap(
  spacing: 6,
  runSpacing: 4,
  children: [
    for (final e in choices.entries)
      ChoiceChip(
        label: Text(
          e.value,
          style: TextStyle(
            fontSize: 12,
            color: selected == e.key ? Palette.darkInk : Palette.text,
          ),
        ),
        selectedColor: Palette.accent,
        backgroundColor: Palette.sidebar,
        showCheckmark: false,
        selected: selected == e.key,
        onSelected: (_) => change(e.key),
        visualDensity: VisualDensity.compact,
      ),
  ],
);

class _NetworkView extends StatefulWidget {
  const _NetworkView({required this.fetch});
  final Future<NetworkStatistics> Function() fetch;
  @override
  State<_NetworkView> createState() => _NetworkViewState();
}

class _NetworkViewState extends State<_NetworkView> {
  String period = '1d';
  NetworkStatistics? data;
  bool loading = false, failed = false;
  late final Timer timer;
  @override
  void initState() {
    super.initState();
    unawaited(load());
    timer = Timer.periodic(const Duration(minutes: 15), (_) => load());
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (loading) return;
    setState(() => loading = true);
    try {
      final result = await widget.fetch();
      if (mounted) {
        data = result;
        failed = false;
      }
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stats = data;
    final nodes = stats?.nodes ?? const <GatewaySummary>[];
    num sum(String field) => nodes.fold<num>(
      0,
      (total, n) => total + (n.windows[period]![field] ?? 0),
    );
    final checks = sum('checks'), cpuSamples = sum('cpuSamples');
    final cpu = nodes.fold<num>(0, (total, n) {
      final w = n.windows[period]!;
      return total + (w['cpuMean'] ?? 0) * w['cpuSamples']!;
    });
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        Row(
          children: [
            const Expanded(child: Text('Network overview', style: _heading)),
            IconButton(
              tooltip: 'Refresh statistics',
              onPressed: loading ? null : load,
              icon: const Icon(Icons.refresh, size: 19),
            ),
          ],
        ),
        if (loading) const LinearProgressIndicator(minHeight: 2),
        if (failed)
          const Text(
            'Could not refresh network statistics. Try again.',
            style: TextStyle(color: Palette.muted),
          ),
        if (stats != null) ...[
          Text(
            'Sampled ${_stamp(stats.sampledAt)} · Every 15 minutes',
            style: _muted,
          ),
          if (stats.stale)
            const Text(
              'Last sample is over 30 minutes old.',
              style: TextStyle(color: Palette.muted),
            ),
          const SizedBox(height: 10),
          _periods(
            networkWindows,
            period,
            (value) => setState(() => period = value),
          ),
          _card([
            Text(networkWindows[period]!, style: _heading),
            _metrics({
              'Availability': _pct(
                checks == 0 ? null : sum('ready') * 100 / checks,
              ),
              'Mean CPU': _pct(cpuSamples == 0 ? null : cpu / cpuSamples),
              'Gateways': '${nodes.length}',
              'Health checks': '$checks',
              'Unknown': '${sum('attempts') - checks}',
              'CPU samples': '$cpuSamples',
            }),
            const SizedBox(height: 10),
            const Text(
              'Availability is the share of valid checks that reported ready. Missing samples are excluded.',
              style: _muted,
            ),
          ]),
          for (final node in nodes) _node(node),
        ],
      ],
    );
  }

  Widget _node(GatewaySummary node) {
    final w = node.windows[period]!;
    final h = node.hardware;
    final state = switch (node.current) {
      1 => 'Ready',
      0 => 'Unavailable',
      _ => 'Unknown',
    };
    return _card([
      Text(node.location, style: _heading),
      Text('${node.id} · $state at last sample', style: _muted),
      Text(
        'From ${_stamp(DateTime.fromMillisecondsSinceEpoch(w['since']!.toInt() * 1000))}',
        style: _muted,
      ),
      _metrics({
        'Availability': _pct(w['availability']),
        'Mean CPU': _pct(w['cpuMean']),
        'Peak CPU': _pct(w['cpuPeak']),
        'Busy checks': _pct(w['busyPercent']),
        'Mean free slots': w['availableMean']?.toStringAsFixed(1) ?? '—',
        'Slot use': _pct(w['utilization']),
        'Latest CPU': _pct(node.cpu),
        'Latest free slots': node.available == null
            ? '—'
            : '${node.available} / ${node.slots ?? "—"}',
        'Probe latency': _ms(w['probeMs']),
        'Probe loss': _pct(w['probeLoss']),
        'Valid checks': "${w['checks']} / ${w['attempts']}",
      }),
      if (h.isNotEmpty) ...[
        const Divider(height: 24, color: Palette.line),
        Text(
          "${h['cpuModel']} · ${h['architecture']} · ${h['logicalCPUs']} vCPU",
          style: _muted,
        ),
        Text(
          "${h['memoryMiB']} MiB RAM · ${h['storageMiB']} MiB storage",
          style: _muted,
        ),
        Text(
          "Node OS ${h['osVersion']} · Node ${h['nodeVersion']} · ${h['kernel']}",
          style: _muted,
        ),
      ],
    ]);
  }
}

class HistorySetting extends StatelessWidget {
  const HistorySetting({super.key, this.history});
  final ClientHistory? history;
  @override
  Widget build(BuildContext context) {
    final store = history ?? ClientHistory.shared;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Save client statistics'),
            subtitle: const Text(
              'Keep seven days on this device. Turning this off clears the history.',
            ),
            value: store.enabled,
            onChanged: store.ready && !store.saving ? store.setEnabled : null,
          ),
          if (store.warning case final warning?)
            Text(warning, style: const TextStyle(color: Palette.muted)),
        ],
      ),
    );
  }
}

class ClientStatistics extends StatefulWidget {
  const ClientStatistics({super.key, required this.history});
  final ClientHistory history;
  @override
  State<ClientStatistics> createState() => _ClientStatisticsState();
}

class _ClientStatisticsState extends State<ClientStatistics> {
  String period = '7d';
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.history,
    builder: (context, _) {
      final history = widget.history;
      final now = history.slot;
      final count = const {'1h': 4, '12h': 48, '1d': 96, '7d': 672}[period]!;
      final total = UsageBucket(now);
      final bars = List.generate(
        period == '7d' ? 7 : math.min(count, 12),
        (i) => UsageBucket(i),
      );
      for (final bucket in history.entries) {
        final offset = now - bucket.slot;
        if (offset >= count) continue;
        total.add(bucket);
        bars[bars.length - 1 - offset * bars.length ~/ count].add(bucket);
      }
      final peak = bars.fold<int>(1, (a, b) => math.max(a, b.down + b.up));
      final seconds = total.milliseconds ~/ 1000;
      String barTime(int index) => _stamp(
        DateTime.fromMillisecondsSinceEpoch(
          (now + 1 - count + index * count ~/ bars.length) *
              ClientHistory.interval,
        ),
      );
      return ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          const Text('This device', style: _heading),
          const SizedBox(height: 6),
          const Text(
            'Only aggregate counters observed by this app are saved. No destinations, IPs or browsing history. Nothing is uploaded.',
            style: _muted,
          ),
          if (history.warning case final warning?)
            Text(warning, style: const TextStyle(color: Palette.muted)),
          if (!history.ready)
            const LinearProgressIndicator()
          else if (!history.enabled)
            const Text(
              'History is off. Enable it in My Account → Settings.',
              style: TextStyle(color: Palette.muted),
            )
          else ...[
            const SizedBox(height: 10),
            _periods(
              {
                for (final key in ['1h', '12h', '1d', '7d'])
                  key: networkWindows[key]!,
              },
              period,
              (v) => setState(() => period = v),
            ),
            if (total.milliseconds == 0)
              _card([
                const Text(
                  'No samples yet. Connect to a VPN node to see your usage here.',
                  style: _muted,
                ),
              ])
            else ...[
              _card([
                const Text('Data transferred', style: _heading),
                _metrics({
                  'Download': _size(total.down),
                  'Upload': _size(total.up),
                  'Observed time':
                      '${seconds ~/ 3600}h ${seconds ~/ 60 % 60}m ${seconds % 60}s',
                }),
                const SizedBox(height: 14),
                SizedBox(
                  height: 90,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final b in bars)
                        Expanded(
                          child: Tooltip(
                            message:
                                '${barTime(b.slot)} · ↓ ${_size(b.down)} · ↑ ${_size(b.up)}',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Container(
                                    height: 88 * b.up / peak,
                                    color: const Color(0xff94baff),
                                  ),
                                  Container(
                                    height: 88 * b.down / peak,
                                    color: Palette.accent,
                                  ),
                                  Container(height: 1, color: Palette.line),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'From ${barTime(0)} · ${count * 15 ~/ bars.length} min per bar',
                  style: _muted,
                ),
                const Wrap(
                  spacing: 16,
                  children: [
                    Text(
                      '↓ Download',
                      style: TextStyle(color: Palette.accent, fontSize: 12),
                    ),
                    Text(
                      '↑ Upload',
                      style: TextStyle(color: Color(0xff94baff), fontSize: 12),
                    ),
                  ],
                ),
                const Text('Oldest to newest', style: _muted),
              ]),
              _card([
                const Text('Connection quality', style: _heading),
                _metrics({
                  'Mean loss': _pct(total.loss),
                  'Mean jitter': _ms(total.jitter),
                  'Mean app CPU': _pct(total.cpu),
                  'Peak memory': total.peakMemory == 0
                      ? '—'
                      : _size(total.peakMemory),
                }),
              ]),
            ],
          ],
        ],
      );
    },
  );
}
