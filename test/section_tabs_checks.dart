import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/section_tabs.dart';
import 'package:material_ui/material_ui.dart';

/// Check the actual touch targets as well as the text inside them.
void expectSectionTabs(
  WidgetTester tester, {
  required int count,
  required int selected,
  double? width,
}) {
  // Tablets show both the two-tab sidebar and the three-tab statistics panel.
  final bar = find.byWidgetPredicate(
    (widget) => widget is SectionTabs && widget.labels.length == count,
  );
  final bounds = tester.getRect(bar);
  if (width != null) expect(bounds.width, closeTo(width, .01));
  expect(tester.widget<SectionTabs>(bar).selectedIndex, selected);
  final tabs = find.descendant(of: bar, matching: find.byType(InkWell));
  expect(tabs, findsNWidgets(count));
  expect(bounds.height, greaterThanOrEqualTo(48));
  for (var i = 0; i < count; i++) {
    final tab = tester.getRect(tabs.at(i));
    expect(tab.width, closeTo(bounds.width / count, .01));
    expect(tab.height, bounds.height);
    expect(
      tab.center.dx,
      closeTo(bounds.left + bounds.width * (i + .5) / count, .01),
    );
    final label = find.descendant(of: tabs.at(i), matching: find.byType(Text));
    expect(tester.getCenter(label).dx, closeTo(tab.center.dx, .01));
    expect(tester.getCenter(label).dy, closeTo(tab.center.dy, .01));
  }
}
