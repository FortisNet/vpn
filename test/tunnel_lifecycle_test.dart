import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/android_lab.dart';
import 'package:fortis_vpn/ios_vpn.dart';

// The screens fed with the status sequences a phone produces when the
// network or the system changes under a running tunnel.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('Android', () {
    const channel = MethodChannel('fortiswire/android');
    const revoked =
        'Protection turned off by Android or another VPN app · Reconnect';
    late String? status;
    late List<String> calls;
    late int probes;
    setUp(() {
      status = 'down';
      calls = [];
      probes = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'scope') return 'device';
        if (call.method != 'status') calls.add(call.method);
        if (call.method == 'connect') status = 'opening';
        if (call.method == 'disconnect') status = 'down';
        return status;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> start(WidgetTester tester, String first) async {
      status = first;
      await tester.pumpWidget(
        AndroidLab(
          probe: () async {
            probes++;
            return true;
          },
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> report(WidgetTester tester, String? next) async {
      status = next;
      await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('statusChanged'),
        ),
        (_) {},
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('Wi-Fi drops and returns with a fresh check', (tester) async {
      await start(tester, 'active/1/aes128/1/10/20');
      expect(find.text('HTTPS verified'), findsOneWidget);
      for (final entry in const {
        'networkRetry': 'Service unreachable · Retrying · Traffic blocked',
        'reconnecting': 'Reconnecting · Traffic blocked',
      }.entries) {
        await report(tester, entry.key);
        expect(find.text(entry.value), findsOneWidget);
        expect(find.text('HTTPS verified'), findsNothing);
        expect(find.text('Disconnect'), findsOneWidget);
      }
      expect(probes, 1);
      await report(tester, 'active/2/aes128/0/0/0');
      await tester.pumpAndSettle();
      expect(probes, 2);
      expect(find.text('HTTPS verified'), findsOneWidget);
    });

    testWidgets('Wi-Fi drops and never returns', (tester) async {
      await start(tester, 'active/1/aes128/1/10/20');
      await report(tester, 'reconnecting');
      await report(tester, 'networkRetry');
      await report(tester, 'blocked');
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('Gateway lost · Traffic blocked'), findsOneWidget);
      expect(find.text('HTTPS verified'), findsNothing);
      expect(probes, 1);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(find.text('Disconnected'), findsOneWidget);
    });

    testWidgets('revoked consent ends the claim and offers Connect', (
      tester,
    ) async {
      await start(tester, 'active/1/aes128/1/10/20');
      expect(find.text('HTTPS verified'), findsOneWidget);
      await report(tester, 'revoked');
      expect(find.text(revoked), findsOneWidget);
      expect(find.text('HTTPS verified'), findsNothing);
      expect(find.text('AES-128-GCM'), findsNothing);
      expect(find.text('Disconnect'), findsNothing);
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(calls, ['connect']);
      expect(find.text('Authenticating gateway…'), findsOneWidget);
      await report(tester, 'active/2/aes128/0/0/0');
      await tester.pumpAndSettle();
      expect(probes, 2);
      expect(find.text('HTTPS verified'), findsOneWidget);
    });

    testWidgets('a restarted process is checked again', (tester) async {
      await start(tester, 'active/9/chacha/100/10/20');
      await report(tester, 'down');
      expect(find.text('Disconnected'), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
      await report(tester, 'opening');
      expect(find.text('Authenticating gateway…'), findsOneWidget);
      expect(find.text('HTTPS verified'), findsNothing);
      // The new process starts counting associations again.
      await report(tester, 'active/1/chacha/0/0/0');
      await tester.pumpAndSettle();
      expect(probes, 2);
    });

    testWidgets('a repeated snapshot does not repeat the check', (
      tester,
    ) async {
      await start(tester, 'active/1/aes128/1/10/20');
      await report(tester, 'active/1/aes128/1/10/20');
      await report(tester, 'active/1/aes128/2/10/20');
      expect(probes, 1);
      expect(find.text('HTTPS verified'), findsOneWidget);
    });

    for (final raw in [null, '', 'active/1/aes128/1/10', 'active/1/', 'on']) {
      testWidgets('unreadable status "$raw" withdraws the claim', (
        tester,
      ) async {
        await start(tester, 'active/1/aes128/1/10/20');
        await report(tester, raw);
        expect(find.text('VPN status unavailable'), findsOneWidget);
        expect(find.text('HTTPS verified'), findsNothing);
        expect(find.text('AES-128-GCM'), findsNothing);
        // The tunnel may still be up, so the way out stays.
        expect(find.text('Disconnect'), findsOneWidget);
        await report(tester, 'active/1/aes128/3/10/20');
        await tester.pumpAndSettle();
        expect(probes, 2);
        expect(find.text('HTTPS verified'), findsOneWidget);
      });
    }
  });

  group('iOS', () {
    const channel = MethodChannel('fortiswire/ios');
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    testWidgets('an outage, a bad gateway and garbage never read as protected', (
      tester,
    ) async {
      String? status = 'connected 192.0.2.1 s1';
      messenger.setMockMethodCallHandler(channel, (call) async => status);
      await tester.pumpWidget(const IosVpnApp());
      Future<void> read(String? next) async {
        status = next;
        await tester.ensureVisible(find.text('Check iOS VPN status'));
        await tester.tap(find.text('Check iOS VPN status'));
        await tester.pumpAndSettle();
      }

      await read(status);
      expect(find.textContaining('Protected'), findsNothing);
      await read('recovering 192.0.2.1');
      expect(find.textContaining('Traffic paused'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);
      await read('connected gateway s2 0 0 0');
      expect(
        find.textContaining('Traffic has not been verified'),
        findsOneWidget,
      );
      expect(find.text('Disconnect'), findsOneWidget);
      for (final raw in [null, '', 'revoked', 'Connected']) {
        await read(raw);
        expect(find.text('Unable to read the iOS VPN status.'), findsOneWidget);
        expect(find.textContaining('Protected'), findsNothing);
        expect(find.text('Disconnect'), findsNothing);
      }
      await read('disconnected');
      expect(find.text('Disconnected'), findsOneWidget);
    });
  });
}
