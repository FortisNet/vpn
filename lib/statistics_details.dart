part of 'statistics_panel.dart';

Future<T?> _showDetails<T>(
  BuildContext context,
  ScrollableWidgetBuilder body,
) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: false,
  backgroundColor: Palette.sidebar,
  clipBehavior: Clip.antiAlias,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
  ),
  builder: (context) => DraggableScrollableSheet(
    initialChildSize: .63,
    minChildSize: .32,
    maxChildSize: .96,
    expand: false,
    builder: (context, controller) =>
        SafeArea(top: false, child: body(context, controller)),
  ),
);

const _insets = EdgeInsets.fromLTRB(18, 0, 18, 24);
const _grip = Center(child: SheetHandle(gripKey: ValueKey('statistics-grip')));
const _value = TextStyle(
  color: Palette.accent,
  fontWeight: FontWeight.w700,
  fontSize: 21,
);

/// A pin represents a city, which can have more than one directory entry.
/// Only an explicit second tap may change the server list or leave the map.
Future<void> inspectLocation(
  BuildContext context,
  VpnNode point,
  List<RegisteredNode> directory,
  VoidCallback reveal,
) async {
  final nodes = directory
      .where(
        (n) =>
            n.country == point.country &&
            n.city.toLowerCase() == point.city.toLowerCase(),
      )
      .toList();
  final show = await _showDetails<bool>(context, (context, controller) {
    final strings = JourneyStrings.of(context);
    final pl = strings.polish;
    return ListView(
      controller: controller,
      padding: _insets,
      children: [
        _grip,
        Text(
          '${countryFlag(point.countryCode)}  ${point.country}',
          style: _muted,
        ),
        Text(point.city, style: _value),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.dns_outlined, size: 18),
          label: Text(pl ? 'Pokaż na liście serwerów' : 'Show in servers'),
          onPressed: () => Navigator.pop(context, true),
        ),
        if (nodes.isEmpty)
          _card(context, [
            Text(point.id, style: _heading),
            if (point.latencyMs > 0)
              _metrics({'Probe latency': _ms(point.latencyMs)}),
          ]),
        for (final node in nodes)
          _card(context, [
            Text(node.id, style: _heading),
            const SizedBox(height: 4),
            Text(
              node.saved || node.age >= node.lifetime
                  ? (pl
                        ? 'Brak aktualnych danych'
                        : 'Current status unavailable')
                  : node.vpnReady
                  ? (pl ? 'Gotowy' : 'Ready')
                  : (pl ? 'Niedostępny' : 'Unavailable'),
              style: _muted,
            ),
            if (!node.saved && node.age < node.lifetime)
              _metrics({
                'CPU': node.age < 30 && node.cpuPercent != null
                    ? '${node.cpuPercent}%'
                    : '—',
                if (node.freeSlots != null)
                  (pl ? 'Wolne miejsca bezpłatne' : 'Free plan slots'):
                      '${node.freeSlots}',
              }),
          ]),
      ],
    );
  });
  if (context.mounted && show == true) reveal();
}

class _IntervalDetails extends StatefulWidget {
  const _IntervalDetails({
    required this.controller,
    required this.chart,
    required this.country,
    required this.index,
    required this.metric,
    required this.load,
  });
  final ScrollController controller;
  final NetworkStatistics chart;
  final String country;
  final int index, metric;
  final Future<NetworkBreakdown> Function(bool retry) load;

  @override
  State<_IntervalDetails> createState() => _IntervalDetailsState();
}

class _IntervalDetailsState extends State<_IntervalDetails> {
  late int index = widget.index;

  // On narrow phones each of the 24 columns may be only a few pixels wide.
  // Step through measured intervals without making another request.
  VoidCallback? step(int direction) {
    final points = widget.chart.groups[widget.country]!.points;
    for (
      var next = index + direction;
      next >= 0 && next < points.length;
      next += direction
    ) {
      if (points[next]?[widget.metric] != null) {
        return () => setState(() => index = next);
      }
    }
    return null;
  }

