part of 'directory.dart';

/// Only public coordinates for browsing survive restart. No user IP, peer
/// permissions, scores or device identifiers are written to the cache.
class DirectoryCache {
  DirectoryCache(this.file);
  final File file;

  Future<void> write(List<RegisteredNode> nodes, int now) async {
    final bytes = utf8.encode(
      jsonEncode({
        'version': 1,
        'serverTime': now,
        'nodes': [
          for (final n in nodes)
            {
              'id': n.id,
              'location': n.location,
              'ipv4': n.ip,
              if (n.position case final point?)
                'position': {
                  'latitude': point.latitude,
                  'longitude': point.longitude,
                },
            },
        ],
      }),
    );
    if (bytes.length > 1048576) return;
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes);
    await temp.rename(file.path);
  }

  Future<List<RegisteredNode>> read(int now) async {
    if (!await file.exists() || await file.length() > 1048576) return [];
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final stamp = data['serverTime'] as int;
    if (now < stamp || now - stamp >= 86400) return [];
    // Reuse wire validation even when the file has been edited.
    data['clientIp'] = '0.0.0.0';
    data['nodes'] = [
      for (final item in data['nodes'] as List)
        {
          'id': item['id'],
          'location': item['location'],
          if (item['position'] != null) 'position': item['position'],
          'ipv4': item['ipv4'],
          'lastSeen': stamp,
          'vpnReady': false,
        },
    ];
    return [
      for (final n in DirectorySnapshot.parse(jsonEncode(data)).nodes)
        n.savedCopy,
    ];
  }
}

int get _now => DateTime.now().millisecondsSinceEpoch ~/ 1000;
Future<DirectoryCache> _cache() async => DirectoryCache(
  File('${(await getApplicationCacheDirectory()).path}/vpn-directory-v1.json'),
);

Future<List<RegisteredNode>> cachedDirectory() async {
  try {
    return await (await _cache()).read(_now);
  } catch (_) {
    return [];
  }
}

Future<void> _saveDirectory(List<RegisteredNode> nodes) async {
  try {
    await (await _cache()).write(nodes, _now);
  } catch (_) {
    /* optional cache */
  }
}

class DirectoryValidators {
  final _entries = <String, ({String tag, List nodes})>{};
  String? tag(String path) => _entries[path]?.tag;
  void remember(String path, String? tag, String body) {
    _entries.remove(path);
    if (tag == null || tag.length > 128) return;
    if (_entries.length >= 12) _entries.remove(_entries.keys.first);
    _entries[path] = (tag: tag, nodes: jsonDecode(body)['nodes'] as List);
  }

  DirectorySnapshot revalidate(
    String path,
    String? tag,
    String? time,
    String? ip,
    int now,
  ) {
    final entry = _entries[path];
    if (entry == null || entry.tag != tag) {
      throw const FormatException('Unexpected validator');
    }
    return DirectorySnapshot.parse(
      jsonEncode({
        'version': 1,
        'nodes': entry.nodes,
        'serverTime': int.parse(time ?? ''),
        'clientIp': ip,
      }),
      now: now,
    );
  }
}

final _validators = DirectoryValidators();

/// Only an edge into degraded service schedules work. A persistent noisy
/// link cannot trigger a request per native status sample.
class DirectoryRefreshGate {
  bool _poor = false;
  final _cooldown = Stopwatch();
  bool update(bool poor) {
    final edge = poor && !_poor;
    _poor = poor;
    if (!edge || (_cooldown.isRunning && _cooldown.elapsed.inSeconds < 30)) {
      return false;
    }
    _cooldown
      ..reset()
      ..start();
    return true;
  }
}

/// Expire only the affected entries. Other groups can have different ages.
int? nextDirectoryExpiry(List<RegisteredNode> nodes, int elapsed) {
  int? next;
  for (final n in nodes.where((n) => !n.saved)) {
    for (final ttl in [n.lifetime, if (n.cpuPercent != null) 30]) {
      final at = ttl - n.age;
      if (at > elapsed && (next == null || at < next)) next = at;
    }
  }
  return next;
}

List<RegisteredNode> expireDirectory(List<RegisteredNode> nodes, int elapsed) =>
    [
      for (final n in nodes)
        if (n.saved || n.age + elapsed >= n.lifetime)
          n.savedCopy
        else if (n.cpuPercent != null && n.age + elapsed >= 30)
          RegisteredNode(
            n.id,
            n.location,
            n.ip,
            n.age,
            n.vpnReady,
            n.probeEnabled,
            null,
            false,
            n.availableSlots,
            n.gatewayCost,
          )
        else
          n,
    ];

/// One bounded series per warm-up. A new deployment can start a new
/// series after a complete listing. The view owns lifecycle checks.
class DirectoryWarmup {
  Timer? _timer;
  int _attempts = 0;

  void cancel() => _timer?.cancel();

  void observe(DirectorySnapshot result, void Function() retry) {
    cancel();
    if (result.pending.isEmpty) {
      _attempts = 0;
    } else if (_attempts < 6) {
      _attempts++;
      _timer = Timer(const Duration(seconds: 5), retry);
    }
  }
}
