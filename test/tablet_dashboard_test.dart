import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:material_ui/material_ui.dart';

import 'section_tabs_checks.dart';
import 'mobile_lifecycle.dart';

void main() {
  const london = RegisteredNode(
    'uk1',
    'London, UK',
    '192.0.2.1',
    0,
    true,
    false,
    80,
  );
  const other = RegisteredNode(
    'uk2',
    'Manchester, UK',
    '192.0.2.2',
    0,
    true,
    false,
    10,
  );
  final requests = <String>[];
  Future<void> show(WidgetTester t, Size size, {bool offline = false}) async {
    requests.clear();
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ServerAtlas(
            fetch: () async {
              if (offline) throw DirectoryRestricted();
              return const DirectorySnapshot('192.0.2.12', [london, other]);
            },
            devicePanel: const Text('Enrollment settings'),
            tablet: TabletVpn(
              connect: requests.add,
              disconnect: () {},
              active: false,
              busy: false,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('larger tablet tabs keep independent selections', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await show(t, const Size(744, 1133));
    expectSectionTabs(t, count: 2, selected: 0);
    expectSectionTabs(t, count: 3, selected: 0);
    await t.tap(find.text('Device'));
    await t.pumpAndSettle();
    expectSectionTabs(t, count: 2, selected: 1);
    expectSectionTabs(t, count: 3, selected: 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('IP explanation respects the tablet visibility toggle', (
    t,
  ) async {
    await show(t, const Size(744, 1133));
    await t.tap(find.textContaining('Visible IP'));
    await t.pumpAndSettle();
    expect(find.text('Your IP addresses'), findsOneWidget);
    final cards = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(Card),
    );
    expect(cards, findsNWidgets(2));
    for (final (index, label) in ['Original IP', 'Visible IP'].indexed) {
      expect(
        find.descendant(of: cards.at(index), matching: find.text(label)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cards.at(index), matching: find.text('••••••••')),
        findsOneWidget,
      );
    }
    expect(find.textContaining('192.0.2.12'), findsNothing);
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Show public IP'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Visible IP'));
    await t.pumpAndSettle();
    expect(find.text('192.0.2.12'), findsNWidgets(2));
    expect(requests, isEmpty);
  });

  testWidgets('only a different gateway in the same city can switch', (
    t,
  ) async {
    const second = RegisteredNode('b', 'London, UK', '192.0.2.3', 1, true);
    t.view.physicalSize = const Size(1024, 1366);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final switched = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ServerAtlas(
            tablet: TabletVpn(
              active: true,
              verified: true,
              busy: false,
              gateway: london.ip,
              connect: (_) => fail('started another tunnel'),
              disconnect: () => fail('disconnected during switch'),
              switchTo: switched.add,
            ),
            fetch: () async =>
                const DirectorySnapshot('192.0.2.1', [london, second, other]),
            devicePanel: const SizedBox(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Expand United Kingdom'));
    await t.pumpAndSettle();
    final enabled = find.byWidgetPredicate(
      (w) =>
          w is FilledButton &&
          w.onPressed != null &&
          (w.child is Text && (w.child as Text).data == 'Switch'),
    );
    expect(enabled, findsOneWidget);
    await t.tap(enabled);
    await t.pumpAndSettle();
    expect(switched, [second.ip]);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'original IP follows a surviving tunnel across background and dashboard recreation',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1024, 900);
      addTearDown(t.view.reset);
      final state = ValueNotifier<String?>(null);
      addTearDown(state.dispose);
      final origins = <String, String>{};
      Future<void> mount() async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: state,
                builder: (_, id, _) => ServerAtlas(
                  fetch: () async => DirectorySnapshot(
                    id == null ? '192.0.2.12' : london.ip,
                    [london],
                  ),
                  devicePanel: const SizedBox(),
                  tablet: TabletVpn(
                    active: id != null,
                    verified: id != null,
                    busy: false,
                    gateway: id == null ? null : london.ip,
                    counterSession: id,
                    sessionOrigin: (session, candidate) async {
                      if (candidate != null) origins[session] = candidate;
                      return origins[session];
                    },
                    connect: (_) => state.value = 'one',
                    disconnect: () => state.value = null,
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('Show public IP'));
        await t.pumpAndSettle();
      }

      Future<void> inspect(bool known) async {
        await t.tap(find.textContaining('Visible IP'));
        await t.pumpAndSettle();
        expect(find.text('192.0.2.12'), known ? findsOneWidget : findsNothing);
        expect(
          find.text('Not available'),
          known ? findsNothing : findsOneWidget,
        );
        await t.tap(find.text('Close'));
        await t.pumpAndSettle();
      }

      await mount();
      await t.tap(find.byTooltip('Expand United Kingdom'));
      await t.pumpAndSettle();
      await t.tap(find.text(london.ip));
      await t.pumpAndSettle();
      expect(origins, {'one': '192.0.2.12'});
      backgroundApp(t);
      await t.pump();
      foregroundApp(t);
      await t.pumpAndSettle();
      await inspect(true);
      await t.pumpWidget(const SizedBox());
      await mount();
      await inspect(true);
      state.value = 'two';
      await t.pumpAndSettle();
      await inspect(false);
      expect(origins.containsKey('two'), isFalse);
    },
  );

  testWidgets('single-line country row picks lower CPU server', (t) async {
    await show(t, const Size(1024, 1366));
    expect(find.text('Avg CPU 45%'), findsNothing);
    expect(find.text('CPU 10%'), findsNothing);
    final countryButton = find.byKey(const ValueKey('country-United Kingdom'));
    expect(
      find.descendant(
        of: countryButton,
        matching: find.byIcon(Icons.swap_horiz),
      ),
      findsOneWidget,
    );
    await t.tap(find.text('United Kingdom'));
    await t.pumpAndSettle();
    expect(requests, [other.ip]);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('expired statistics trigger a new check before connecting', (
    t,
  ) async {
    await show(t, const Size(1024, 1366));
    await t.tap(find.byTooltip('Expand United Kingdom'));
    await t.pumpAndSettle();
    expect(find.text('CPU 10%'), findsOneWidget);
    await t.pump(const Duration(seconds: 31));
    expect(find.text('CPU 10%'), findsNothing);
    await t.pump(const Duration(seconds: 61));
    expect(find.text('Saved'), findsWidgets);
    final countryButton = find.byKey(const ValueKey('country-United Kingdom'));
    await t.tap(
      find.descendant(
        of: countryButton,
        matching: find.byIcon(Icons.swap_horiz),
      ),
    );
    await t.pumpAndSettle();
    expect(requests, [other.ip]);
    expect(find.text('Avg CPU 45%'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });
  for (final size in [const Size(1366, 1024), const Size(744, 1133)]) {
    testWidgets('country expands and connects only the chosen IP $size', (
      t,
    ) async {
      await show(t, size);
      expect(find.text(other.ip), findsNothing);
      await t.tap(find.byKey(const ValueKey('expand-United Kingdom')));
      await t.pumpAndSettle();
      expect(find.text(london.ip), findsOneWidget);
      expect(find.text(other.ip), findsOneWidget);
      expect(
        find.byKey(const ValueKey('country-United Kingdom')),
        findsOneWidget,
      );
      expect(requests, isEmpty);
      expect(find.text('Connect'), findsNWidgets(2));
      await t.tap(find.text(other.ip));
      await t.pumpAndSettle();
      expect(
        t.widget<NetworkGlobe>(find.byType(NetworkGlobe)).selected,
        isNull,
      );
      expect(requests, [other.ip]);
      await t.enterText(find.byType(TextField), 'tokyo');
      await t.pumpAndSettle();
      expect(find.text('Connect'), findsNothing);
      expect(find.text('Tokyo'), findsNothing);
      expect(find.text('No matching locations'), findsOneWidget);
      expect(
        t
            .widget<NetworkGlobe>(find.byType(NetworkGlobe))
            .nodes
            .map((s) => s.id),
        [london.id, other.id],
      );
      expectSectionTabs(t, count: 2, selected: 0);
      await t.tap(find.text('Device'));
      await t.pumpAndSettle();
      expectSectionTabs(t, count: 2, selected: 1);
      expect(find.text('Enrollment settings'), findsOneWidget);
      expect(requests, [other.ip]);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('restricted iPad has no sample servers or Connect', (t) async {
    await show(t, const Size(1024, 1366), offline: true);
    expect(find.text('138.68.172.190'), findsNothing);
    expect(find.text('Connect'), findsNothing);
    expect(find.text('Restricted directory'), findsOneWidget);
    expect(requests, isEmpty);
  });
}
