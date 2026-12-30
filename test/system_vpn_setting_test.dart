import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/system_vpn_setting.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> tapSetting(
    WidgetTester tester,
    String platform,
    Future<bool> Function() open,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SystemVpnSetting(platform: platform, open: open),
        ),
      ),
    );
    await tester.tap(find.text('System VPN'));
    await tester.pumpAndSettle();
  }

  for (final platform in ['android', 'macos']) {
    testWidgets('$platform opens VPN settings immediately', (tester) async {
      var calls = 0;
      await tapSetting(tester, platform, () async => ++calls == 1);
      expect(calls, 1);
      expect(find.byType(SnackBar), findsNothing);
    });
  }

  testWidgets('iOS explains the path and waits for confirmation', (
    tester,
  ) async {
    var calls = 0;
    await tapSetting(tester, 'ios', () async => ++calls == 1);
    expect(
      find.textContaining('General → VPN & Device Management → VPN'),
      findsOneWidget,
    );
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('System VPN'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('missing Android settings activity shows manual directions', (
    tester,
  ) async {
    await tapSetting(tester, 'android', () async => false);
    expect(find.textContaining('Search for “VPN”'), findsOneWidget);
  });

  testWidgets('unavailable macOS settings pane shows manual directions', (
    tester,
  ) async {
    await tapSetting(
      tester,
      'macos',
      () async => throw StateError('restricted'),
    );
    expect(find.text('System Settings → VPN'), findsOneWidget);
  });
}
