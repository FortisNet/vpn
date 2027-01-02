import '../diagnostics.dart';
import 'app_release.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'route_reads.dart';

import 'package:path_provider/path_provider.dart';
part 'directory_cache.dart';

const directoryRefreshInterval = Duration(minutes: 5);

class RegisteredNode {
  final String id;
  final String location;
  final String ip;
  final int age;
  final bool vpnReady;
  final bool probeEnabled;
  final int? cpuPercent;
  final bool sustainedLoad;
  final int? availableSlots;
  final int? freeSlots;
  // A public listing can suggest a new region. Native authorization must
  // be refreshed before the first connection outside the installed pair.
  final bool needsBinding;
  final ({double latitude, double longitude})? position;
  final int? gatewayCost;
  final bool saved;
  final int? connectedClients;
  RegisteredNode get savedCopy => RegisteredNode(
    id,
    location,
    ip,
    90,
    false,
    false,
    null,
    false,
    null,
    null,
    true,
    null,
    null,
    false,
    position,
  );
  bool get canRecheck => saved || vpnReady;

  // The directory has verified probe history. Older directories expose
  // only CPU and free slots on the 32-slot profile.
  int get selectionCost =>
      gatewayCost ??
      5500 +
          25 * (cpuPercent ?? 100) +
          2000 * (32 - (availableSlots ?? 0).clamp(0, 32)) ~/ 32;

  int get lifetime => availableSlots == null ? 90 : 20;

  const RegisteredNode(
    this.id,
    this.location,
    this.ip,
    this.age,
    this.vpnReady, [
    this.probeEnabled = false,
    this.cpuPercent,
    this.sustainedLoad = false,
    this.availableSlots,
    this.gatewayCost,
    this.saved = false,
    this.connectedClients,
    this.freeSlots,
    this.needsBinding = false,
    this.position,
  ]);
}

class DirectorySnapshot {
  final String clientIp;
  final List<RegisteredNode> nodes;

  final Set<String> pending;
  final bool profileUnavailable;
  const DirectorySnapshot(
    this.clientIp,
    this.nodes, {
    this.profileUnavailable = false,
    this.pending = const {},
  });

  DirectorySnapshot authorized(Set<String>? peers) => DirectorySnapshot(
    clientIp,
    nodes
        .where(
          (node) => peers == null
              ? node.availableSlots != 0
              : peers.contains(node.ip),
        )
        .toList(),
  );

  // Keep every public entry visible. A listed node may be ineligible
  // for this device, including when its native profile cannot be read.
  DirectorySnapshot forBrowsing(Set<String>? peers, {bool regional = false}) {
    final permitted = authorized(peers).nodes.toSet();
    // A fresh install can discover candidates. They still require a signed
    // bind before the tunnel may use them, including an empty native profile.
    final rebind = regional && peers != null;
    return DirectorySnapshot(
      clientIp,
      [
        for (final n in nodes)
          if (permitted.contains(n))
            n
          else
            RegisteredNode(
              n.id,
              n.location,
              n.ip,
              n.age,
              rebind && n.vpnReady && (n.availableSlots ?? 0) > 0,
              false,
              n.cpuPercent,
              n.sustainedLoad,
              n.availableSlots,
              n.gatewayCost,
              n.saved,
              n.connectedClients,
              n.freeSlots,
              rebind,
              n.position,
            ),
      ],
      profileUnavailable: peers?.isEmpty == true,
      pending: pending,
    );
  }

  // A reconnect reuses its reservation. Filtering can never restore
  // permission for a node excluded by the device profile.
  DirectorySnapshot forAccess({required bool free, required bool reconnect}) {
    if (!free) return this;
    return DirectorySnapshot(
      clientIp,
      [
        for (final n in nodes)
          if (n.freeSlots == null)
            n
          else
            RegisteredNode(
              n.id,
              n.location,
              n.ip,
              n.age,
              n.vpnReady &&
                  ((reconnect && !n.needsBinding) || n.freeSlots! > 0),
              n.probeEnabled,
              n.cpuPercent,
              n.sustainedLoad,
              n.freeSlots,
              n.gatewayCost,
              n.saved,
              n.connectedClients,
              n.freeSlots,
              n.needsBinding,
              n.position,
            ),
      ],
      pending: pending,
      profileUnavailable: profileUnavailable,
    );
  }

