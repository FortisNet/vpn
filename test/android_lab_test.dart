import 'dart:ui' show AppLifecycleState;
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/android_lab.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'mobile_lifecycle.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiswire/android');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  String status = 'down';
  String scope = 'app';
  setUp(() {
    status = 'down';
    scope = 'app';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return scope;
      if (call.method == 'connect') status = 'permission';
      if (call.method == 'disconnect') status = 'down';
      return status;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('Android traffic and process samples share a status poll', (
    tester,
  ) async {
    status = 'active/1/aes128/1/10/20/metrics/1000000000/100000/10485760';
    await tester.pumpWidget(AndroidLab(probe: () async => true));
    await tester.pumpAndSettle();
    expect(find.text('Memory  10.0 MiB'), findsOneWidget);
    status =
        'active/1/aes128/2/40/60/q:31:12/metrics/2000000000/120000/11534336';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
    expect(find.text('CPU  2.0%'), findsOneWidget);
    expect(find.text('Memory  11.0 MiB'), findsOneWidget);
    expect(find.text('3.1%'), findsOneWidget);
    expect(find.text('12 ms'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsOneWidget);
  });

  testWidgets('traffic rebuilds only the panel until quality changes', (
    tester,
  ) async {
    ServerAtlas directory() =>
        tester.widget<ServerAtlas>(find.byType(ServerAtlas));
    status = 'active/1/aes128/1/10/20/q:0:4/metrics/1000000000/100000/10485760';
    await tester.pumpWidget(AndroidLab(probe: () async => true));
    await tester.pumpAndSettle();
    final original = directory();
    status = 'active/1/aes128/2/30/40/q:0:9/metrics/2000000000/120000/11534336';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
    expect(find.text('Memory  11.0 MiB'), findsOneWidget);
    expect(directory(), same(original));
    status =
        'active/1/aes128/3/60/70/q:80:90/metrics/3000000000/140000/11534336';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
    expect(directory().phone?.degraded, isTrue);
    status = 'active/1/aes128/4/80/90/q:0:4/metrics/4000000000/160000/11534336';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();
    expect(directory().phone?.degraded, isFalse);
  });

  testWidgets('account enrollment invalidates the cached native scope', (
    tester,
  ) async {
    await tester.pumpWidget(const AndroidLab());
    await tester.pumpAndSettle();
    expect(find.text('Android  ·  App-only test'), findsOneWidget);
    scope = 'managed';
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('profileChanged'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('Android  ·  Managed device'), findsOneWidget);
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets(
    'managed idle status waits for events and reconciles after a minute',
    (tester) async {
      var polls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'scope') return 'managed';
        if (call.method == 'status') polls++;
        return 'down';
      });
      await tester.pumpWidget(const AndroidLab());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 58));
      expect(polls, 1);
      await tester.pump(const Duration(seconds: 4));
      expect(polls, 2);
    },
  );
  Future<void> nativeChange(WidgetTester tester) async {
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('statusChanged'),
      ),
      (_) {},
    );
    await tester.pump();
  }

  testWidgets(
    'Android resume retains the trend but splits a replaced tunnel at the same IP',
    (t) async {
      const first = '63fdf35a-d70a-44a1-b54f-1dfd899d34a0';
      const second = '63fdf35a-d70a-44a1-b54f-1dfd899d34a1';
      String sample(int time, String id) =>
          'active/1/aes128/$time/10/${time * 100}/192.0.2.1/q:0:2/metrics/${time * 1000000000}/1000/10485760/session:$id';
      status = sample(1, first);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'scope' => 'managed',
          'status' => status,
          _ => null,
        },
      );
      await t.pumpWidget(const AndroidLab());
      await t.pumpAndSettle();
      status = sample(2, first);
      await nativeChange(t);
      await t.pumpAndSettle();
      final history = t
          .widget<AppStatsFooter>(find.byType(AppStatsFooter))
          .history!;
      expect(history.chartSampleCount, 1);
      backgroundApp(t);
      await t.pump();
      status = sample(100, first);
      foregroundApp(t);
      await t.pumpAndSettle();
      expect(history.chartSampleCount, 1);
      expect(history.samples, isEmpty);
      expect(history.downloaded, 10000);
      status = sample(101, second);
      await nativeChange(t);
      await t.pumpAndSettle();
      expect(history.chartSampleCount, 0);
    },
  );

  testWidgets('quiet charts wake for traffic and route events', (tester) async {
    var polls = 0;
    status = 'active/1/aes128/1/10/20';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return 'managed';
      if (call.method == 'status') polls++;
      return status;
    });
    await tester.pumpWidget(const AndroidLab());
    await tester.pumpAndSettle();
    status = 'active/1/aes128/3/10/20';
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 8));
    expect(polls, 2);
    status = 'active/1/aes128/11/20/1024';
    await nativeChange(tester);
    expect(polls, 3);
    expect(find.text('1.0 KiB'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(polls, 4);
    status = 'blocked';
    await nativeChange(tester);
    expect(find.textContaining('VPN traffic paused'), findsWidgets);
    status = 'down';
    await nativeChange(tester);
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets('degraded quiet link keeps rapid quality checks', (tester) async {
    var polls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return 'managed';
      polls++;
      return 'active/1/aes128/$polls/10/20/q:80:90/metrics/${polls * 2000000000}/100000/10485760';
    });
    await tester.pumpWidget(const AndroidLab());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(polls, 3);
  });

  testWidgets('status bursts coalesce and background events wait for resume', (
    tester,
  ) async {
    final slow = Completer<String>();
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return 'managed';
      if (call.method != 'status') return null;
      reads++;
      if (reads == 2) return slow.future;
      return status;
    });
    await tester.pumpWidget(const AndroidLab());
    await tester.pumpAndSettle();
    // Trigger the reconciliation timer and hold its response.
    await tester.pump(const Duration(minutes: 1));
    expect(reads, 2);
    await nativeChange(tester);
    await nativeChange(tester);
    status = 'blocked';
    slow.complete('opening');
    await tester.pumpAndSettle();
    expect(reads, 3);
    expect(find.textContaining('VPN traffic paused'), findsWidgets);
    backgroundApp(tester);
    status = 'down';
    await nativeChange(tester);
    await tester.pump(const Duration(minutes: 2));
    expect(reads, 3);
    foregroundApp(tester);
    await tester.pumpAndSettle();
    expect(reads, 4);
    expect(find.text('Disconnected'), findsOneWidget);
  });

  testWidgets(
    'Android enrolls only on request and separates enrollment from connection',
    (tester) async {
      final actions = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'scope') return scope;
        if (call.method == 'status') return status;
        actions.add(call.method);
        if (call.method == 'revocationID') return '2 ${'af' * 32}';
        if (call.method == 'enroll') {
          expect(call.arguments, 'app invite');
          scope = 'managed';
          return 'ok';
        }
        return 'failed';
      });
      await tester.pumpWidget(const AndroidLab());
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Manual device setup'));
      await tester.tap(find.text('Manual device setup'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'App invitation'), 'app invite');
      await tester.ensureVisible(find.text('Enroll this device'));
      await tester.tap(find.text('Enroll this device'));
      await tester.pumpAndSettle();
      expect(actions, ['enroll']);
      expect(find.text('Android  ·  Managed device'), findsOneWidget);
      expect(find.text('Forget this device'), findsOneWidget);
      final show = find.text('Show device ID for revocation');
      await tester.ensureVisible(show);
      await tester.tap(show);
      await tester.pumpAndSettle();
      expect(find.textContaining('Slot 2.'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(find.textContaining('Slot 2.'), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Connect'), findsOneWidget);
    },
  );

  testWidgets(
    'release without a profile offers enrollment and no test connection',
    (tester) async {
      scope = 'unconfigured';
      await tester.pumpWidget(const AndroidLab());
      await tester.pumpAndSettle();
      expect(find.text('Manual device setup'), findsOneWidget);
      expect(find.text('Connect'), findsNothing);
      expect(find.textContaining('App-only'), findsNothing);
      expect(find.text('No device profile'), findsOneWidget);
    },
  );

  testWidgets('dual profile describes IPv6 as isolated', (tester) async {
    scope = 'dual';
    await tester.pumpWidget(const AndroidLab());
    await tester.pumpAndSettle();
    expect(
      find.textContaining('IPv6 is limited to the isolated test server'),
      findsOneWidget,
    );
    expect(find.textContaining('Public IPv4 TCP and UDP'), findsOneWidget);
    expect(find.text('Android  ·  Full emulator'), findsOneWidget);
  });

  testWidgets('public transport accurately labels emulator scope', (
    tester,
  ) async {
    scope = 'public';
    await tester.pumpWidget(const AndroidLab());
    await tester.pumpAndSettle();
    expect(find.textContaining('Public IPv4 TCP and UDP'), findsOneWidget);
    expect(find.textContaining('Only DNS'), findsNothing);
  });

  testWidgets(
    'consent and native readiness alone never report verified HTTPS',
    (tester) async {
      var probes = 0;
      await tester.pumpWidget(
        AndroidLab(
          probe: () async {
            probes++;
            return false;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('Waiting for Android permission'), findsOneWidget);
      expect(find.text('Waiting for permission'), findsOneWidget);
      status = 'denied';
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump();
      expect(find.text('VPN permission denied'), findsOneWidget);
      expect(find.text('Waiting for permission'), findsNothing);
      expect(probes, 0);
      status = 'active';
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump();
      expect(probes, 1);
      expect(find.text('Tunnel open · HTTPS failed'), findsOneWidget);
    },
  );

  testWidgets(
    'peer loss invalidates a late HTTP result until explicit disconnect',
    (tester) async {
      final result = Completer<bool>();
      status = 'active';
      await tester.pumpWidget(AndroidLab(probe: () => result.future));
      await tester.pump();
      expect(find.text('Checking example.com…'), findsOneWidget);
      status = 'blocked';
      await tester.pump(const Duration(milliseconds: 550));
      result.complete(true);
      await tester.pump();
      expect(find.text('Gateway lost · VPN traffic paused'), findsOneWidget);
      expect(find.text('HTTPS verified'), findsNothing);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(find.text('Disconnected'), findsOneWidget);
    },
  );

  for (final entry in const {
    'accessRejected': 'Access denied · VPN traffic paused',
    'invalidCredentials': 'Verification failed · VPN traffic paused',
    'networkRetry': 'Service unreachable · Retrying · VPN traffic paused',
  }.entries) {
    testWidgets('keeps disconnect available for ${entry.key}', (tester) async {
      status = entry.key;
      await tester.pumpWidget(AndroidLab(probe: () async => true));
      await tester.pump();
      expect(find.text(entry.value), findsOneWidget);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(find.text('Disconnected'), findsOneWidget);
    });
  }

  testWidgets('full emulator must recheck HTTPS after a reconnect', (
    tester,
  ) async {
    var probes = 0;
    status = 'active';
    scope = 'device';
    await tester.pumpWidget(AndroidLab(probe: () async => ++probes == 1));
    await tester.pumpAndSettle();
    expect(find.text('Android  ·  Full emulator'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsOneWidget);
    status = 'reconnecting';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump();
    expect(find.text('Reconnecting · VPN traffic paused'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsNothing);
    status = 'active';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump();
    expect(probes, 2);
    expect(find.text('Tunnel open · HTTPS failed'), findsOneWidget);
  });

  testWidgets('a missed reconnect cannot reuse an earlier HTTPS result', (
    tester,
  ) async {
    var probes = 0;
    status = 'active/7';
    await tester.pumpWidget(AndroidLab(probe: () async => ++probes == 1));
    await tester.pumpAndSettle();
    expect(find.text('HTTPS verified'), findsOneWidget);
    status = 'active/8';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump();
    expect(find.text('HTTPS verified'), findsNothing);
    expect(probes, 2);
  });

  testWidgets('gateway AEGIS requires an independent HTTPS check', (
    tester,
  ) async {
    status = 'active/1/gatewayAegis128l';
    await tester.pumpWidget(AndroidLab(probe: () async => false));
    await tester.pumpAndSettle();
    expect(find.text('AEGIS-128L'), findsOneWidget);
    expect(find.text('Retry HTTPS check'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsNothing);
  });

  testWidgets('lab AEGIS status still requires an independent HTTPS check', (
    tester,
  ) async {
    status = 'active/1/aegis128l';
    await tester.pumpWidget(AndroidLab(probe: () async => false));
    await tester.pumpAndSettle();
    expect(find.text('AEGIS-128L · Lab'), findsOneWidget);
    expect(find.text('Retry HTTPS check'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsNothing);
  });

  testWidgets('retrying HTTPS preserves the authenticated association', (
    tester,
  ) async {
    var probes = 0;
    status = 'active/1';
    await tester.pumpWidget(AndroidLab(probe: () async => ++probes == 2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry HTTPS check'));
    await tester.pumpAndSettle();
    expect(probes, 2);
    expect(status, 'active/1');
    expect(find.text('Retry HTTPS check'), findsNothing);
    expect(find.text('HTTPS verified'), findsOneWidget);
  });

  testWidgets('background pauses polling and resume requires fresh proof', (
    tester,
  ) async {
    var polls = 0;
    var checks = 0;
    status = 'active/1/aes128';
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return scope;
      polls++;
      return status;
    });
    await tester.pumpWidget(AndroidLab(probe: () async => ++checks == 1));
    await tester.pumpAndSettle();
    expect(find.text('AES-128-GCM'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsOneWidget);
    backgroundApp(tester);
    final baseline = polls;
    status = 'active/2/chacha';
    await tester.pump(const Duration(seconds: 20));
    expect(polls, baseline);
    foregroundApp(tester);
    await tester.pumpAndSettle();
    expect(find.text('ChaCha20-Poly1305'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsNothing);
    expect(checks, 2);
  });

  testWidgets('pending status cannot swallow disconnect', (tester) async {
    status = 'active/1/aes128';
    await tester.pumpWidget(AndroidLab(probe: () async => true));
    await tester.pumpAndSettle();
    final slow = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'disconnect') return status = 'down';
      if (status == 'down') return status;
      return slow.future;
    });
    await tester.pump(const Duration(milliseconds: 550));
    await tester.tap(find.text('Disconnect'));
    slow.complete(status);
    await tester.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsNothing);
  });

  testWidgets('unknown suite invalidates the previous proof', (tester) async {
    status = 'active/1/chacha';
    await tester.pumpWidget(AndroidLab(probe: () async => true));
    await tester.pumpAndSettle();
    status = 'active/2/unknown';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump();
    expect(find.text('VPN status unavailable'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsNothing);
    expect(find.text('ChaCha20-Poly1305'), findsNothing);
  });

  testWidgets('disconnect survives a stalled status and suspension', (
    tester,
  ) async {
    status = 'active/3/chacha';
    await tester.pumpWidget(AndroidLab(probe: () async => true));
    await tester.pumpAndSettle();
    final slow = Completer<String>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'disconnect') return status = 'down';
      if (status == 'down') return status;
      return slow.future;
    });
    await tester.pump(const Duration(milliseconds: 550));
    await tester.tap(find.text('Disconnect'));
    backgroundApp(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(status, 'down');
    slow.complete('active/3/chacha');
    foregroundApp(tester);
    await tester.pumpAndSettle();
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('HTTPS verified'), findsNothing);
  });

  testWidgets('missing profile instructions persist until retry', (
    tester,
  ) async {
    var provisioned = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'scope') return scope;
      if (call.method == 'connect') {
        if (!provisioned) throw PlatformException(code: 'missing_profile');
        status = 'opening';
      }
      return status;
    });
    await tester.pumpWidget(const AndroidLab());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Start the staging launcher first'), findsOneWidget);
    provisioned = true;
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('Authenticating gateway…'), findsOneWidget);
    expect(find.text('FortisWire handshake'), findsOneWidget);
  });

  testWidgets('usage updates without repeated probes and resets on renewal', (
    tester,
  ) async {
    status = 'active/10/aes128/59/1024/1048576';
    var probes = 0;
    await tester.pumpWidget(AndroidLab(probe: () async => ++probes == 1));
    await tester.pumpAndSettle();
    expect(find.text('1.0 MiB'), findsOneWidget);
    expect(find.text('1.0 KiB'), findsOneWidget);
    status = 'active/10/aes128/60/2048/1048576';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump();
    expect(find.text('1:00'), findsOneWidget);
    expect(find.text('2.0 KiB'), findsOneWidget);
    expect(probes, 1);
    status = 'active/11/chacha/0/0/0';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump();
    expect(probes, 2);
    expect(find.text('HTTPS verified'), findsNothing);
    expect(find.text('0 B'), findsNWidgets(2));
    status = 'active/11/chacha/1/-1/0';
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump();
    expect(find.text('VPN status unavailable'), findsOneWidget);
    expect(find.text('Downloaded'), findsNothing);
  });
}
