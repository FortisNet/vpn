import 'journey_strings.dart';
import 'section_tabs.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show MethodChannel;

import 'copyable_value.dart';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'Service/network_statistics.dart';
import 'Service/node_load.dart' show countryFlag, NodeLoad;
import 'Service/directory.dart';
import 'Service/vpn_service.dart' show VpnNode;
import 'sheet_handle.dart';
import 'Service/country_region.dart';
import 'Service/preview_vpn_service.dart' show previewLocations;
import 'Service/client_history.dart';
import 'palette.dart';

part 'statistics_details.dart';
part 'client_identity.dart';
part 'client_transfer.dart';

const _muted = TextStyle(color: Palette.secondary, fontSize: 12, height: 1.4);
const _heading = TextStyle(
  fontWeight: FontWeight.bold,
  fontSize: 17,
  color: Palette.text,
);
const _tabs = ['The Globe', 'The network', 'My Client'];

class StatisticsPanel extends StatefulWidget {
  const StatisticsPanel({
    super.key,
    required this.globe,
    this.showTabs = true,
    this.startOnClient = false,
    this.fetch = fetchStatistics,
    this.breakdown = fetchBreakdown,
    this.history,
    this.gateway,
    this.protection,
  });
  final Widget? protection;
  final Widget globe;
  final String? gateway;
  final bool showTabs, startOnClient;
  final Future<NetworkStatistics> Function(String) fetch;
  final Future<NetworkBreakdown> Function(NetworkStatistics) breakdown;
  final ClientHistory? history;
  @override
  State<StatisticsPanel> createState() => _StatisticsPanelState();
}

class _StatisticsPanelState extends State<StatisticsPanel> {
  late int index = widget.startOnClient ? 2 : 0;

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
          SectionTabs(
            labels: _tabs,
            selectedIndex: active,
            onSelected: (i) => setState(() => index = i),
          ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Offstage(
                offstage: active != 0,
                child: TickerMode(enabled: active == 0, child: widget.globe),
              ),
              if (active == 1)
                _NetworkView(fetch: widget.fetch, breakdown: widget.breakdown),
              if (active == 2)
                ClientStatistics(
                  protection: widget.protection,
                  gateway: widget.gateway,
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

Widget _card(BuildContext context, List<Widget> items, {Key? key}) => Padding(
  padding: AppTheme.cardMargin(context),
  child: Container(
    key: key,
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
                  Text(
                    JourneyStrings.of(context).localize(e.key),
                    style: _muted,
                  ),
                  Text(
                    JourneyStrings.of(context).localize(e.value),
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
  BuildContext context,
  Map<String, String> choices,
  String selected,
  ValueChanged<String> change,
) => Semantics(
  label: JourneyStrings.of(context).localize('Time range'),
  child: _picker(
    key: const ValueKey('statistics-period'),
    value: selected,
    labels: choices.map(
      (key, label) => MapEntry(key, JourneyStrings.of(context).localize(label)),
    ),
    onChanged: change,
    icon: Icons.schedule,
  ),
);

Widget _picker({
  Key? key,
  required String value,
  required Map<String, String> labels,
  required ValueChanged<String>? onChanged,
  double? menuWidth,
  IconData? icon,
}) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 8),
  decoration: BoxDecoration(
    color: Palette.sidebar,
    borderRadius: BorderRadius.circular(10),
    border: Border.all(color: Palette.line),
  ),
  child: DropdownButtonHideUnderline(
    child: DropdownButton<String>(
      key: key,
      menuWidth: menuWidth,
      value: value,
      isExpanded: true,
      dropdownColor: Palette.sidebar,
      style: const TextStyle(fontSize: 14, color: Palette.text),
      items: [
        for (final item in labels.entries)
          DropdownMenuItem(
            value: item.key,
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: Palette.secondary),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(item.value, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
      ],
      onChanged: onChanged == null
          ? null
          : (key) {
              if (key != null) onChanged(key);
            },
    ),
  ),
);

Widget _metricChips(
  BuildContext context,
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
          JourneyStrings.of(context).localize(e.value),
          style: TextStyle(
            fontSize: 12,
            color: selected == e.key ? Palette.darkInk : Palette.text,
          ),
        ),
        side: const BorderSide(color: Palette.line),
        selectedColor: Palette.accent,
        backgroundColor: Palette.sidebar,
        showCheckmark: false,
        selected: selected == e.key,
        onSelected: (_) => change(e.key),
        materialTapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
      ),
  ],
);

class _NetworkView extends StatefulWidget {
  const _NetworkView({required this.fetch, required this.breakdown});
  final Future<NetworkStatistics> Function(String) fetch;
  final Future<NetworkBreakdown> Function(NetworkStatistics) breakdown;
  @override
  State<_NetworkView> createState() => _NetworkViewState();
}

class _NetworkViewState extends State<_NetworkView> {
  String period = '1d', country = 'world';
  int metric = 1;
  final cache = <String, NetworkStatistics>{};
  bool loading = false, failed = false;
  int request = 0;
  late final Timer timer;

