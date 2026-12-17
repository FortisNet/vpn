import 'package:fortis_vpn/traffic_chart.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'quality is independent of resource readings and never survives a reset',
    () {
      final h = TrafficHistory();
      h.update([
        '0',
        '0',
        '0',
        '100',
        '1048576',
        'q:31:14',
      ], singleProcess: true);
      expect(h.packetLoss, '3.1%');
      expect(h.jitter, '14 ms');
      expect(h.appMemory, '1.0 MiB');
      h.update([
        '1000000000',
        '500',
        '400',
        '100',
        '1048576',
        '100',
        '1048576',
        'q:0:0',
      ]);
      expect(h.packetLoss, '0.0%');
      expect(h.jitter, '0 ms');
      expect(h.appMemory, '2.0 MiB');
      h.update(['2000000000', '500', '400', 'q:1001:-1']);
      expect(h.packetLoss, '—');
      expect(h.jitter, '—');
      h.update(['3000000000', '500', '400', 'q:21:5']);
      h.clear();
      expect(h.jitter, '—');
      expect(h.packetLoss, '—');
    },
  );

  test('Apple CPU is summed across app and provider, resets on a gap', () {
    final h = TrafficHistory();
    h.update(['0', '0', '0', '120', '1048576', '400', '2097152']);
    expect(h.appCpu, '—');
    expect(h.appMemory, '3.0 MiB');
    h.update([
      '1000000000',
      '500',
      '100',
      '250120',
      '1048576',
      '1000400',
      '2097152',
    ]);
    expect(h.appCpu, '125.0%');
    h.update([
      '21000000000',
      '510',
      '200',
      '300120',
      '1048576',
      '1100400',
      '2097152',
    ]);
    expect(h.appCpu, '—');
    h.update(['22000000000', '520', '220', '10', '1048576']);
    expect(h.appMemory, '—');
    expect(h.samples.single.down, 80);
  });
  test('single process RSS and CPU do not go negative after restart', () {
    final h = TrafficHistory();
    void sample(String time, String cpu) =>
        h.update([time, '0', '0', cpu, '5242880'], singleProcess: true);
    sample('0', '1000');
    sample('2000000000', '101000');
    expect(h.appCpu, '5.0%');
    sample('2000000000', '101000');
    expect(h.samples, hasLength(1));
    expect(h.appCpu, '5.0%');
    expect(h.appMemory, '5.0 MiB');
    sample('4000000000', '1');
    expect(h.appCpu, '—');
    h.clear();
    expect(h.appMemory, '—');
  });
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
