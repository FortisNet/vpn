import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/node_load.dart';

void main() {
  RegisteredNode node(
    String id,
    int? load, {
    int age = 0,
    bool ready = true,
    String place = 'London, UK',
  }) => RegisteredNode(id, place, '192.0.2.1', age, ready, false, load);
  test('country ranking excludes stale, foreign, missing and discovery-only readings', () {
    final nodes = [
      node('a', 0, age: 32),
      node('b', null),
      node('c', 2, ready: false),
      node('d', 4, place: 'Paris, FR'),
      node('e', 80),
      node('f', 67),
    ];
    expect(leastBusy(nodes, 'United Kingdom')?.id, 'f');
    expect(leastBusy(nodes.take(2), 'United Kingdom'), isNull);
    expect(leastBusy([node('a', null)], 'United Kingdom')?.id, 'a');
    expect(leastBusy([node('a', 1, age: 90)], 'United Kingdom'), isNull);
  });
  test(
    'prefer a stable gateway to a single low reading after sustained load',
    () {
      const busy = RegisteredNode(
        'a',
        'London, UK',
        '192.0.2.3',
        1,
        true,
        false,
        35,
        true,
      );
      expect(leastBusy([busy, node('b', 42)], 'United Kingdom')?.id, 'b');
      expect(leastBusy([busy], 'United Kingdom'), busy);
      expect(busy.loadLabel, contains('Busy'));
    },
  );
  test('equal readings prefer newest then stable identifier', () {
    final nodes = [node('b', 0), node('a', 0), node('c', 0, age: 5)];
    expect(leastBusy(nodes, 'United Kingdom')?.id, 'a');
    expect(countryLoad(nodes), 'Avg CPU 0%');
  });
  test('weighted cost ranks only authorized fresh peers', () {
    const raw =
        '{"clientIp":"192.0.2.1","version":1,"serverTime":100,"nodes":[{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-2","ipv4":"192.0.2.2","cpuPercent":10,"gatewayCost":5300},{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-3","ipv4":"192.0.2.3","cpuPercent":45,"gatewayCost":2600},{"location":"London, UK","vpnReady":true,"lastSeen":100,"availableSlots":10,"id":"lon-4","ipv4":"192.0.2.4","cpuPercent":1,"gatewayCost":200}]}';
    final snapshot = DirectorySnapshot.parse(raw, now: 100);
    final nodes = snapshot.forBrowsing({'192.0.2.2', '192.0.2.3'}).nodes;
    expect(leastBusy(nodes, 'United Kingdom')?.ip, '192.0.2.3');
    expect(
      () => DirectorySnapshot.parse(raw.replaceFirst('5300', '10001')),
      throwsFormatException,
    );
    expect(
      leastBusy([
        const RegisteredNode(
          'old',
          'London, UK',
          '192.0.2.2',
          20,
          true,
          false,
          1,
          false,
          32,
          0,
        ),
      ], 'United Kingdom'),
      isNull,
    );
  });
  test('capacity matters on an older directory', () {
    const nodes = [
      RegisteredNode(
        'aa',
        'London, UK',
        '192.0.2.2',
        0,
        true,
        false,
        10,
        false,
        1,
      ),
      RegisteredNode(
        'bb',
        'London, UK',
        '192.0.2.3',
        0,
        true,
        false,
        20,
        false,
        28,
      ),
    ];
    expect(leastBusy(nodes, 'United Kingdom')?.id, 'bb');
  });
}
