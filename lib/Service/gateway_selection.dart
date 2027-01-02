import 'directory.dart';
import 'node_load.dart';

/// Selection belongs to the verified tunnel. Browsing and ranking may suggest
/// a destination, but neither can supply evidence of a live connection.
RegisteredNode? connectedNode(
  Iterable<RegisteredNode> nodes, {
  required String? gateway,
  required bool verified,
}) {
  if (!verified || gateway == null) return null;
  return nodes.where((node) => node.ip == gateway).firstOrNull;
}

/// Re-resolve an explicit request after a refresh or an account prompt.
/// A recycled ID or an address moved to another location is a new target.
RegisteredNode? resolveTarget(
  Iterable<RegisteredNode> nodes,
  RegisteredNode requested,
) => nodes
    .where(
      (node) =>
          node.id == requested.id &&
          node.ip == requested.ip &&
          node.location == requested.location &&
          node.canRecheck,
    )
    .firstOrNull;

/// Recheck the public roster before asking the issuer for a credential.
/// A manual selection never falls back to another country or a recycled IP.
/// Only discovery can be retried, and only while the same tap is current.
Future<RegisteredNode?> resolveMobileTarget({
  required RegisteredNode? requested,
  required String? country,
  required bool Function() current,
  required Future<List<RegisteredNode>> Function() load,
  Duration retryDelay = const Duration(milliseconds: 1500),
}) async {
  for (var attempt = 0; attempt < 2; attempt++) {
    if (!current()) return null;
    final nodes = await load();
    if (!current()) return null;
    final candidate = requested == null
        ? leastBusy(nodes, country)
        : resolveTarget(nodes, requested);
    if (candidate != null &&
        candidate.vpnReady &&
        !candidate.saved &&
        candidate.age < candidate.lifetime &&
        (country == null || candidate.country == country)) {
      return candidate;
    }
    if (attempt == 0) await Future<void>.delayed(retryDelay);
  }
  return null;
}
