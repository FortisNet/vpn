import 'dart:ui' show AppLifecycleState;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/ios_vpn.dart';
import 'package:fortis_vpn/app_stats_footer.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'mobile_lifecycle.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiswire/ios');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets(
    'iOS renders combined host and tunnel resources in the footer',
    (tester) async {
      var status = 'connected 192.0.2.1 session1 0 0 0 100 1048576 200 2097152';
      messenger.setMockMethodCallHandler(channel, (call) async => status);
      await tester.pumpWidget(const IosVpnApp());
      await tester.tap(find.text('Check iOS VPN status'));
      await tester.pumpAndSettle();
      expect(find.text('Memory  3.0 MiB'), findsOneWidget);
      status = 'connected 192.0.2.1 session1 1000000000 1000000 500000 10100 1048576 20200 2097152 q:31:12';
      await tester.ensureVisible(find.text('Check iOS VPN status'));
      await tester.tap(find.text('Check iOS VPN status'));
      await tester.pumpAndSettle();
      expect(find.text('CPU  3.0%'), findsOneWidget);
      expect(find.text('3.1%'), findsOneWidget);
      expect(find.text('12 ms'), findsOneWidget);
      expect(find.text('8.00 Mbps'), findsNWidgets(2));
      expect(find.text('4.00 Mbps'), findsNWidgets(2));
    },
  );

  testWidgets(
    'iOS sleep preserves samples only for the same tunnel and requires new proof',
    (t) async {
      const id = '63fdf35a-d70a-44a1-b54f-1dfd899d34a0';
      String reading(int time, {String session = id}) =>
          'connected 192.0.2.1 a ${time * 1000000000} ${time * 400} 300 100 1048576 200 2097152 since:1700000000 q:0:1 session:$session';
      var status = reading(1);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'status' ? status : null,
      );
      await t.pumpWidget(const IosVpnApp());
      await t.tap(find.text('Check iOS VPN status'));
      await t.pumpAndSettle();
      status = reading(2);
      await t.pump(const Duration(seconds: 11));
      await t.pumpAndSettle();
      AppStatsFooter footer() =>
          t.widget<AppStatsFooter>(find.byType(AppStatsFooter));
      final chart = footer().history!;
      expect(chart.chartSampleCount, 1);
      backgroundApp(t);
      await t.pump();
      status = reading(60);
      foregroundApp(t);
      await t.pumpAndSettle();
      expect(footer().history!.chartSampleCount, 1);
      expect(chart.downloaded, 24000);
      expect(chart.samples, isEmpty);
      expect(
        t
            .widget<MobileDashboard>(find.byType(MobileDashboard))
            .tablet!
            .verified,
        isFalse,
      );
      backgroundApp(t);
      status = reading(61, session: '63fdf35a-d70a-44a1-b54f-1dfd899d34a1');
      foregroundApp(t);
      await t.pumpAndSettle();
      expect(chart.chartSampleCount, 0);
    },
  );

  testWidgets(
    'device fingerprint is explicit, bounded and cleared on background',
    (tester) async {
      final digest = 'ab' * 32;
      var slot = 32;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            call.method == 'revocationID' ? '$slot $digest' : 'disconnected',
      );
      await tester.pumpWidget(const IosVpnApp());
      await tester.tap(find.text('Check iOS VPN status'));
      await tester.pumpAndSettle();
      expect(find.text(digest), findsNothing);
      expect(find.text('Show device ID for revocation'), findsNothing);
      await tester.tap(find.text('Manual device setup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show device ID for revocation'));
      await tester.pumpAndSettle();
      expect(find.text(digest), findsOneWidget);
      expect(find.textContaining('Slot 32.'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(find.text(digest), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      slot = 33;
      await tester.tap(find.text('Show device ID for revocation'));
      await tester.pumpAndSettle();
      expect(find.text(digest), findsNothing);
      expect(find.text('Connect'), findsNothing);
    },
  );

  testWidgets(
    'iOS only queries status on request and never claims protection',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return calls.length == 1 ? 'connected' : 'disconnected';
      });
      await tester.pumpWidget(const IosVpnApp());
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.textContaining('Device testing only'), findsOneWidget);
      await tester.tap(find.text('Check iOS VPN status'));
      await tester.pumpAndSettle();
      expect(calls, ['status']);
      expect(
        find.textContaining('Traffic has not been verified'),
        findsOneWidget,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      // A tunnel that is down is explained by a read-only protection query.
      expect(calls, ['status', 'status', 'protection']);
      expect(find.textContaining('connected tunnel'), findsNothing);
      expect(find.text('Disconnected'), findsOneWidget);
    },
  );

  testWidgets('simulator IPC failure does not imply a tunnel state', (tester) async {
    messenger.setMockMethodCallHandler(channel, (_) async => 'simulatorUnavailable');
    await tester.pumpWidget(const IosVpnApp());
    await tester.tap(find.text('Check iOS VPN status'));
    await tester.pumpAndSettle();
    expect(find.textContaining('unavailable in this simulator'), findsOneWidget);
    expect(find.text('Connect'), findsNothing);
    expect(find.text('Disconnected'), findsNothing);
    expect(find.textContaining('Protected'), findsNothing);
  });

  testWidgets(
    'iOS channel errors do not imply a disconnected or active tunnel',
    (tester) async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'unavailable'),
      );
      await tester.pumpWidget(const IosVpnApp());
      await tester.tap(find.text('Check iOS VPN status'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Unable to read'), findsOneWidget);
      expect(find.text('Connect'), findsNothing);
    },
  );

  testWidgets(
    'only an explicit action starts a tunnel and disconnect cancels polling',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'connect' => 'connecting',
          'disconnect' => 'disconnecting',
          _ => 'disconnected',
        };
      });
      await tester.pumpWidget(const IosVpnApp());
      expect(find.text('Connect'), findsNothing);
      await tester.tap(find.text('Check iOS VPN status'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Connecting or restoring'), findsOneWidget);
      expect(find.text('FortisWire handshake'), findsOneWidget);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(calls, [
        'status',
        'protection',
        'connect',
        'disconnect',
        'status',
        'protection',
      ]);
      expect(find.text('FortisWire handshake'), findsNothing);
      expect(find.text('Disconnected'), findsOneWidget);
    },
  );

  testWidgets(
    'online enrollment clears the invitation and never auto-connects',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        expect(call.arguments, 'private invitation');
        return calls.length == 1 ? 'enrollmentFailed' : 'installed';
      });
      await tester.pumpWidget(const IosVpnApp());
      await tester.tap(find.text('Manual device setup'));
      await tester.pumpAndSettle();
      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.enterText(find.widgetWithText(TextField, 'Invitation or signed profile'), 'private invitation');
        await tester.ensureVisible(find.text('Enroll this device'));
        await tester.tap(find.text('Enroll this device'));
        await tester.pumpAndSettle();
        expect(find.text('private invitation'), findsNothing);
        if (attempt == 0) {
          expect(find.textContaining('could not be confirmed'), findsOneWidget);
          expect(find.text('Connect'), findsNothing);
        }
      }
      expect(calls, ['enroll', 'enroll']);
      expect(find.text('Connect'), findsOneWidget);
    },
  );

  testWidgets('operator enrollment does not start a connection', (
    tester,
  ) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'request') {
        expect(call.arguments, 'invitation');
        return '{"device":"public","proof":"signature"}';
      }
      expect(call.arguments, 'signed profile');
      return 'installed';
    });
    await tester.pumpWidget(const IosVpnApp());
    await tester.tap(find.text('Manual device setup'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Invitation or signed profile'), 'invitation');
    await tester.ensureVisible(find.text('Create proof'));
    await tester.tap(find.text('Create proof'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Send the proof'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Invitation or signed profile'), 'signed profile');
    await tester.ensureVisible(find.text('Install profile'));
    await tester.tap(find.text('Install profile'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Device profile saved'), findsOneWidget);
    expect(calls, ['request', 'install']);
  });

  Future<void> openRemoval(WidgetTester tester) async {
    final button = find.text('Forget this device');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.textContaining('revoke the old device'), findsOneWidget);
  }

  testWidgets('removal needs confirmation and clears the local form', (
    tester,
  ) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      expect(call.arguments, isNull);
      return 'forgotten';
    });
    await tester.pumpWidget(const IosVpnApp());
    await tester.tap(find.text('Manual device setup'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Invitation or signed profile'), 'private invitation');
    await openRemoval(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(find.text('private invitation'), findsOneWidget);
    await openRemoval(tester);
    await tester.tap(find.text('Remove profile'));
    await tester.pumpAndSettle();
    expect(calls, ['forget']);
    expect(
      find.textContaining('Local profile and device key removed'),
      findsOneWidget,
    );
    expect(find.text('private invitation'), findsNothing);
    expect(find.text('Connect'), findsNothing);
  });

  testWidgets('cleanup failure is visible and can be retried', (tester) async {
    var attempts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'forget');
      return ++attempts == 1 ? 'cleanupFailed' : 'forgotten';
    });
    await tester.pumpWidget(const IosVpnApp());
    await tester.tap(find.text('Manual device setup'));
    await tester.pumpAndSettle();
    await openRemoval(tester);
    await tester.tap(find.text('Remove profile'));
    await tester.pumpAndSettle();
    expect(find.textContaining('cleanup incomplete'), findsOneWidget);
    expect(find.textContaining('device key removed'), findsNothing);
    await openRemoval(tester);
    await tester.tap(find.text('Remove profile'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.textContaining('device key removed'), findsOneWidget);
  });

  testWidgets(
    'backgrounding invalidates removal confirmation and pasted enrollment',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return 'connected';
      });
      await tester.pumpWidget(const IosVpnApp());
      await tester.tap(find.text('Manual device setup'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Invitation or signed profile'), 'private invitation');
      await openRemoval(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.tap(find.text('Remove profile'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('private invitation'), findsNothing);
      await tester.ensureVisible(find.text('Check iOS VPN status'));
      await tester.tap(find.text('Check iOS VPN status'));
      await tester.pumpAndSettle();
      expect(find.text('Forget this device'), findsNothing);
      expect(calls, ['status']);
    },
  );

  testWidgets('missing or invalid identity cannot present a connect action', (
    tester,
  ) async {
    var status = 'installed';
    messenger.setMockMethodCallHandler(channel, (call) async => status);
    await tester.pumpWidget(const IosVpnApp());
    for (final state in ['installed', 'invalid', 'unconfigured']) {
      status = state;
      await tester.tap(find.text('Check iOS VPN status'));
      await tester.pumpAndSettle();
      expect(
        find.text('Connect'),
        state == 'installed' ? findsOneWidget : findsNothing,
      );
    }
    expect(find.textContaining('No device profile'), findsOneWidget);
  });
}
