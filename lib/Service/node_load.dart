import 'vpn_service.dart';
import 'directory.dart';
import 'preview_vpn_service.dart';

extension NodeLoad on RegisteredNode {
  String get country {
    final parts = location.split(',');
    final region = parts.last.trim();
    for (final p in previewLocations) {
      if (p.countryCode.toLowerCase() == region.toLowerCase() ||
          p.country.toLowerCase() == region.toLowerCase() ||
          (region == 'UK' && p.countryCode == 'GB') ||
          (parts.length == 1 && p.city.toLowerCase() == region.toLowerCase())) {
        return p.country;
      }
    }
    return parts.length > 1 ? region : 'Other locations';
  }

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
  return groups;
}

bool _measured(RegisteredNode n) =>
    n.vpnReady && n.age < 30 && n.cpuPercent != null;
String countryLoad(List<RegisteredNode> nodes) {
  final ready = nodes.where((n) => n.vpnReady && n.age < 90);
  final measured = ready.where(_measured);
  if (measured.isEmpty) return 'CPU unavailable';
  final avg =
      measured.fold<int>(0, (sum, n) => sum + n.cpuPercent!) / measured.length;
  final coverage = measured.length == ready.length
      ? ''
      : ' · ${measured.length}/${ready.length}';
  return 'Avg CPU ${avg.round()}%$coverage';
}

RegisteredNode? leastBusy(Iterable<RegisteredNode> nodes, String country) {
  final ready = nodes
      .where((n) => n.country == country && n.vpnReady && n.age < 90)
      .toList();
  // A sole endpoint needs no load comparison. Unknown is never treated as zero.
  if (ready.length == 1) return ready.single;
  final candidates = ready.where(_measured).toList()
    ..sort((a, b) {
      if (a.sustainedLoad != b.sustainedLoad) return a.sustainedLoad ? 1 : -1;
      final cpu = a.cpuPercent!.compareTo(b.cpuPercent!);
      if (cpu != 0) return cpu;
      final age = a.age.compareTo(b.age);
      return age != 0 ? age : a.id.compareTo(b.id);
    });
  return candidates.firstOrNull;
}

VpnNode? directoryMarker(RegisteredNode s) {
  final city = s.location.split(',').first.trim().toLowerCase();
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
