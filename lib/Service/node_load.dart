import 'dart:async';

import 'vpn_service.dart';
import 'directory.dart';
import 'country_region.dart';
import 'country_names.dart';
import 'preview_vpn_service.dart';

extension NodeLoad on RegisteredNode {
  String get city => location.split(',').first.trim();

  String get country {
    final parts = location.split(',');
    final region = parts.last.trim();
    final member = CountryRegion.lookup(region);
    if (member != null) return member.name;
    for (final p in previewLocations) {
      if (p.countryCode.toLowerCase() == region.toLowerCase() ||
          p.country.toLowerCase() == region.toLowerCase() ||
          (region == 'UK' && p.countryCode == 'GB') ||
          (parts.length == 1 && p.city.toLowerCase() == region.toLowerCase())) {
        return p.country;
      }
    }
    return countryName(region) ??
        (parts.length > 1 ? region : 'Other locations');
  }

  CountryRegion? get region => CountryRegion.lookup(country)?.region;

  String get loadLabel => cpuPercent == null || age >= 30
      ? 'CPU unavailable'
      : sustainedLoad
      ? 'Busy · CPU $cpuPercent%'
      : 'CPU $cpuPercent%';
}

Map<String, List<RegisteredNode>> byCountry(Iterable<RegisteredNode> nodes) {
  final groups = <String, List<RegisteredNode>>{};
  for (final n in nodes) {
    (groups[n.country] ??= []).add(n);
  }
  for (final group in groups.values) {
    group.sort((a, b) {
      final city = a.city.toLowerCase().compareTo(b.city.toLowerCase());
      return city != 0 ? city : a.id.compareTo(b.id);
    });
  }
  return groups;
}

bool _measured(RegisteredNode n) =>
    n.vpnReady && n.age < 30 && n.cpuPercent != null;
String countryFlag(String country) {
  country =
      countryCodes[country] ?? CountryRegion.lookup(country)?.code ?? country;
  for (final location in previewLocations) {
    if (location.country == country) return location.flag;
  }
  if (RegExp(r'^[A-Z]{2}$').hasMatch(country)) {
    return String.fromCharCodes(country.codeUnits.map((c) => c + 0x1F1A5));
  }
  return '🌐';
}

String countryLoad(List<RegisteredNode> nodes) {
  final ready = nodes.where((n) => n.vpnReady && n.age < n.lifetime);
  final measured = ready.where(_measured);
  if (measured.isEmpty) return 'CPU unavailable';
  final avg =
      measured.fold<int>(0, (sum, n) => sum + n.cpuPercent!) / measured.length;
  final coverage = measured.length == ready.length
      ? ''
      : ' · ${measured.length}/${ready.length}';
  return 'Avg CPU ${avg.round()}%$coverage';
}

RegisteredNode? leastBusy(Iterable<RegisteredNode> nodes, [String? country]) {
  final ready = nodes
      .where(
        (n) =>
            (country == null || n.country == country) &&
            n.vpnReady &&
            !n.saved &&
            n.age < n.lifetime,
      )
      .toList();
  // A sole endpoint needs no load comparison. Unknown is never treated as zero.
  if (ready.length == 1) return ready.single;
  final measured = ready.where(_measured).toList();
  // A missing CPU sample cannot disqualify a current, authorized heartbeat.
  final candidates = (measured.isEmpty ? ready : measured)
    ..sort((a, b) {
      if (a.sustainedLoad != b.sustainedLoad) return a.sustainedLoad ? 1 : -1;
      int costOf(RegisteredNode n) => measured.isNotEmpty
          ? n.selectionCost
          : n.gatewayCost ?? (10000 - (n.availableSlots ?? 0));
      final cost = costOf(a).compareTo(costOf(b));
      if (cost != 0) return cost;
      final age = a.age.compareTo(b.age);
      if (age != 0) return age;
      final ip = a.ip.compareTo(b.ip);
      return ip != 0 ? ip : a.id.compareTo(b.id);
    });
  return candidates.firstOrNull;
}

