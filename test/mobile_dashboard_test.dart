import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:fortis_vpn/server_search.dart';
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

  const london = RegisteredNode('uk', 'London, UK', '192.0.2.1', 0, true);

  test(
    'address filtering respects privacy and treats punctuation literally',
    () {
      expect(ServerSearch('192.0', hideIp: true).matches(london), isFalse);
      expect(ServerSearch('192.0', hideIp: false).matches(london), isTrue);
      expect(ServerSearch('19.0', hideIp: false).matches(london), isFalse);
      expect(ServerSearch('[', hideIp: false).matches(london), isFalse);
      expect(ServerSearch('GB london', hideIp: true).matches(london), isTrue);
    },
  );

  testWidgets(
    'server search keeps focus, highlights visible matches and restores groups',
    (t) async {
      var reads = 0;
      await mount(t, () async {
        reads++;
        return const DirectorySnapshot('192.0.2.12', [
          london,
          RegisteredNode('jp', 'Tokyo, Japan', '192.0.2.3', 0, true),
        ]);
      });
      final field = find.byType(TextField);
      expect(find.text('Servers'), findsOneWidget);
      expect(find.text('Refresh'), findsNothing);
      expect(find.byTooltip('Refresh'), findsOneWidget);
      expect(t.getSize(field).width, greaterThanOrEqualTo(300));
      await t.tap(field);
      await t.pumpAndSettle();
      final editor = t.state<EditableTextState>(find.byType(EditableText));
      Future<void> type(String query) async {
        t.testTextInput.enterText(query);
        await t.pumpAndSettle();
        expect(
          t.state<EditableTextState>(find.byType(EditableText)),
          same(editor),
        );
        expect(editor.widget.focusNode.hasFocus, isTrue);
      }

      expect(t.widget<TextField>(field).textInputAction, TextInputAction.done);
      t.view.viewInsets = const FakeViewPadding(bottom: 340);
      addTearDown(t.view.resetViewInsets);
      await t.pumpAndSettle();
      for (final query in ['l', 'lo', 'lon', 'lond', 'londo', 'london']) {
        t.testTextInput.enterText(query);
        await t.pump();
        expect(find.text('London'), findsOneWidget);
        expect(find.text('Japan'), findsNothing);
        expect(editor.widget.focusNode.hasFocus, isTrue);
      }
      await t.pumpAndSettle();
      expect(t.getBottomLeft(find.text('London')).dy, lessThan(400));
      await type('londonx');
      expect(find.text('No matching servers'), findsOneWidget);
      await type('london');
      expect(find.text('London'), findsOneWidget);
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      await type('  UniTED   Lon  192.0 ');
      expect(find.text('Tokyo'), findsNothing);
      expect(find.text('London'), findsOneWidget);
      final matches = [
        for (final text in t.widgetList<Text>(find.byType(Text)))
          if (text.textSpan case TextSpan(:final children?))
            for (final span in children)
              if (span.style == ServerSearch.mark) span.toPlainText(),
      ];
      expect(matches, containsAll(['United', 'Lon', '192.0']));
      await type('tokyo london');
      expect(find.text('No matching servers'), findsOneWidget);
      await type('UK');
      expect(find.text('London'), findsOneWidget);
      expect(reads, 1);
      await t.tap(find.byTooltip('Clear search'));
      await t.pumpAndSettle();
      expect(find.text('London'), findsNothing);
      expect(find.byTooltip('Expand Japan'), findsOneWidget);
      expect(find.byTooltip('Expand United Kingdom'), findsOneWidget);
      expect(find.byTooltip('Clear search'), findsNothing);
    },
  );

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
        t.widget<NetworkGlobe>(find.byType(NetworkGlobe)).selected,
        isNull,
      );
      await t.pump(const Duration(seconds: 4));
      await t.pumpAndSettle();
      expect(find.text('London'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Listed'), findsOneWidget);
      await t.tap(find.byTooltip('Refresh'));
      await t.pumpAndSettle();
      expect(find.textContaining('Restricted directory'), findsOneWidget);
      expect(find.text('Tokyo'), findsOneWidget);
      expect(find.text('Listed'), findsNothing);
    },
  );
}
