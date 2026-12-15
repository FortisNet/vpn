import 'package:fortis_vpn/traffic_chart.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('uses elapsed time and skips invalid or discontinuous samples', () {
    final h = TrafficHistory();
    h.update(['0', '100', '100']);
    h.update(['2000000000', '2000100', '1000100']);
    expect(h.samples.single.down, 8000000);
    expect(h.samples.single.up, 4000000);
    h.update(['4000000000', '0', '0']);
    expect(h.samples, isEmpty);
    h.update(['5000000000', '0', '0']);
    expect(h.samples.single.down, 0);
    h.update(['25000000000', '100', '100']);
    expect(h.samples, isEmpty);
    h.update(['26000000000', '200', '200']);
    h.update(['broken', '200', '200']);
    expect(h.samples, isEmpty);
  });
  test('history is bounded to a minute', () {
    final h = TrafficHistory();
    for (int i = 0; i < 120; i++) {
      h.update(['${i * 1000000000}', '$i', '$i']);
    }
    expect(h.samples.length, 61);
  });
}
