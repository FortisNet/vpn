import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';

import 'package:fortis_vpn/Service/node_load.dart';

void main() {
  const nodes = DirectorySnapshot('1.1.1.1', [
    RegisteredNode(
      'de-a',
      'Frankfurt, DE',
      '1.1.1.1',
      0,
      true,
      false,
      1,
      false,
      5,
      1,
      false,
      0,
      3,
      false,
      (latitude: 50.11, longitude: 8.68),
    ),
    RegisteredNode(
      'sg-a',
      'Singapore, SG',
      '8.8.8.8',
      0,
      true,
      false,
      1,
      false,
      2,
      1,
      false,
      0,
      0,
    ),
  ]);
  test('a new region needs fresh authorization and its own free capacity', () {
    const allowed = {'1.1.1.1'};
    final view = nodes.forBrowsing(allowed, regional: true);
    expect(directoryMarker(view.nodes.first)?.latitude, 50.11);
    expect(view.nodes.first.needsBinding, isFalse);
    expect(view.nodes.last.needsBinding, isTrue);
    expect(view.nodes.last.vpnReady, isTrue);
    expect(view.authorized(allowed).nodes.length, 1);
    expect(
      view.forAccess(free: true, reconnect: true).nodes.last.vpnReady,
      isFalse,
    );
    expect(nodes.forBrowsing(allowed).nodes.last.vpnReady, isFalse);
    final cold = nodes.forBrowsing({}, regional: true);
    expect(cold.profileUnavailable, isTrue);
    expect(cold.nodes.every((n) => n.needsBinding), isTrue);
    expect(leastBusy(cold.nodes)?.ip, '1.1.1.1');
    expect(cold.authorized({}).nodes, isEmpty);
    final scoped = mergeScope(
      view.nodes,
      DirectorySnapshot(view.clientIp, [view.nodes.first]),
      country: view.nodes.first.country,
    );
    expect(scoped.nodes.last.saved, isTrue);
    expect(leastBusy(scoped.nodes, view.nodes.last.country), isNull);
  });
}
