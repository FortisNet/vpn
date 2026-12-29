import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/dashboard_notice.dart';
import 'package:fortis_vpn/ios_vpn.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  for (final size in [const Size(390, 844), const Size(1180, 820)]) {
    testWidgets(
      'simulator notice above dashboard clears on recovery at $size',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        const channel = MethodChannel('fortiswire/ios');
        final messenger = t.binding.defaultBinaryMessenger;
        var status = 'simulatorUnavailable';
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'status' ? status : null,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await t.pumpWidget(
          AccountGate(withheld: () async => false, child: const IosVpnApp()),
        );
        await t.pumpAndSettle();
        final notice = find.byType(DashboardNotice);
        expect(notice, findsOneWidget);
        expect(
          find.text(
            'VPN status is unavailable in this simulator. Use an iPhone to test the tunnel.',
          ),
          findsOneWidget,
        );
        expect(find.text('VPN status unavailable'), findsOneWidget);
        expect(find.text('VPN disconnected'), findsNothing);
        expect(
          t.getBottomLeft(notice).dy,
          lessThanOrEqualTo(t.getTopLeft(find.byType(ServerAtlas)).dy),
        );
        status = 'disconnected';
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpAndSettle();
        expect(notice, findsNothing);
        expect(find.text('VPN disconnected'), findsOneWidget);
      },
    );
  }

  testWidgets('an optional update action runs only on tap at large text', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 560);
    addTearDown(t.view.reset);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    var taps = 0;
    await t.pumpWidget(
      MobileDashboard(
        controls: const [],
        fetch: () async => DirectorySnapshot('192.0.2.1', []),
        notice: DashboardNotice(
          message: 'A new version of FortisNet VPN is available.',
          action: (
            label: 'Update app',
            onPressed: () {
              taps++;
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(taps, 0);
    await t.ensureVisible(find.text('Update app'));
    await t.pumpAndSettle();
    await t.tap(find.text('Update app'));
    await t.pumpAndSettle();
    expect(taps, 1);
    expect(t.getSize(find.byType(ServerAtlas)).height, greaterThan(0));
  });
}
