import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:fortis_vpn/Service/preview_vpn_service.dart';
import 'package:fortis_vpn/traffic_chart.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  CustomPainter painter(WidgetTester tester, Type owner) => tester
      .widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(owner),
          matching: find.byType(CustomPaint),
        ),
      )
      .map((widget) => widget.painter)
      .whereType<CustomPainter>()
      .first;

  testWidgets('country caption follows rotation and a flick settles gently', (
    t,
  ) async {
    final node = previewLocations.first;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NetworkGlobe(nodes: [node], selected: null, onSelect: (_) {}),
        ),
      ),
    );
    await t.pumpAndSettle();
    final pin = find.byKey(ValueKey('globe-node-${node.id}'));
    final caption = find.byKey(ValueKey('country-caption-${node.id}'));
    double alpha() => t.widget<Opacity>(caption).opacity;
    final initial = alpha();
    expect(t.getCenter(caption).dy, lessThan(t.getCenter(pin).dy));
    await t.tap(find.byTooltip('Rotate east'));
    await t.pumpAndSettle();
    expect(alpha(), greaterThan(initial));
    await t.flingFrom(const Offset(220, 330), const Offset(45, 0), 500);
    await t.pump();
    final released = t.getCenter(pin);
    await t.pump(const Duration(milliseconds: 120));
    expect(t.getCenter(pin), isNot(released));
    await t.pumpAndSettle();
    final settled = t.getCenter(pin);
    await t.pump(const Duration(seconds: 1));
    expect(t.getCenter(pin), settled);
  });

  testWidgets(
    'static globe skips repaint while rotation invalidates geography',
    (tester) async {
      Future<CustomPainter> mount() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NetworkGlobe(
                nodes: const [],
                selected: null,
                onSelect: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return painter(tester, NetworkGlobe);
      }

      final initial = await mount();
      final unchanged = await mount();
      expect(unchanged.shouldRepaint(initial), isFalse);
      await tester.tap(find.byTooltip('Rotate east'));
      await tester.pumpAndSettle();
      expect(painter(tester, NetworkGlobe).shouldRepaint(unchanged), isTrue);
    },
  );

  testWidgets(
    'zoom keeps pins interactive, respects limits and resets the view',
    (tester) async {
      final node = previewLocations.first;
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 216,
              height: 260,
              child: NetworkGlobe(
                nodes: [node],
                selected: null,
                onSelect: (n) => chosen = n.id,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final plus = tester.getCenter(find.byTooltip('Zoom in'));
      final minus = tester.getCenter(find.byTooltip('Zoom out'));
      final east = tester.getCenter(find.byTooltip('Rotate east'));
      expect(plus.dx, east.dx);
      expect(minus.dx, east.dx);
      expect(plus.dy, lessThan(minus.dy));
      expect(minus.dy, lessThan(east.dy));
      expect(tester.getCenter(find.byTooltip('Rotate west')).dy, east.dy);
      final pin = find.byKey(ValueKey('globe-node-${node.id}'));
      final origin = tester.getCenter(pin);
      final initial = painter(tester, NetworkGlobe);
      Future<void> press(String label) async {
        await tester.tap(find.byTooltip(label));
        await tester.pumpAndSettle();
      }

      await press('Zoom in');
      expect(tester.getCenter(pin).dx, greaterThan(origin.dx));
      expect(painter(tester, NetworkGlobe).shouldRepaint(initial), isTrue);
      await tester.tap(pin);
      expect(chosen, node.id);
      await press('Zoom out');
      expect(tester.getCenter(pin), origin);
      for (var i = 0; i < 3; i++) {
        await press('Zoom out');
      }
      expect(tester.getCenter(pin).dx, lessThan(origin.dx));
      for (var i = 0; i < 9; i++) {
        await press('Zoom in');
      }
      await press('Rotate east');
      await press('Reset globe view');
      expect(tester.getCenter(pin), origin);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pinch zoom preserves orientation, taps and one-finger rotation',
    (tester) async {
      final node = previewLocations.first;
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NetworkGlobe(
              nodes: [node],
              selected: null,
              onSelect: (node) => chosen = node.id,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final globe = find.byType(NetworkGlobe);
      final pin = find.byKey(ValueKey('globe-node-${node.id}'));
      final origin = tester.getCenter(pin);
      final center = tester.getCenter(globe);
      Future<void> pinch(double start, double end) async {
        final left = await tester.startGesture(center - Offset(start, 0));
        final right = await tester.startGesture(center + Offset(start, 0));
        for (var i = 1; i <= 5; i++) {
          final offset = Offset(start + (end - start) * i / 5, 0);
          await left.moveTo(center - offset);
          await right.moveTo(center + offset);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
      }

      await pinch(60, 100);
      expect(tester.getCenter(pin).dx, greaterThan(origin.dx));
      await pinch(100, 60);
      expect((tester.getCenter(pin) - origin).distance, lessThan(0.01));
      await pinch(30, 180);
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.add))
            .onPressed,
        isNull,
      );
      await pinch(180, 20);
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.remove))
            .onPressed,
        isNull,
      );
      expect(chosen, isNull);
      await tester.tap(find.byTooltip('Reset globe view'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(pin), origin);
      await tester.tap(pin);
      expect(chosen, node.id);
      await tester.drag(globe, const Offset(65, 0));
      await tester.pumpAndSettle();
      expect(tester.getCenter(pin), isNot(origin));
    },
  );

  testWidgets('plot is reused until a new observation or reset', (
    tester,
  ) async {
    final h = TrafficHistory();
    Future<CustomPainter> mount() async {
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: TrafficChart(h, null))),
      );
      await tester.pumpAndSettle();
      return painter(tester, TrafficChart);
    }

    h.update(['0', '0', '0']);
    h.update(['1000000000', '20', '40']);
    final first = await mount();
    expect((await mount()).shouldRepaint(first), isFalse);
    h.update(['2000000000', '40', '50']);
    final second = await mount();
    expect(second.shouldRepaint(first), isTrue);
    h.clear();
    h.update(['0', '0', '0']);
    h.update(['1000000000', '20', '40']);
    expect((await mount()).shouldRepaint(second), isTrue);
  });
}
