import 'dart:async';
import 'dart:convert';
import 'dart:io';

const directoryRefreshInterval = Duration(minutes: 2);

class RegisteredNode {
  final String id;
  final String location;
  final String ip;
  final int age;
  final bool vpnReady;
  final bool probeEnabled;
  final int? cpuPercent;
  final bool sustainedLoad;

  const RegisteredNode(
    this.id,
    this.location,
    this.ip,
    this.age,
    this.vpnReady, [
    this.probeEnabled = false,
    this.cpuPercent,
    this.sustainedLoad = false,
  ]);
}

class DirectorySnapshot {
  final String clientIp;
  final List<RegisteredNode> nodes;

  const DirectorySnapshot(this.clientIp, this.nodes);

  factory DirectorySnapshot.parse(String raw) {
    final payload = jsonDecode(raw) as Map<String, dynamic>;
    final items = payload['nodes'] as List;
    if (payload['version'] != 1 || items.length > 256) {
      throw const FormatException('Unsupported directory');
    }
    final now = payload['serverTime'] as int;
    final ids = <String>{};
    final addresses = <String>{};
    String address(String ip) {
      final parsed = InternetAddress.tryParse(ip);
      if (parsed == null ||
          parsed.type != InternetAddressType.IPv4 ||
          parsed.address != ip) {
        throw const FormatException('Invalid IP address');
      }
      return ip;
    }

    final nodes = <RegisteredNode>[];
    for (final entry in items) {
      final id = entry['id'] as String;
      final label = entry['location'] as String;
      final ip = address(entry['ipv4']);
      final cpu = entry['cpuPercent'];
      if (cpu != null && (cpu is! int || cpu < 0 || cpu > 100)) {
        throw const FormatException('Invalid CPU reading');
      }
      final age = now - (entry['lastSeen'] as int);
      if (!RegExp(r'^[a-z][a-z0-9-]{1,31}$').hasMatch(id) ||
          !ids.add(id) ||
          !addresses.add(ip) ||
          label.isEmpty ||
          label.length > 70 ||
          label.contains(RegExp(r'[\x00-\x1f]')) ||
          age < -5) {
        throw const FormatException('Invalid node');
      }
      if (age < 90) {
        nodes.add(
          RegisteredNode(
            id,
            label,
            ip,
            age < 0 ? 0 : age,
            entry['vpnReady'] as bool,
            entry['probeEnabled'] == true,
            age < 30 ? cpu as int? : null,
            age < 30 && cpu != null && entry['sustainedLoad'] == true,
          ),
        );
      }
    }
    nodes.sort((a, b) => a.id.compareTo(b.id));
    return DirectorySnapshot(address(payload['clientIp']), nodes);
  }
}

class DirectoryRestricted implements Exception {}

Future<DirectorySnapshot> fetchDirectory() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    Future<DirectorySnapshot> read() async {
      final request = await client.getUrl(
        Uri.https('vpn.fortisnet.io', '/api/nodes'),
      );
      request.followRedirects = false;
      final response = await request.close();
      if (response.statusCode == 403) throw DirectoryRestricted();
      if (response.statusCode != 200 ||
          response.headers.contentType?.mimeType != 'application/json') {
        throw const FormatException('Unavailable directory');
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 65536) {
          throw const FormatException('Directory too large');
        }
        bytes.addAll(chunk);
      }
      return DirectorySnapshot.parse(utf8.decode(bytes));
    }

    return await read().timeout(const Duration(seconds: 8));
  } finally {
    client.close(force: true);
  }
}
