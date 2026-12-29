import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> openManualSetup(WidgetTester t, {bool polish = false}) async {
  final devices = polish ? 'Urządzenia' : 'Devices';
  final title = find.text(
    polish ? 'Ręczna konfiguracja urządzenia' : 'Manual device setup',
  );
  final action = find.text(polish ? 'Otwórz konfigurację' : 'Open setup');
  // A pending registration can keep the page's progress bar animating.
  Future<void> tap(Finder target) async {
    await t.ensureVisible(target);
    await t.pump();
    await t.tap(target);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }

  await tap(find.byIcon(Icons.person_outline).first);
  await tap(find.text(devices));
  expect(action, findsNothing);
  await tap(title);
  expect(
    find.textContaining(
      polish ? 'automatycznie' : 'registers this device automatically',
    ),
    findsOneWidget,
  );
  await tap(action);
  await t.pumpAndSettle();
  expect(find.byKey(const ValueKey('profile-page')), findsNothing);
  expect(title, findsOneWidget);
}
