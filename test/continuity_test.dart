import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/node_load.dart';

void main() {
  test('health lease expires before ordinary registration', () {
    const raw =
        '{"version":1,"serverTime":100,"clientIp":"192.0.2.1","nodes":['
        '{"id":"aa","location":"London","ipv4":"192.0.2.2","lastSeen":80,"availableSlots":1,"vpnReady":true}]}';
    final node = DirectorySnapshot.parse(raw, now: 100).nodes.single;
    expect(node.vpnReady, isFalse);
    expect(node.lifetime, 20);
  });
  test('full gateway remains available for a reserved device only', () {
    const full = RegisteredNode(
      'aa',
      'London, UK',
      '192.0.2.1',
      0,
      true,
      false,
      1,
      false,
      0,
    );
    const directory = DirectorySnapshot('192.0.2.9', [full]);
    expect(directory.authorized(null).nodes, isEmpty);
    expect(directory.authorized({full.ip}).nodes, [full]);
  });
  const a = RegisteredNode('aa', 'London, UK', '192.0.2.1', 1, true, false, 78);
  const b = RegisteredNode('bb', 'London, UK', '192.0.2.2', 1, true, false, 1);
  const listed = DirectorySnapshot('192.0.2.1', [a, b]);
  test('profile restricts country and exact choices before ranking', () {
    final peers = listed.authorized({a.ip}).nodes;
    expect(peers, [a]);
    expect(leastBusy(peers, 'United Kingdom'), a);
    expect(listed.authorized({}).nodes, isEmpty);
  });
  test(
    'exit requires expected address and fresh successful HTTPS evidence',
    () async {
      expect(
        await verifyExit(a.ip, read: () async => listed),
        ExitEvidence.matched,
      );
      expect(
        await verifyExit(b.ip, read: () async => listed),
        ExitEvidence.mismatch,
      );
      expect(
        await verifyExit(null, read: () async => listed),
        ExitEvidence.unavailable,
      );
      expect(
        await verifyExit(a.ip, read: () async => throw StateError('offline')),
        ExitEvidence.unavailable,
      );
      const raw =
          '{"version":1,"serverTime":100,"clientIp":"192.0.2.1","nodes":[]}';
      expect(
        () => DirectorySnapshot.parse(raw, now: 131),
        throwsFormatException,
      );
      expect(
        () => DirectorySnapshot.parse(raw, now: 94),
        throwsFormatException,
      );
      expect(DirectorySnapshot.parse(raw, now: 100).clientIp, a.ip);
    },
  );
}
