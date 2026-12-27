import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/registration_advert.dart';
import 'package:material_ui/material_ui.dart';

const example = <String, dynamic>{
  'tag': 'News',
  'title': 'Explore My VPN',
  'subtitle': 'View your account',
  'height': 140,
  'image': null,
  'action': 'account',
  'seconds': 60,
};

void main() {
  test(
    'reject untrusted destinations, height, duration and oversized bytes',
    () {
      for (final change in [
        {'height': 121},
        {'seconds': 0},
        {'seconds': 601},
        {'action': 'https://example.org'},
        {'image': 'x' * 131073},
        {'title': ''},
        {'image': '!'},
      ]) {
        expect(RegistrationAdvert.parse({...example, ...change}), isNull);
      }
      expect(RegistrationAdvert.parse(null), isNull);
    },
  );
  for (final h in [120, 140, 160]) {
    testWidgets('card $h fits narrow screens, opens account and dismisses', (
      tester,
    ) async {
      var dismissed = 0, opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Column(
                children: [
                  SizedBox(
                    width: 260,
                    child: RegistrationCard(
                      advert: RegistrationAdvert.parse({
                        ...example,
                        'height': h,
                        'subtitle': 'x' * 96,
                      })!,
                      dismiss: () => dismissed++,
                      openAccount: () => opened++,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byType(RegistrationCard)).height,
        h.toDouble(),
      );
      await tester.tap(find.byTooltip('Dismiss advert'));
      expect((dismissed, opened), (1, 0));
      await tester.tap(find.text('Explore My VPN'));
      expect((dismissed, opened), (2, 1));
      expect(tester.takeException(), isNull);
    });
  }
}
