// Independent audit cases. Synthetic counters and identifiers only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/client_history.dart';
import 'package:fortis_vpn/Service/resource_history.dart';
import 'package:fortis_vpn/traffic_chart.dart';

const sessionA = '11111111-2222-4333-8444-555555555555';
const sessionB = '66666666-7777-4888-9999-aaaaaaaaaaaa';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File file;
  late bool enabled;
  late DateTime now;
  late ClientHistory store;
  ClientHistory open({Future<bool> Function()? read}) => ClientHistory(
    file: () async => file,
    clock: () => now,
    readEnabled: read ?? () async => enabled,
    writeEnabled: (v) async {
      enabled = v;
    },
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vpn-audit-');
    file = File('${dir.path}/cache');
    now = DateTime.utc(2026, 12, 20, 10, 1);
    enabled = true;
    store = open();
    await store.start();
  });
  tearDown(() async {
    store.dispose();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  void Function(int, int, {String? id, int cpu}) feeder(TrafficHistory h) =>
      (int t, int bytes, {String? id = sessionA, int cpu = 0}) => h.update(
        ['${t * 1000000000}', '$bytes', '$bytes', '${t * 100000 + cpu}', '300'],
        session: id,
        singleProcess: true,
      );

  int measured() => store.entries.fold(0, (a, b) => a + b.down);
  int observedMs() => store.entries.fold(0, (a, b) => a + b.milliseconds);
  int recovered() => store.recoveredSince(0).down;

  test('A1 reference sequence 10,110,pause,910,910,920 in one process', () {
    final chart = TrafficHistory(recorder: store);
    final sample = feeder(chart);
    sample(1, 10);
    sample(2, 110);
    now = now.add(const Duration(minutes: 10));
    sample(602, 910);
    expect(chart.samples, isEmpty, reason: 'no rate across the pause');
    expect(chart.cpuPercent, isNull);
    sample(602, 910);
    sample(603, 910); // later tick, same counters
    now = now.add(const Duration(seconds: 2));
    sample(604, 920);
    expect(measured(), 110);
    expect(recovered(), 800);
    expect(observedMs(), 3000);
    final peak = chart.samples.fold<double>(
      0,
      (a, r) => a > r.down ? a : r.down,
    );
    expect(peak, lessThanOrEqualTo(80.0), reason: 'no spike: 10 B in 1 s');
  });

  for (final pause in const [
    Duration(seconds: 3),
    Duration(seconds: 16),
    Duration(minutes: 10),
    Duration(minutes: 15),
    Duration(hours: 2, minutes: 5),
  ]) {
    test('A2 pause of $pause keeps the byte total exact', () {
      final chart = TrafficHistory(recorder: store);
      final sample = feeder(chart);
      sample(1, 10);
      sample(2, 110);
      now = now.add(pause);
      final t = 2 + pause.inSeconds;
      sample(t, 910);
      now = now.add(const Duration(seconds: 1));
      sample(t + 1, 920);
      expect(measured() + recovered(), 910, reason: 'pause $pause');
      if (pause.inSeconds > 15) {
        expect(recovered(), 800);
        expect(observedMs(), 2000);
      } else {
        expect(recovered(), 0);
      }
    });
  }

  test('A3 process recreation with a flushed checkpoint', () async {
    var chart = TrafficHistory(recorder: store);
    var sample = feeder(chart);
    sample(1, 10);
    sample(2, 110);
    store.didChangeAppLifecycleState(AppLifecycleState.paused);
    await store.flush();
    final text = await file.readAsString();
    expect(text.contains(sessionA), isFalse, reason: 'raw UUID not stored');
    expect(RegExp(r'\d+\.\d+\.\d+\.\d+').hasMatch(text), isFalse);
    store.dispose();
    now = now.add(const Duration(minutes: 10));
    store = open();
    await store.start();
    chart = TrafficHistory(recorder: store);
    sample = feeder(chart);
    sample(602, 910);
    sample(602, 910);
    now = now.add(const Duration(seconds: 1));
    sample(603, 920);
    expect(measured(), 110);
    expect(recovered(), 800);
    expect(chart.chartSampleCount, 1);
    expect(observedMs(), 2000);
  });

  test(
    'Initial checkpoint survives UI loss without a lifecycle callback',
    () async {
      final sample = feeder(TrafficHistory(recorder: store));
      sample(1, 10);
      sample(2, 110);
      // Wait for the actual automatic write. Calling flush here would hide
      // a broken timer, and the regular one-minute timer must not be needed.
      for (var i = 0; i < 50 && !await file.exists(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(await file.exists(), isTrue);
      store.dispose();
      now = now.add(const Duration(minutes: 10));
      store = open();
      await store.start();
      feeder(TrafficHistory(recorder: store))(602, 910);
      expect(measured(), 100);
      expect(recovered(), 800);
    },
  );

  test('A4 process killed before any flush: gap is unrecoverable, nothing invented', () async {
    var chart = TrafficHistory(recorder: store);
    var sample = feeder(chart);
    sample(1, 10);
    sample(2, 110);
    // No lifecycle event and no flush timer: the process dies here.
    store.dispose();
    now = now.add(const Duration(minutes: 10));
    store = open();
    await store.start();
    chart = TrafficHistory(recorder: store);
    sample = feeder(chart);
    sample(602, 910);
    now = now.add(const Duration(seconds: 1));
    sample(603, 920);
    expect(measured(), 10);
    expect(recovered(), 0);
  });

  test('A5 samples arriving before the cache has loaded', () async {
    var chart = TrafficHistory(recorder: store);
    var sample = feeder(chart);
    sample(1, 10);
    sample(2, 110);
    await store.flush();
    store.dispose();
    now = now.add(const Duration(minutes: 10));
    store = open();
    chart = TrafficHistory(recorder: store);
    sample = feeder(chart);
    final loading = store.start();
    sample(602, 910); // not ready
    await loading;
    now = now.add(const Duration(seconds: 1));
    sample(603, 920);
    now = now.add(const Duration(seconds: 1));
    sample(604, 930);
    expect(measured() + recovered(), 920);
  });

  test(
    'A6 decreasing counters, older ticks and a new tunnel never add bytes',
    () {
      final chart = TrafficHistory(recorder: store);
      final sample = feeder(chart);
      sample(1, 10);
      sample(2, 110);
      sample(2, 500); // same tick, different counters
      sample(1, 700); // older tick
      expect(measured(), 100);
      now = now.add(const Duration(minutes: 1));
      sample(62, 50); // counters fell within one lifetime
      expect(recovered(), 0);
      now = now.add(const Duration(minutes: 1));
      sample(5, 5000, id: sessionB); // new tunnel, same gateway
      expect(recovered(), 0);
      expect(measured(), 100);
      now = now.add(const Duration(seconds: 1));
      sample(6, 5010, id: sessionB);
      expect(measured(), 110);
    },
  );

  test('A7 wall clock moved back during a pause', () {
    final chart = TrafficHistory(recorder: store);
    final sample = feeder(chart);
    sample(1, 10);
    sample(2, 110);
    now = now.subtract(const Duration(hours: 1));
    sample(602, 910);
    expect(measured() + recovered(), lessThanOrEqualTo(900));
  });

  test('A8 wall clock moved forward one hour with no real pause', () {
    final chart = TrafficHistory(recorder: store);
    final sample = feeder(chart);
    sample(1, 10);
    sample(2, 110);
    now = now.add(const Duration(hours: 1));
    sample(3, 120);
    expect(measured() + recovered(), 110);
  });

  test('A9 a checkpoint older than seven days cannot bridge', () async {
    var chart = TrafficHistory(recorder: store);
    var sample = feeder(chart);
    sample(1, 10);
    sample(2, 110);
    await store.flush();
    store.dispose();
    now = now.add(const Duration(days: 7, minutes: 1));
    store = open();
    await store.start();
    chart = TrafficHistory(recorder: store);
    sample = feeder(chart);
    sample(700000, 910);
    expect(recovered(), 0);
    expect(store.entries, isEmpty);
  });

  test('A10 recovered bytes and the selected range', () {
    final chart = TrafficHistory(recorder: store);
    final sample = feeder(chart);
    sample(1, 10);
    sample(2, 110);
    final before = now.millisecondsSinceEpoch;
    now = now.add(const Duration(hours: 2, minutes: 5));
    sample(7502, 910);
    final twoHours = now.millisecondsSinceEpoch - 120 * 60000;
    expect(store.recoveredSince(before).down, 800);
    expect(store.recoveredSince(twoHours).down, 0);
  });

  test('A11 two gaps in one quarter hour retain separate starts', () async {
    final chart = TrafficHistory(recorder: store);
    final sample = feeder(chart);
    now = DateTime.utc(2026, 12, 20, 10, 14);
    sample(1, 10);
    sample(2, 110);
    now = now.add(const Duration(minutes: 2)); // 10:16
    sample(122, 210);
    final afterFirst = now.millisecondsSinceEpoch + 1;
    now = now.add(const Duration(seconds: 1));
    sample(123, 220);
    now = now.add(const Duration(minutes: 5)); // 10:21
    sample(423, 1220);
    expect(store.recoveredSince(0).down, 1100);
    expect(store.recoveredSince(afterFirst).down, 1000);
    await store.flush();
    store.dispose();
    store = open();
    await store.start();
    expect(store.recoveredSince(afterFirst).down, 1000);
  });

  test('B1 version 1 cache migrates and version 2 round-trips', () async {
    store.dispose();
    final slot = now.millisecondsSinceEpoch ~/ ClientHistory.interval;
    await file.writeAsString(
      jsonEncode([
        [slot, 5, 6, 1000, 0, 0, 0, 0, 0, 0, 0],
      ]),
    );
    store = open();
    await store.start();
    expect(store.warning, isNull);
    expect(store.entries.single.down, 5);
    store.record(down: 1, up: 1, elapsedMs: 1000);
    await store.flush();
    final saved = jsonDecode(await file.readAsString());
    expect(saved['version'], 2);
  });

  for (final (name, body) in [
    ('truncated', '{"version":2,"buckets":[['),
    ('wrong version', '{"version":3,"buckets":[],"minutes":[]}'),
    (
      'negative',
      '{"version":2,"buckets":[[1,-1,0,0,0,0,0,0,0,0,0]],"minutes":[]}',
    ),
    (
      'bad checkpoint',
      '{"version":2,"buckets":[],"minutes":[],"checkpoint":["x",1,1,1,1]}',
    ),
    (
      'address in checkpoint',
      '{"version":2,"buckets":[],"minutes":[],"checkpoint":["198.51.100.7",1,1,1,1]}',
    ),
    ('map bucket', '{"version":2,"buckets":{},"minutes":[]}'),
    (
      'double',
      '{"version":2,"buckets":[[1,1.5,0,0,0,0,0,0,0,0,0]],"minutes":[]}',
    ),
    ('empty file', ''),
  ]) {
    test('B2 malformed cache ($name) resets without throwing', () async {
      store.dispose();
      await file.writeAsString(body);
      store = open();
      await store.start();
      expect(store.ready, isTrue);
      expect(store.entries, isEmpty);
      expect(store.recoveredSince(0), (down: 0, up: 0));
      expect(store.warning, 'Unreadable history was reset.');
    });
  }

  test(
    'B3 interrupted write leaves a partial file that is discarded',
    () async {
      store.record(down: 7, up: 7, elapsedMs: 1000);
      await store.flush();
      store.dispose();
      final partial = File('${file.path}.tmp');
      await partial.writeAsString('{"version":2,"buckets":[[');
      store = open();
      await store.start();
      expect(store.entries.single.down, 7);
      expect(await partial.exists(), isFalse);
    },
  );

  test('B4 failed writes keep data in memory and retry', () async {
    store.record(down: 7, up: 7, elapsedMs: 1000);
    final real = file;
    file = File('${dir.path}/missing/cache');
    await store.flush();
    expect(store.warning, 'Could not save local history.');
    file = real;
    await store.flush();
    expect(await real.exists(), isTrue, reason: 'retried once storage returns');
  });

  test(
    'B5 disabling during a write leaves no file; re-enable starts empty',
    () async {
      final chart = TrafficHistory(recorder: store);
      final sample = feeder(chart);
      sample(1, 10);
      sample(2, 110);
      final writing = store.flush();
      final off = store.setEnabled(false);
      sample(3, 210); // while saving
      await Future.wait([writing, off]);
      expect(await file.exists(), isFalse);
      expect(await File('${file.path}.tmp').exists(), isFalse);
      sample(4, 310); // disabled
      await store.setEnabled(true);
      now = now.add(const Duration(minutes: 1));
      sample(64, 5000);
      expect(
        recovered(),
        0,
        reason: 'bytes moved while disabled are not recovered',
      );
      now = now.add(const Duration(seconds: 1));
      sample(65, 5010);
      expect(measured(), 10);
    },
  );

  test('B6 seven-day and two-hour bounds', () async {
    final first = now;
    store.record(down: 42, up: 0, elapsedMs: 1000);
    now = now.add(const Duration(minutes: 121));
    final minute = now.millisecondsSinceEpoch ~/ 60000;
    expect(store.transferWindow(minute).whereType<MinuteTransfer>(), isEmpty);
    expect(store.transferWindow(minute).length, 120);
    expect(store.entries.single.down, 42);
    now = first.add(const Duration(days: 7));
    expect(store.entries, isEmpty);
    await store.flush();
  });

  test(
    'B7 flood of quarter-hour slots is capped at 672 and the file stays small',
    () async {
      for (var i = 0; i < 700; i++) {
        store.record(
          down: 1 << 40,
          up: 1 << 40,
          elapsedMs: 900000,
          cpu: 400,
          memory: 1 << 31,
        );
        now = now.add(const Duration(minutes: 15));
      }
      expect(store.entries.length, lessThanOrEqualTo(672));
      await store.flush();
      final size = await file.length();
      expect(size, lessThan(262144));
    },
  );

  test('C1 CPU and memory minute samples have no persistence path', () async {
    final resources = ResourceHistory(clock: () => now);
    final chart = TrafficHistory(
      recorder: store,
      onResources: resources.record,
    );
    final sample = feeder(chart);
    sample(1, 10);
    sample(2, 110, cpu: 50000);
    expect(resources.snapshot().points, isNotEmpty);
    await store.flush();
    final saved = jsonDecode(await file.readAsString()) as Map;
    expect(saved.keys.toSet(), {'version', 'buckets', 'minutes', 'checkpoint'});
    expect(Directory(dir.path).listSync().length, 1);
  });
}