VpnNode? directoryMarker(RegisteredNode s) {
  final point = s.position;
  if (point != null) {
    return VpnNode(
      id: s.id,
      country: s.country,
      countryCode: countryCodes[s.country] ?? s.location.split(',').last.trim(),
      city: s.city,
      latitude: point.latitude,
      longitude: point.longitude,
      latencyMs: 0,
    );
  }
  final city = s.city.toLowerCase();
  final geo = previewLocations
      .where((p) => p.city.toLowerCase() == city && p.country == s.country)
      .firstOrNull;
  if (geo == null) return null;
  return VpnNode(
    id: s.id,
    country: geo.country,
    countryCode: geo.countryCode,
    city: geo.city,
    latitude: geo.latitude,
    longitude: geo.longitude,
    latencyMs: 0,
  );
}

/// Refresh just the requested group. Other groups remain browsable but
/// must pass a new live profile check before a user can connect.
Future<DirectorySnapshot> directoryView(
  Future<DirectorySnapshot> Function() fetch,
  List<RegisteredNode> previous, {
  String? country,
  String? gateway,
}) async {
  if (fetch != fetchDirectory || (country == null && gateway == null)) {
    final result = await fetch();
    if (result.pending.isEmpty) return result;
    // The first network reply may beat disk restore on cold launch.
    final hints = previous.isEmpty && fetch == fetchDirectory
        ? await cachedDirectory()
        : previous;
    return mergeScope(hints, result);
  }
  final local = previous.where((n) => n.ip == gateway).firstOrNull;
  String path;
  if (country != null) {
    final region = previous
        .where((n) => n.country == country)
        .firstOrNull
        ?.location
        .split(',')
        .last
        .trim();
    final code = region == 'UK' ? 'GB' : region;
    if (code == null || !RegExp(r'^[A-Z]{2}$').hasMatch(code)) {
      if (gateway == null) return fetch();
      throw const FormatException('Unknown group');
    }
    path = '/api/nodes/$code';
  } else {
    path = '/api/nodes/near/$gateway';
  }
  final result = await fetchScope(path);
  return mergeScope(
    previous,
    result,
    country: country,
    location: local?.location,
  );
}

DirectorySnapshot mergeScope(
  List<RegisteredNode> previous,
  DirectorySnapshot result, {
  String? country,
  String? location,
}) {
  final ids = result.nodes.map((n) => n.id).toSet();
  final ips = result.nodes.map((n) => n.ip).toSet();
  final nodes = [
    ...result.nodes,
    for (final n in previous)
      if ((result.pending.contains(n.id) ||
              (country != null
                  ? n.country != country
                  : location != null && n.location != location)) &&
          !ids.contains(n.id) &&
          !ips.contains(n.ip))
        n.savedCopy,
  ];
  nodes.sort((a, b) => a.id.compareTo(b.id));
  return DirectorySnapshot(
    result.clientIp,
    nodes,
    profileUnavailable: result.profileUnavailable,
    pending: result.pending,
  );
}

/// Keep short-lived CPU readings fresh while browsing. A closed list, offline
/// snapshot or failed fetch never schedules a polling loop.
class CountryStatsRefresh {
  Timer? _timer;

  void cancel() => _timer?.cancel();

  void schedule(
    List<RegisteredNode> nodes,
    Set<String> expanded,
    void Function(String?) refresh,
  ) {
    cancel();
    final live = nodes.where(
      (n) =>
          expanded.contains(n.country) && !n.saved && n.availableSlots != null,
    );
    if (live.isEmpty) return;
    // Allow network time before the earliest heartbeat expires. Bound retries
    // when the directory keeps serving an old heartbeat.
    final delay = live.fold<int>(
      15,
      (seconds, n) => (n.lifetime - n.age - 2).clamp(5, seconds),
    );
    _timer = Timer(Duration(seconds: delay), () {
      if (expanded.isEmpty) return;
      // A scoped response marks other groups as saved. Use one snapshot
      // when comparing multiple countries rather than alternating them.
      refresh(expanded.length == 1 ? expanded.single : null);
    });
  }
}
