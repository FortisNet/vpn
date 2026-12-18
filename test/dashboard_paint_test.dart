import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/network_globe.dart';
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