  factory DirectorySnapshot.parse(String raw, {int? now}) {
    final payload = jsonDecode(raw) as Map<String, dynamic>;
    final items = payload['nodes'] as List;
    if (payload['version'] != 1 || items.length > 4096) {
      throw const FormatException('Unsupported directory');
    }
    final serverTime = payload['serverTime'] as int;
    if (now != null && (now - serverTime > 30 || serverTime - now > 5)) {
      throw const FormatException('Stale directory');
    }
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
      // A standby shares its primary's app pool. The generic node count
      // also includes dedicated slots and cannot predict app admission.
      final pool = entry['appCapacity'];
      if (pool != null &&
          (pool is! Map ||
              pool['fresh'] is! bool ||
              pool['paid'] is! int ||
              pool['free'] is! int ||
              pool['free'] < 0 ||
              pool['free'] > pool['paid'] ||
              pool['paid'] > 252)) {
        throw const FormatException('Invalid app capacity');
      }
      final slots = pool is Map
          ? (pool['fresh'] == true ? pool['paid'] : 0)
          : entry['availableSlots'];
      if (slots != null &&
          (slots is! int || slots < 0 || slots > (pool is Map ? 252 : 32))) {
        throw const FormatException('Invalid available slots');
      }
      final cost = entry['gatewayCost'];
      if (cost != null &&
          (cost is! int || cost < 0 || cost > 10000 || slots == null)) {
        throw const FormatException('Invalid gateway cost');
      }
      final clients = entry['connectedClients'];
      if (clients != null &&
          (clients is! int ||
              clients < 0 ||
              clients > (pool is Map ? 255 : 32) ||
              slots == null)) {
        throw const FormatException('Invalid client count');
      }
      final cpu = entry['cpuPercent'];
      if (cpu != null && (cpu is! int || cpu < 0 || cpu > 100)) {
        throw const FormatException('Invalid CPU reading');
      }
      final age = serverTime - (entry['lastSeen'] as int);
      if (!RegExp(r'^[a-z][a-z0-9-]{1,31}$').hasMatch(id) ||
          !ids.add(id) ||
          !addresses.add(ip) ||
          label.isEmpty ||
          label.length > 70 ||
          label.contains(RegExp(r'[\x00-\x1f]')) ||
          age < -5) {
        throw const FormatException('Invalid node');
      }
      final point = entry['position'];
      ({double latitude, double longitude})? position;
      if (point != null) {
        if (point case {'latitude': num lat, 'longitude': num lon}
            when lat.abs() <= 90 && lon.abs() <= 180) {
          position = (latitude: lat.toDouble(), longitude: lon.toDouble());
        } else {
          throw const FormatException('Invalid city coordinates');
        }
      }
      if (age < 90) {
        nodes.add(
          RegisteredNode(
            id,
            label,
            ip,
            age < 0 ? 0 : age,
            (entry['vpnReady'] as bool) && (slots == null || age < 20),
            entry['probeEnabled'] == true,
            age < 30 ? cpu as int? : null,
            age < 30 && cpu != null && entry['sustainedLoad'] == true,
            slots as int?,
            cost as int?,
            false,
            age < 20 && entry["vpnReady"] == true ? clients as int? : null,
            pool is Map
                ? (pool['fresh'] == true ? pool['free'] as int : 0)
                : null,
            false,
            position,
          ),
        );
      }
    }
    nodes.sort((a, b) => a.id.compareTo(b.id));
    final pending = (payload['pending'] ?? const []);
    if (pending is! List ||
        pending.length + items.length > 4096 ||
        pending.any(
          (id) =>
              id is! String ||
              !RegExp(r'^[a-z][a-z0-9-]{1,31}$').hasMatch(id) ||
              !ids.add(id),
        )) {
      throw const FormatException('Invalid pending gateway');
    }
    return DirectorySnapshot(
      address(payload['clientIp']),
      nodes,
      pending: pending.cast<String>().toSet(),
    );
  }
}

class DirectoryRestricted implements Exception {}

/// The listing was not requested, or was cut off, to keep it from leaving
/// outside a tunnel that is wanted. Never retried.
class DirectoryWithheld implements Exception {}

/// Whether an automatic listing must wait for the tunnel. Android's service
/// knows this even before the client has read its first status.
Future<bool> listingWithheld() async {
  if (!Platform.isAndroid) return false;
  try {
    return await const VpnChannel('fortiswire/android')
            .invokeMethod<bool>('withholdRequests')
            .timeout(const Duration(seconds: 2)) ??
        false;
  } catch (_) {
    return false;
  }
}

/// Cancel pending directory retries, exit checks and statistics requests.
void abortListings() => dashboardReads.abort();

enum ExitEvidence { matched, mismatch, unavailable }

Future<ExitEvidence> verifyExit(
  String? peer, {
  Future<DirectorySnapshot> Function() read = _readIp,
}) async {
  if (peer == null) return ExitEvidence.unavailable;
  try {
    final observed = await read();
    return observed.clientIp == peer
        ? ExitEvidence.matched
        : ExitEvidence.mismatch;
  } catch (_) {
    return ExitEvidence.unavailable;
  }
}

