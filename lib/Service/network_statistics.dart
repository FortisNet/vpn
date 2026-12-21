import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

class GatewaySummary {
  GatewaySummary(
    this.id,
    this.location,
    this.hardware,
    this.windows,
    this.current,
    this.cpu,
    this.available,
    this.slots,
  );
  final String id, location;
  final Map<String, dynamic> hardware;
  final Map<String, Map<String, num?>> windows;
  final int? current, cpu, available, slots;
}

class NetworkStatistics {
  NetworkStatistics(this.sampledAt, this.nodes);
  final DateTime sampledAt;
  final List<GatewaySummary> nodes;
  bool get stale =>
      DateTime.now().difference(sampledAt) > const Duration(minutes: 30);

  factory NetworkStatistics.parse(String source) {
    final data = jsonDecode(source);
    if (data is! Map ||
        data['version'] != 1 ||
        data['intervalSeconds'] != 900 ||
        data['sampledAt'] is! int ||
        data['sampledAt'] < 0 ||
        data['sampledAt'] > 253402300799 ||
        data['nodes'] is! List ||
        data['nodes'].length > 256) {
      throw const FormatException('Invalid network summary');
    }
    final stamp = DateTime.fromMillisecondsSinceEpoch(
      (data['sampledAt'] as int) * 1000,
    );
    final nodes = <GatewaySummary>[];
    final ids = <String>{};
    for (final n in data['nodes']) {
      final id = n['id'] as String;
      if (!ids.add(id) ||
          !RegExp(r'^[a-z][a-z0-9-]{1,31}$').hasMatch(id) ||
          !const [0, 1, null].contains(n['ready'])) {
        throw const FormatException();
      }
      final windows = <String, Map<String, num?>>{};
      for (final key in networkWindows.keys) {
        final w = Map<String, num?>.from(n['windows'][key] as Map);
        for (final field in ['attempts', 'checks', 'cpuSamples', 'since']) {
          if (w[field] is! int || w[field]! < 0) throw const FormatException();
        }
        if (w['since']! > data['sampledAt'] ||
            (w['ready'] ?? 0) < 0 ||
            w['checks']! > w['attempts']! ||
            (w['ready'] ?? 0) > w['checks']! ||
            w['cpuSamples']! > w['checks']!) {
          throw const FormatException();
        }
        for (final field in [
          'availability',
          'cpuMean',
          'cpuPeak',
          'busyPercent',
          'probeLoss',
          'utilization',
        ]) {
          final v = w[field];
          if (v != null && (v < 0 || v > 100)) throw const FormatException();
        }
        windows[key] = w;
      }
      nodes.add(
        GatewaySummary(
          id,
          n['location'] as String,
          (n['specifications'] as Map<String, dynamic>?) ?? const {},
          windows,
          n['ready'] as int?,
          n['cpu'] as int?,
          n['available'] as int?,
          n['slots'] as int?,
        ),
      );
    }
    return NetworkStatistics(stamp, nodes);
  }
}

Future<NetworkStatistics> fetchStatistics() async {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  Future<NetworkStatistics> read() async {
    final request = await http.getUrl(
      Uri.https('vpn.fortisnet.io', '/api/statistics'),
    );
    request.followRedirects = false;
    final reply = await request.close();
    if (reply.statusCode != 200 ||
        reply.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('Statistics unavailable');
    }
    final bytes = <int>[];
    await for (final part in reply) {
      if (bytes.length + part.length > 2097152) {
        throw const FormatException('Statistics too large');
      }
      bytes.addAll(part);
    }
    return NetworkStatistics.parse(utf8.decode(bytes));
  }

  try {
    return await read().timeout(const Duration(seconds: 10));
  } finally {
    http.close(force: true);
  }
}
