part of 'network_statistics.dart';

/// Keep both parts of each average. A node with one probe should not have
/// the same weight as a node with hundreds of probes.
class Measurement {
  const Measurement(this.total, this.count);
  final num total, count;
  double? get mean => count == 0 ? null : total / count;
  double? get percent => count == 0 ? null : 100 * total / count;
  Measurement operator +(Measurement other) =>
      Measurement(total + other.total, count + other.count);

  static Measurement read(List row, int offset, num maximum) {
    final total = row[offset] ?? 0;
    final count = row[offset + 1] ?? 0;
    if (total is! num ||
        !total.isFinite ||
        total < 0 ||
        count is! int ||
        count < 0 ||
        count > 1 << 52 ||
        total > maximum * count ||
        (count > 0 && row[offset] == null)) {
      throw const FormatException();
    }
    return Measurement(total, count);
  }
}

class NodeInterval {
  const NodeInterval(
    this.ready,
    this.cpu,
    this.latency,
    this.loss,
    this.memory,
    this.steal,
  );
  final Measurement ready, cpu, latency, loss, memory, steal;
  NodeInterval operator +(NodeInterval b) => NodeInterval(
    ready + b.ready,
    cpu + b.cpu,
    latency + b.latency,
    loss + b.loss,
    memory + b.memory,
    steal + b.steal,
  );
}

typedef NodeSample = ({String id, String location, NodeInterval values});
typedef Area = ({String country, String? region});

class NetworkBreakdown {
  NetworkBreakdown._(this.end, this._bins);
  final DateTime end;
  final List<Map<Area, List<NodeSample>>> _bins;

  Map<Area, List<NodeSample>> areas(int index, String country) => {
    for (final e in _bins[index].entries)
      if (country == 'world' || e.key.country == country) e.key: e.value,
  };

  factory NetworkBreakdown.parse(String source, NetworkStatistics chart) {
    final data = jsonDecode(source);
    // Independently cached public reports may cross a publication boundary.
    // Never put a newer node value under an older chart column.
    if (data is! Map ||
        data['version'] != 3 ||
        data['period'] != chart.period ||
        data['sampledAt'] != chart.sampledAt.millisecondsSinceEpoch ~/ 1000 ||
        data['start'] != chart.start.millisecondsSinceEpoch ~/ 1000 ||
        data['width'] != chart.width.inSeconds) {
      throw const FormatException('Different statistics snapshot');
    }
    final latest = data['latest'];
    final series = data['series'];
    if (latest is! int ||
        latest < data['start'] ||
        latest > data['sampledAt'] ||
        series is! List ||
        series.length > 4096) {
      throw const FormatException();
    }
    final bins = List.generate(
      chart.groups['world']!.points.length,
      (_) => <Area, List<NodeSample>>{},
    );
    Map<int, List> rows(Object? input, int length) {
      if (input is! List || input.length > bins.length) {
        throw const FormatException();
      }
      final result = <int, List>{};
      for (final row in input) {
        if (row is! List || row.length != length) throw const FormatException();
        final index = row.first;
        if (index is! int ||
            index < 0 ||
            index >= bins.length ||
            result.containsKey(index) ||
            data['start'] + index * chart.width.inSeconds > latest) {
          throw const FormatException();
        }
        result[index] = row;
      }
      return result;
    }

    final seen = <(String, String)>{};
    for (final node in series) {
      if (node is! Map) throw const FormatException();
      final id = node['id'], place = node['location'], region = node['region'];
      if (id is! String ||
          id.isEmpty ||
          id.length > 128 ||
          place is! String ||
          place.isEmpty ||
          place.length > 200 ||
          (region != null && (region is! String || region.length > 120)) ||
          !seen.add((id, place))) {
        throw const FormatException();
      }
      // A gateway can move during the period. Use its reported location
      // for each series and normalize the UK suffix like countries.sql.
      final code = RegExp(r'[A-Z]{2}$').firstMatch(place)?.group(0) ?? 'ZZ';
      final name = (region as String?)?.trim();
      final Area area = (
        country: code == 'UK' ? 'GB' : code,
        region: name == '' ? null : name,
      );
      final hosts = rows(node['hostPoints'] ?? [], 5);
      for (final entry in rows(node['points'], 9).entries) {
        final p = entry.value;
        final h = hosts[entry.key] ?? const [0, null, 0, null, 0];
        final values = NodeInterval(
          Measurement.read(p, 1, 1),
          Measurement.read(p, 3, 100),
          Measurement.read(p, 5, 3600000),
          Measurement.read(p, 7, 1),
          Measurement.read(h, 1, 100),
          Measurement.read(h, 3, 100),
        );
        (bins[entry.key][area] ??= []).add((
          id: id,
          location: place,
          values: values,
        ));
      }
    }
    return NetworkBreakdown._(
      DateTime.fromMillisecondsSinceEpoch((latest + 1) * 1000, isUtc: true),
      bins,
    );
  }
}
