import 'dart:ui' show AppLifecycleState;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' show TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/ios_vpn.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiswire/ios');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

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
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(calls, ['status', 'status']);
      expect(find.textContaining('connected tunnel'), findsNothing);
      expect(find.text('Disconnected'), findsOneWidget);
    },
  );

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
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(calls, ['status', 'connect', 'disconnect', 'status']);
      expect(find.text('Disconnected'), findsOneWidget);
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
    await tester.tap(find.text('Device enrollment'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'invitation');
    await tester.ensureVisible(find.text('Create proof'));
    await tester.tap(find.text('Create proof'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Send the proof'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'signed profile');
    await tester.ensureVisible(find.text('Install profile'));
    await tester.tap(find.text('Install profile'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Device profile saved'), findsOneWidget);
    expect(calls, ['request', 'install']);
  });
}