  late Future<NetworkBreakdown> report = widget.load(false);

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final pl = strings.polish;
    final chart = widget.chart;
    final start = chart.start.add(chart.width * index);
    final stop = start.add(chart.width);
    final point = chart.groups[widget.country]!.points[index]!;
    final metric = widget.metric;
    return FutureBuilder<NetworkBreakdown>(
      future: report,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final end = data != null && data.end.isBefore(stop) ? data.end : stop;
        final groups = data?.areas(index, widget.country);
        final rows = groups?.entries.toList() ?? [];
        rows.sort((a, b) => title(a.key).compareTo(title(b.key)));
        final from = _stamp(start), until = _stamp(end);
        return ListView(
          controller: widget.controller,
          padding: _insets,
          children: [
            _grip,
            Text(_countryLabel(context, widget.country), style: _heading),
            Row(
              children: [
                IconButton(
                  tooltip: pl ? 'Poprzedni przedział' : 'Previous interval',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: step(-1),
                ),
                Expanded(
                  child: Text(
                    '$from – ${from.substring(0, 10) == until.substring(0, 10) ? until.substring(11) : until} · ${start.toLocal().timeZoneName}',
                    textAlign: TextAlign.center,
                    style: _muted,
                  ),
                ),
                IconButton(
                  tooltip: pl ? 'Następny przedział' : 'Next interval',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: step(1),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${strings.localize(chartMetrics[metric])}  ${_pct(point[metric])}',
              style: _value,
            ),
            _metrics({
              for (final (i, value) in point.indexed)
                if (i != metric && value != null) chartMetrics[i]: _pct(value),
            }),
            const SizedBox(height: 18),
            Text(
              pl ? 'Regiony i serwery' : 'Regions and gateways',
              style: _heading,
            ),
            if (snapshot.hasError) ...[
              const SizedBox(height: 8),
              Text(
                pl ? 'Brak zgodnych danych serwerów dla tego przedziału.' : 'Matching gateway details are unavailable for this interval.',
                style: _muted,
              ),
              TextButton(
                onPressed: () {
                  final retry = widget.load(true);
                  setState(() {
                    report = retry;
                  });
                },
                child: Text(pl ? 'Spróbuj ponownie' : 'Retry'),
              ),
            ] else if (groups == null)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator(),
              )
            else if (groups.isEmpty)
              Text(
                strings.localize('No measurements in this period.'),
                style: _muted,
              )
            else
              for (final row in rows)
                areaCard(row.key, row.value, rows.length <= 3),
            if (snapshot.hasError || groups?.isEmpty == true)
              for (final e in chart.groups.entries)
                if (widget.country == 'world' &&
                    e.key != 'world' &&
                    e.value.points[index]?[metric] != null)
                  _card(context, [
                    Text(
                      '${_countryLabel(context, e.key)}  ·  ${_pct(e.value.points[index]?[metric])}',
                      style: _heading,
                    ),
                  ]),
          ],
        );
      },
    );
  }

  String title(Area area) =>
      [_countryLabel(context, area.country), ?area.region].join(' · ');

  Widget areaCard(Area area, List<NodeSample> samples, bool expanded) {
    final total = samples.map((s) => s.values).reduce((a, b) => a + b);
    return _card(context, [
      ExpansionTile(
        key: PageStorageKey(area),
        initiallyExpanded: expanded,
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(title(area), style: _heading),
        subtitle: Text(
          '${_pct(total.ready.percent)} ${JourneyStrings.of(context).localize("Availability")}   ·   CPU ${_pct(total.cpu.mean)}',
          style: _muted,
        ),
        children: [
          for (final sample in samples) ...[
            const Divider(height: 24, color: Palette.line),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(sample.id, style: _heading),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(sample.location, style: _muted),
            ),
            _metrics({
              'Availability': _pct(sample.values.ready.percent),
              'CPU': _pct(sample.values.cpu.mean),
              'Probe latency': _ms(sample.values.latency.mean),
              'Probe loss': sample.values.loss.count == 0
                  ? '—'
                  : '${_pct(sample.values.loss.percent)} (${sample.values.loss.total}/${sample.values.loss.count})',
              if (sample.values.memory.count > 0)
                'Memory': _pct(sample.values.memory.mean),
              if (sample.values.steal.count > 0)
                'CPU steal': _pct(sample.values.steal.mean),
            }),
          ],
        ],
      ),
    ]);
  }
}
