import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/country_region.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/node_load.dart';
import 'package:fortis_vpn/country_header.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const paris = RegisteredNode(
    'fr',
    'Paris, FR',
    '192.0.2.1',
    0,
    true,
    false,
    60,
  );
  const lyon = RegisteredNode(
    'ly',
    'Lyon, France',
    '192.0.2.2',
    0,
    true,
    false,
    40,
  );
  const berlin = RegisteredNode(
    'de',
    'Berlin, DE',
    '192.0.2.3',
    0,
    true,
    false,
    1,
  );
  test('EU membership supports both ISO codes and names without combining countries', () {
    final eu = CountryRegion.europeanUnion;
    expect(eu.members.length, 27);
    for (final entry in eu.members.entries) {
      expect(CountryRegion.lookup(entry.key)?.name, entry.value);
      expect(CountryRegion.lookup(entry.value)?.region, eu);
      expect(countryFlag(entry.value), countryFlag(entry.key));
    }
    expect(paris.country, 'France');
    expect(paris.region, eu);
    expect(paris.savedCopy.region, eu);
    expect(countryFlag('France'), '🇫🇷');
    expect(byCountry([paris, lyon, berlin])['France'], [lyon, paris]);
    expect(leastBusy([paris, lyon, berlin], 'France'), lyon);
    for (final name in [
      'UK',
      'GB',
      'United Kingdom',
      'Norway',
      'Switzerland',
      'US',
      'Other locations',
    ]) {
      expect(CountryRegion.lookup(name), isNull);
    }
  });

  testWidgets(
    'regional flag fits beside country and leaves both actions working',
    (t) async {
      var connects = 0, expands = 0;
      Widget page(String name) => MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: CountryHeader(
              name: name,
              nodes: const [],
              expanded: false,
              onConnect: () => connects++,
              onToggle: () => expands++,
            ),
          ),
        ),
      );
      await t.pumpWidget(page('France'));
      expect(find.text('🇫🇷'), findsOneWidget);
      expect(find.byTooltip('European Union'), findsOneWidget);
      expect(
        t.getCenter(find.text('🇪🇺')).dx,
        greaterThan(t.getCenter(find.text('France')).dx),
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(t.getCenter(find.text('France')));
      await t.pumpAndSettle();
      expect(find.text('Connect'), findsOneWidget);
      await t.tap(find.text('France'));
      await t.tap(find.byTooltip('Expand France'));
      expect([connects, expands], [1, 1]);
      await t.pumpWidget(page('Netherlands'));
      await t.pumpAndSettle();
      expect(find.text('🇪🇺'), findsOneWidget);
      expect(t.takeException(), isNull);
      await mouse.removePointer();
      await t.pumpWidget(page('United Kingdom'));
      expect(find.text('🇬🇧'), findsOneWidget);
      expect(find.text('🇪🇺'), findsNothing);
    },
  );
}
