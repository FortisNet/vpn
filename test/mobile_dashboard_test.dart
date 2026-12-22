import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> mount(
    WidgetTester t,
    Future<DirectorySnapshot> Function() fetch,
  ) async {
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: ServerAtlas(fetch: fetch)),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('cold offline launch shows the globe without invented nodes', (
    t,
  ) async {
    await mount(t, () async => throw const FormatException());
    expect(find.text('Directory unavailable'), findsOneWidget);
    expect(find.text('138.68.172.190'), findsNothing);
    expect(t.widget<NetworkGlobe>(find.byType(NetworkGlobe)).nodes, isEmpty);
  });

  testWidgets('a successful empty response clears previously listed servers', (
    t,
  ) async {
    var calls = 0;
    await mount(
      t,
      () async => DirectorySnapshot('192.0.2.12', [
        if (++calls == 1)
          const RegisteredNode('jp', 'Tokyo, Japan', '192.0.2.3', 0, true),
        if (calls == 1)
          const RegisteredNode('uk', 'London, UK', '192.0.2.1', 0, false),
      ]),
    );
    expect(find.text('Tokyo'), findsNothing);
    expect(find.text('London'), findsNothing);
    expect(find.byTooltip('Expand United Kingdom'), findsOneWidget);
    expect(find.byTooltip('Expand Japan'), findsOneWidget);
    await t.pump(const Duration(seconds: 100));
    expect(calls, 1);
    await t.pump(const Duration(seconds: 200));
    await t.pumpAndSettle();
    expect(find.text('Tokyo'), findsNothing);
    expect(find.textContaining('No VPN servers'), findsOneWidget);
    expect(t.widget<NetworkGlobe>(find.byType(NetworkGlobe)).nodes, isEmpty);
  });

  testWidgets(
    'directory selection and expiry keep browsing separate from live state',
    (t) async {
      var calls = 0;
      await mount(t, () async {
        if (++calls > 3) throw DirectoryRestricted();
        return const DirectorySnapshot('192.0.2.12', [
          RegisteredNode('uk', 'London, UK', '192.0.2.1', 87, true),
          RegisteredNode('jp', 'Tokyo, Japan', '192.0.2.3', 0, true),
        ]);
      });
      expect(find.text('Listed'), findsNothing);
      for (final name in ['Japan', 'United Kingdom']) {
        final button = find.byTooltip('Expand $name');
        await t.ensureVisible(button);
        await t.tap(button);
        await t.pumpAndSettle();
      }
      expect(find.text('Listed'), findsNWidgets(2));
      expect(find.text('Discovery'), findsNothing);
      await t.tap(find.text('Tokyo'));
      await t.pumpAndSettle();
      expect(
        t.widget<NetworkGlobe>(find.byType(NetworkGlobe)).selected!.id,
        'jp',
      );
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect(find.text('London'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Listed'), findsOneWidget);
      await t.tap(find.text('Refresh'));
      await t.pumpAndSettle();
      expect(find.textContaining('Restricted directory'), findsOneWidget);
      expect(find.text('Tokyo'), findsOneWidget);
      expect(find.text('Listed'), findsNothing);
    },
  );
}
