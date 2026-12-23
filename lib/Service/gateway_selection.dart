import 'directory.dart';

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
