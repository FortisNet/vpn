part of 'statistics_panel.dart';

const _clientDefaultPeriod = '7d';

/// My Client groups the saved 15-minute buckets into oldest-first bars.
class _ClientUsage {
  _ClientUsage(ClientHistory history, String period) {
    final now = history.slot;
    count = const {
      '1h': 4,
      '12h': 48,
      '1d': 96,
      '7d': ClientHistory.capacity,
    }[period]!;
    total = UsageBucket(now);
    bars = List.generate(
      period == '7d' ? 7 : math.min(count, 12),
      UsageBucket.new,
    );
    for (final bucket in history.entries) {
      final offset = now - bucket.slot;
      if (offset < 0 || offset >= count) continue;
      total.add(bucket);
      bars[bars.length - 1 - offset * bars.length ~/ count].add(bucket);
    }
    peak = bars.fold<int>(1, (a, b) => math.max(a, b.down + b.up));
  }

  late final int count, peak;
  late final UsageBucket total;
  late final List<UsageBucket> bars;
  int get minutesPerBar => count * 15 ~/ bars.length;
  String barTime(int index) => _stamp(
    DateTime.fromMillisecondsSinceEpoch(
      (total.slot + 1 - count + index * count ~/ bars.length) *
          ClientHistory.interval,
    ),
  );
}

class _TransferBars extends StatelessWidget {
  const _TransferBars(this.usage, {required this.height});
  final _ClientUsage usage;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final b in usage.bars)
          Expanded(
            child: Tooltip(
              message:
                  '${usage.barTime(b.slot)} · ↓ ${_size(b.down)} · ↑ ${_size(b.up)}',
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      height: (height - 2) * b.up / usage.peak,
                      color: const Color(0xff94baff),
                    ),
                    Container(
                      height: (height - 2) * b.down / usage.peak,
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
  );
}

class ClientTransferPreview extends StatelessWidget {
  const ClientTransferPreview({
    super.key,
    required this.history,
    this.minute,
    this.selected,
    required this.onTap,
  });
  final ClientHistory history;
  final int? minute, selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final tr = strings.localize;
    return ListenableBuilder(
      listenable: history,
      builder: (context, _) {
        final end = minute ?? history.clock().millisecondsSinceEpoch ~/ 60000;
        final data = history.transferWindow(end);
        final cursor = selected == null
            ? null
            : data.length - 1 - (end - selected!);
        int down = 0, up = 0;
        for (final point in data.whereType<MinuteTransfer>()) {
          down += point.down;
          up += point.up;
        }
        final point = cursor == null ? null : data[cursor];
        final download = cursor == null
            ? _size(down)
            : point == null
            ? '—'
            : _size(point.down);
        final upload = cursor == null
            ? _size(up)
            : point == null
            ? '—'
            : _size(point.up);
        return Semantics(
          button: true,
          label: tr('My Client'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('Data transferred'),
                        style: const TextStyle(
                          color: Palette.text,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: Palette.accent),
                  ],
                ),
                const SizedBox(height: 6),
                if (!history.ready)
                  Text(
                    strings.polish ? 'Wczytywanie…' : 'Loading…',
                    style: _muted,
                  )
                else if (!history.enabled)
                  Text(
                    tr(
                      'History is off. Tap the cog and choose Settings to enable it.',
                    ),
                    style: _muted,
                  )
                else if (data.every((point) => point == null))
                  Text(
                    tr(
                      'No samples yet. Connect to a VPN node to see your usage here.',
                    ),
                    style: _muted,
                  )
                else ...[
                  SizedBox(
                    height: 48,
                    child: CustomPaint(painter: _MinuteBars(data, cursor)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 16,
                    children: [
                      Text(
                        "${tr('↓ Download')}  $download",
                        style: const TextStyle(
                          color: Palette.accent,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        "${tr('↑ Upload')}  $upload",
                        style: const TextStyle(
                          color: Color(0xff94baff),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Align each minute with the CPU and memory points above it. Missing minutes
/// have no bar and show a dash when selected.
class _MinuteBars extends CustomPainter {
  _MinuteBars(this.data, this.cursor);
  final List<MinuteTransfer?> data;
  final int? cursor;

  @override
  void paint(Canvas canvas, Size size) {
    final peak = data.whereType<MinuteTransfer>().fold<int>(
      1,
      (peak, p) => math.max(peak, p.down + p.up),
    );
    final step = size.width / (data.length - 1);
    final paint = Paint()..strokeWidth = step * .8;
    final scale = size.height / peak;
    for (var i = 0; i < data.length; i++) {
      final p = data[i];
      if (p == null) continue;
      final x = step * i;
      final middle = size.height - scale * p.down;
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x, middle),
        paint..color = Palette.accent,
      );
      canvas.drawLine(
        Offset(x, middle),
        Offset(x, middle - scale * p.up),
        paint..color = const Color(0xff94baff),
      );
    }
    if (cursor case final index?) {
      final x = step * index;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()..color = Palette.secondary,
      );
    }
  }

  @override
  bool shouldRepaint(_MinuteBars oldDelegate) => true;
}
