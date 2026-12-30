import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../diagnostics.dart';
import 'app_release.dart';

part 'network_breakdown.dart';

const networkWindows = <String, String>{
  '1h': '1 hour',
  '12h': '12 hours',
  '1d': '1 day',
  '7d': '7 days',
  '30d': '30 days',
  '3mo': '3 months',
  '1y': '1 year',
  'all': 'All time',
};

const chartMetrics = ['Availability', 'CPU', 'Slot use'];

class CountrySummary {
  CountrySummary(
    this.nodes,
    this.checks,
    this.attempts,
    this.first,
    this.means,
    this.busy,
    this.latency,
    this.loss,
    this.points,
  );
  final int nodes, checks, attempts;
  final DateTime? first;
  final List<num?> means;
  final num? busy, latency, loss;
  final List<List<num?>?> points;
}

class NetworkStatistics {
  NetworkStatistics(
    this.period,
    this.sampledAt,
    this.start,
    this.width,
    this.groups,
  );
  final String period;
  final DateTime sampledAt, start;
  final Duration width;
  final Map<String, CountrySummary> groups;
  bool get stale =>
      DateTime.now().difference(sampledAt) > const Duration(minutes: 30);

  factory NetworkStatistics.parse(String source) {
    final data = jsonDecode(source);
    int integer(Object? value, int min, int max) {
      if (value is! int || value < min || value > max) {
        throw const FormatException();
      }
      return value;
    }

    num? metric(Object? value, [num upper = 100]) {
      if (value == null) return null;
      if (value is! num || !value.isFinite || value < 0 || value > upper) {
        throw const FormatException();
      }
      return value;
    }

    DateTime stamp(int t) =>
        DateTime.fromMillisecondsSinceEpoch(t * 1000, isUtc: true);
    if (data is! Map ||
        data['version'] != 2 ||
        !networkWindows.containsKey(data['period'])) {
      throw const FormatException();
    }
    final sampled = integer(data['sampledAt'], 0, 253402300799);
    final start = integer(data['start'], 0, sampled);
    final width = integer(data['width'], 900, 253402300799);
    // sampledAt is the collector clock. Public bins end earlier for privacy.
    // A 12h report may span 24 bins plus the publication delay. Limit the
    // chart itself to 24 and still reject any point outside the chart.
    final count = (1 + (sampled - start) ~/ width).clamp(1, 24);
    final groups = data['groups'];
    if (width % 900 != 0 ||
        groups is! Map ||
        groups.length > 257 ||
        !groups.containsKey('world')) {
      throw const FormatException();
    }
    final result = <String, CountrySummary>{};
    for (final entry in groups.entries) {
      final code = entry.key as String;
      final g = entry.value;
      if ((code != 'world' && !RegExp(r'^[A-Z]{2}$').hasMatch(code)) ||
          g is! Map ||
          g['points'] is! List) {
        throw const FormatException();
      }
      final bins = List<List<num?>?>.filled(count, null);
      for (final point in g['points']) {
        if (point is! List || point.length != 4) throw const FormatException();
        final index = integer(point[0], 0, count - 1);
        if (bins[index] != null) throw const FormatException();
        bins[index] = [for (final v in point.skip(1)) metric(v)];
      }
      final attempts = integer(g['attempts'], 0, 1 << 52);
      result[code] = CountrySummary(
        integer(g['nodes'], 1, 256),
        integer(g['checks'], 0, attempts),
        attempts,
        g['first'] == null ? null : stamp(integer(g['first'], start, sampled)),
        [metric(g['availability']), metric(g['cpu']), metric(g['utilization'])],
        metric(g['busy']),
        metric(g['latency'], 3600000),
        metric(g['loss']),
        bins,
      );
    }
    return NetworkStatistics(
      data['period'],
      stamp(sampled),
      stamp(start),
      Duration(seconds: width),
      result,
    );
  }
}

Future<NetworkStatistics> fetchStatistics(String period) =>
    _fetchReport(period, false, (text) {
      final result = NetworkStatistics.parse(text);
      if (result.period != period) throw const FormatException();
      return result;
    });

Future<NetworkBreakdown> fetchBreakdown(NetworkStatistics chart) =>
    _fetchReport(
      chart.period,
      true,
      (text) => NetworkBreakdown.parse(text, chart),
    );

Future<T> _fetchReport<T>(
  String period,
  bool detailed,
  T Function(String) parse,
) async {
  if (!networkWindows.containsKey(period)) throw ArgumentError.value(period);
  final trace = diagnostics.statistics(detailed: detailed);
  final report = detailed ? 'network' : 'countries';
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  Future<T> read() async {
    final request = await http.getUrl(
      Uri.https('vpn.fortisnet.io', '/api/statistics/$report/$period'),
    );
    request.prepareFortisRequest();
    trace.sending(request);
    final reply = await request.close();
    trace.responding(reply);
    if (reply.statusCode != 200 ||
        reply.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('Statistics unavailable');
    }
    final bytes = <int>[];
    await for (final part in reply) {
      if (bytes.length + part.length > (detailed ? 2097152 : 524288)) {
        throw const FormatException('Statistics too large');
      }
      bytes.addAll(part);
      trace.received = bytes.length;
    }
    trace.responseRead();
    final text = utf8.decode(bytes);
    trace.responseText(text);
    return parse(text);
  }

  try {
    final value = await read().timeout(const Duration(seconds: 10));
    trace.success();
    return value;
  } catch (error) {
    trace.failure(error);
    rethrow;
  } finally {
    http.close(force: true);
  }
}