// Retry a transient directory failure once with a fresh connection. Keep the
// original deadline and leave independent exit-IP verification single-shot.
Future<DirectorySnapshot> readDirectoryWithRetry(
  Future<DirectorySnapshot> Function(Duration) read,
) async {
  const budget = Duration(seconds: 8);
  final clock = Stopwatch()..start();
  try {
    return await read(budget);
  } catch (error) {
    if (error is! SocketException &&
        error is! HttpException &&
        error is! TimeoutException) {
      rethrow;
    }
    if (budget - clock.elapsed < const Duration(seconds: 1)) rethrow;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final remaining = budget - clock.elapsed;
    if (remaining <= Duration.zero) rethrow;
    return read(remaining);
  }
}

Future<DirectorySnapshot> fetchDirectory() async {
  final snapshot = await fetchScope('/api/nodes');
  if (snapshot.pending.isEmpty) unawaited(_saveDirectory(snapshot.nodes));
  return snapshot;
}

Future<DirectorySnapshot> fetchScope(String path) async {
  final started = dashboardReads.generation;
  final snapshot = await readDirectoryWithRetry((timeout) {
    // Also covers the pause before the retry.
    if (started != dashboardReads.generation) throw DirectoryWithheld();
    return _readDirectory(path, timeout);
  });
  final platform = Platform.operatingSystem;
  if (!const {'android', 'ios', 'macos'}.contains(platform)) return snapshot;
  try {
    final peers = await VpnChannel('fortiswire/$platform')
        .invokeListMethod<String>('gateways', {
          'checkPool': platform == 'android' && snapshot.nodes.length > 1,
        })
        .timeout(const Duration(seconds: 5));
    return snapshot.forBrowsing(
      peers?.toSet(),
      regional: const bool.fromEnvironment(
        'FORTIS_DIRECT_PRODUCT',
        defaultValue: bool.hasEnvironment('FORTIS_GATEWAY_CA'),
      ),
    );
  } catch (_) {
    return snapshot.forBrowsing(const {});
  }
}

/// Read only public telemetry. A health refresh cannot change peer permissions.
Future<RegisteredNode?> fetchGatewayHealth(RegisteredNode node) async {
  if (!RegExp(r'^[a-z][a-z0-9-]{1,31}$').hasMatch(node.id)) return null;
  final data = await _readDirectory('/api/nodes/${node.id}/health');
  return data.nodes
      .where((n) => n.id == node.id && n.ip == node.ip)
      .firstOrNull;
}

Future<DirectorySnapshot> _readIp() => _readDirectory('/api/ip');
Future<DirectorySnapshot> _readDirectory(
  String path, [
  Duration timeout = const Duration(seconds: 8),
]) async {
  final ipOnly = path == '/api/ip';
  final trace = ipOnly ? diagnostics.exitIp() : diagnostics.directory(path);
  final client = dashboardReads.start();
  try {
    Future<DirectorySnapshot> read() async {
      final request = await client.getUrl(Uri.https('vpn.fortisnet.io', path));
      request.prepareFortisRequest();
      if (!ipOnly) {
        request.headers.set('X-Fortis-Listing', '1');
        final tag = _validators.tag(path);
        if (tag != null) request.headers.set('If-None-Match', tag);
      }
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache, no-store');
      trace.sending(request);
      final response = await request.close();
      trace.responding(response);
      if (!ipOnly && response.statusCode == 304) {
        return _validators.revalidate(
          path,
          response.headers.value('etag'),
          response.headers.value('x-fortis-time'),
          response.headers.value('x-fortis-ip'),
          _now,
        );
      }
      if (response.statusCode == 403) throw DirectoryRestricted();
      if (const {502, 503, 504}.contains(response.statusCode) &&
          response.headers.value(HttpHeaders.retryAfterHeader) == null) {
        throw HttpException('Directory HTTP ${response.statusCode}');
      }
      if (response.statusCode != 200 ||
          response.headers.contentType?.mimeType != 'application/json') {
        throw const FormatException('Unavailable directory');
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > (ipOnly ? 65536 : 4 * 1024 * 1024)) {
          throw const FormatException('Directory too large');
        }
        bytes.addAll(chunk);
        trace.received = bytes.length;
      }
      trace.responseRead();
      final body = utf8.decode(bytes);
      trace.responseText(body);
      final snapshot = DirectorySnapshot.parse(
        ipOnly
            ? jsonEncode({
                ...jsonDecode(body) as Map<String, dynamic>,
                'nodes': [],
              })
            : body,
        now: _now,
      );
      if (!ipOnly) {
        _validators.remember(path, response.headers.value('etag'), body);
      }
      return snapshot;
    }

    final listing = await read().timeout(timeout);
    trace.success();
    return listing;
  } catch (error) {
    trace.failure(error);
    if (!dashboardReads.owns(client)) throw DirectoryWithheld();
    rethrow;
  } finally {
    dashboardReads.finish(client);
  }
}