  @override
  void initState() {
    super.initState();
    unawaited(load());
    timer = Timer.periodic(const Duration(minutes: 15), (_) {
      if (!loading) unawaited(load());
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  Future<void> load([String? selection]) async {
    final token = ++request;
    final key = selection ?? period;
    final previous = cache[key];
    final reuse =
        selection != null &&
        previous != null &&
        DateTime.now().millisecondsSinceEpoch ~/ 900000 ==
            previous.sampledAt.millisecondsSinceEpoch ~/ 900000;
    setState(() {
      period = key;
      loading = !reuse;
      failed = false;
    });
    if (reuse) return;
    try {
      final result = await widget.fetch(key);
      if (mounted && token == request) cache[key] = result;
    } catch (_) {
      if (token == request) failed = true;
    } finally {
      if (mounted && token == request) setState(() => loading = false);
    }
  }

  final _reports = Expando<Future<NetworkBreakdown>>();

  void inspect(NetworkStatistics chart, String code, int index) {
    final load = widget.breakdown;
    final selectedMetric = metric;
    _showDetails<void>(
      context,
      (context, controller) => _IntervalDetails(
        chart: chart,
        country: code,
        index: index,
        metric: selectedMetric,
        controller: controller,
        load: (retry) {
          if (retry) _reports[chart] = null;
          return _reports[chart] ??= load(chart);
        },
      ),
    );
  }

  String label(String code) => _countryLabel(context, code);

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final stats = cache[period];
    final countries =
        stats?.groups.keys.where((v) => v != 'world').toList() ?? [];
    countries.sort((a, b) => label(a).compareTo(label(b)));
    final selected = stats?.groups.containsKey(country) == true
        ? country
        : 'world';
    final group = stats?.groups[selected];
    final error = Text(
      strings.localize('Could not refresh network statistics. Try again.'),
      style: const TextStyle(color: Palette.muted),
    );
    return ListView(
      padding: EdgeInsets.symmetric(vertical: AppTheme.cardGap(context)),
      children: [
        Stack(
          children: [
            Row(
              key: const ValueKey('network-filters'),
              children: [
                Expanded(
                  flex: 11,
                  child: Semantics(
                    label: strings.localize('Country'),
                    child: _picker(
                      key: const ValueKey('statistics-country'),
                      value: selected,
                      menuWidth: 300,
                      labels: {
                        for (final code in ['world', ...countries])
                          code: label(code),
                      },
                      onChanged: stats == null
                          ? null
                          : (code) => setState(() => country = code),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 9,
                  child: _periods(context, networkWindows, period, (key) {
                    if (key != period) {
                      unawaited(load(key));
                    } else if (failed && !loading) {
                      unawaited(load());
                    }
                  }),
                ),
              ],
            ),
            if (loading)
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: LinearProgressIndicator(minHeight: 3),
              ),
          ],
        ),
        if (failed && group == null) error,
        if (stats != null && group != null) ...[
          _card(context, [
            if (failed) error,
            if (selected != country)
              Text(
                JourneyStrings.of(context).localize(
                  'Selected country unavailable. Showing all countries.',
                ),
                style: _muted,
              ),
            if (stats.stale)
              Text(
                JourneyStrings.of(context)
                    .localize('Last sample is over 30 minutes old.'),
                style: TextStyle(color: Palette.muted),
              ),
            if (failed || selected != country || stats.stale)
              const SizedBox(height: 8),
            _metricChips(
              context,
              {
                for (var i = 0; i < chartMetrics.length; i++)
                  '$i': chartMetrics[i],
              },
              '$metric',
              (v) => setState(() => metric = int.parse(v)),
            ),
            const SizedBox(height: 10),
            Text(
              '${strings.localize(chartMetrics[metric])} · ${_pct(group.means[metric])}',
              style: _heading,
            ),
            const SizedBox(height: 12),
            _NetworkChart(
              stats,
              group,
              metric,
              (index) => inspect(stats, selected, index),
            ),
            const SizedBox(height: 8),
            if (group.first case final first?)
              Text(
                strings.polish
                    ? 'Pierwsza próbka · ${_stamp(first)}'
                    : 'First sample in range · ${_stamp(first)}',
                style: _muted,
              ),
            Text(
              strings.polish
                  ? 'Aktualizacja ${_stamp(stats.sampledAt)} · Co 15 minut'
                  : 'Updated ${_stamp(stats.sampledAt)} · Every 15 minutes',
              style: _muted,
            ),
          ], key: const ValueKey('network-chart')),
          _card(context, [
            Text(strings.localize(networkWindows[period]!), style: _heading),
            _metrics({
              'Gateways': '${group.nodes}',
              'Availability': _pct(group.means[0]),
              'Mean CPU': _pct(group.means[1]),
              'Slot use': _pct(group.means[2]),
              'Busy checks': _pct(group.busy),
              'Probe latency': _ms(group.latency),
              'Probe loss': _pct(group.loss),
              'Valid checks': '${group.checks} / ${group.attempts}',
            }),
          ], key: const ValueKey('network-summary')),
        ],
      ],
    );
  }
}

class _NetworkChart extends StatelessWidget {
  const _NetworkChart(this.stats, this.group, this.metric, this.inspect);
  final ValueChanged<int> inspect;
  final NetworkStatistics stats;
  final CountrySummary group;
  final int metric;

  @override
  Widget build(BuildContext context) {
    final values = [for (final p in group.points) p?[metric]];
    if (values.every((v) => v == null)) {
      return Text(
        JourneyStrings.of(context).localize('No measurements in this period.'),
        style: _muted,
      );
    }
    String axis(DateTime t) {
      final text = _stamp(t);
      return switch (stats.period) {
        '1h' || '12h' => text.substring(11),
        '1d' => text.substring(5),
        '1y' || 'all' => text.substring(0, 10),
        _ => text.substring(5, 10),
      };
    }

    return Column(
      children: [
        SizedBox(
          height: 128,
          child: Row(
            children: [
              const Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('100%', style: _muted),
                  Text('50%', style: _muted),
                  Text('0%', style: _muted),
                ],
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final _ in [0, 1, 2])
                          const Divider(color: Palette.line, height: 1),
                      ],
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, v) in values.indexed)
                          Expanded(
                            child: Tooltip(
                              message:
                                  '${_stamp(stats.start.add(stats.width * i))} · ${_pct(v)}',
                              child: InkWell(
                                key: ValueKey('network-column-$i'),
                                onTap: v == null ? null : () => inspect(i),
                                child: Container(
                                  alignment: Alignment.bottomCenter,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 1,
                                  ),
                                  child: v == null
                                      ? null
                                      : Container(
                                          height: math.max(2, 128 * v / 100),
                                          constraints: const BoxConstraints(
                                            maxWidth: 36,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Palette.accent,
                                            borderRadius: BorderRadius.circular(
                                              3,
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(left: 42),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: Text(axis(stats.start), style: _muted)),
              Flexible(child: Text(axis(stats.sampledAt), style: _muted)),
            ],
          ),
        ),
      ],
    );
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
            title: Text(
              JourneyStrings.of(context).localize('Save client statistics'),
            ),
            subtitle: Text(
              JourneyStrings.of(context).localize(
                'Keep seven days on this device. Turning this off clears the history.',
              ),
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
  const ClientStatistics({
    super.key,
    required this.history,
    this.gateway,
    this.protection,
  });
  final Widget? protection;
  final String? gateway;
  final ClientHistory history;
  @override
  State<ClientStatistics> createState() => _ClientStatisticsState();
}

class _ClientStatisticsState extends State<ClientStatistics> {
  String period = _clientDefaultPeriod;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.history,
    builder: (context, _) {
      final history = widget.history;
      final usage = _ClientUsage(history, period);
      final total = usage.total;
      final seconds = total.milliseconds ~/ 1000;
      final recovered = usage.recovered;
      final hasRecovered = recovered.down + recovered.up > 0;
      return ListView(
        // The first card already provides the top gap, even without VPN status.
        padding: EdgeInsets.only(bottom: AppTheme.cardGap(context)),
        children: [
          if (widget.protection case final status?)
            _card(context, [status], key: const ValueKey('client-protection')),
          _ClientIdentity(gateway: widget.gateway),
          const SizedBox(height: 16),
          Text(
            JourneyStrings.of(context).localize('Usage history'),
            style: _heading,
          ),
          const SizedBox(height: 6),
          Text(
            JourneyStrings.of(context).localize(
              'Usage history stays on this device. It excludes identity details, IP addresses and browsing activity.',
            ),
            style: _muted,
          ),
          if (history.warning case final warning?)
            Text(warning, style: const TextStyle(color: Palette.muted)),
          if (!history.ready)
            const LinearProgressIndicator()
          else if (!history.enabled)
            Text(
              JourneyStrings.of(context).localize(
                'History is off. Tap the cog and choose Settings to enable it.',
              ),
              style: TextStyle(color: Palette.muted),
            )
          else ...[
            const SizedBox(height: 10),
            _periods(
              context,
              {
                for (final key in ['1h', '12h', '1d', '7d'])
                  key: networkWindows[key]!,
              },
              period,
              (v) => setState(() => period = v),
            ),
            if (total.milliseconds == 0 && !hasRecovered)
              _card(context, [
                Text(
                  JourneyStrings.of(context).localize(
                    'No samples yet. Connect to a VPN node to see your usage here.',
                  ),
                  style: _muted,
                ),
              ])
            else ...[
              _card(context, [
                Text(
                  JourneyStrings.of(context).localize('Data transferred'),
                  style: _heading,
                ),
                _metrics({
                  'Download': _size(total.down + recovered.down),
                  'Upload': _size(total.up + recovered.up),
                  'Observed time':
                      '${seconds ~/ 3600}h ${seconds ~/ 60 % 60}m ${seconds % 60}s',
                }),
                const SizedBox(height: 14),
                if (hasRecovered) _gapNote(context, recovered),
                _TransferBars(usage, height: 90),
                const SizedBox(height: 6),
                Text(
                  JourneyStrings.of(context).polish
                      ? 'Od ${usage.barTime(0)} · ${usage.minutesPerBar} min na słupek'
                      : 'From ${usage.barTime(0)} · ${usage.minutesPerBar} min per bar',
                  style: _muted,
                ),
                Wrap(
                  spacing: 16,
                  children: [
                    Text(
                      JourneyStrings.of(context).localize('↓ Download'),
                      style: TextStyle(color: Palette.accent, fontSize: 12),
                    ),
                    Text(
                      JourneyStrings.of(context).localize('↑ Upload'),
                      style: TextStyle(color: Color(0xff94baff), fontSize: 12),
                    ),
                  ],
                ),
                Text(
                  JourneyStrings.of(context).localize('Oldest to newest'),
                  style: _muted,
                ),
              ]),
              _card(context, [
                Text(
                  JourneyStrings.of(context).localize('Connection quality'),
                  style: _heading,
                ),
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

String _countryLabel(BuildContext context, String code) {
  if (code == 'world') {
    return JourneyStrings.of(context).localize('All countries');
  }
  if (code == 'ZZ') {
    return JourneyStrings.of(context).localize('Other locations');
  }
  final member = CountryRegion.lookup(code);
  final name =
      member?.name ??
      previewLocations
          .where((p) => p.countryCode == code)
          .firstOrNull
          ?.country ??
      code;
  final suffix = member == null ? '' : '  ${member.region.flag}';
  return '${countryFlag(code)}  $name$suffix';
}
