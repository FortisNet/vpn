import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/Service/gateway_selection.dart';
import 'package:fortis_vpn/country_header.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:fortis_vpn/network_globe.dart';
import 'package:material_ui/material_ui.dart';

const london = RegisteredNode('lon', 'London, UK', '192.0.2.1', 1, true);
const tokyo = RegisteredNode('tok', 'Tokyo, Japan', '192.0.2.2', 1, true);
const servers = [london, tokyo];

void main() {
  test('one missing heartbeat recovers without switching countries', () async {
    var reads = 0;
    final result = await resolveMobileTarget(
      requested: null,
      country: 'United Kingdom',
      current: () => true,
      load: () async => ++reads == 1 ? [tokyo] : servers,
      retryDelay: Duration.zero,
    );
    expect(result, same(london));
    expect(reads, 2);
  });
  test('automatic selection can recover on another live region', () async {
    expect(
      await resolveMobileTarget(
        requested: null,
        country: null,
        current: () => true,
        load: () async => [london.savedCopy, tokyo],
      ),
      same(tokyo),
    );
  });
  test(
    'a backgrounded or cancelled tap cannot authorize a new route',
    () async {
      var live = true;
      var reads = 0;
      expect(
        await resolveMobileTarget(
          requested: london,
          country: null,
          current: () => live,
          load: () async {
            reads++;
            live = false;
            return servers;
          },
        ),
        isNull,
      );
      expect(reads, 1);
    },
  );
  test(
    'manual choice fails closed on stale, recycled and withdrawn rows',
    () async {
      for (final option in [
        london.savedCopy,
        RegisteredNode('lon', london.location, london.ip, 92, true),
        RegisteredNode('replacement', london.location, london.ip, 0, true),
        tokyo,
      ]) {
        var reads = 0;
        expect(
          await resolveMobileTarget(
            requested: london,
            country: null,
            current: () => true,
            load: () async {
              reads++;
              return [option];
            },
            retryDelay: Duration.zero,
          ),
          isNull,
        );
        expect(reads, 2);
      }
    },
  );
  test('requests survive reordering but never follow a recycled ID or IP', () {
    expect(resolveTarget([tokyo, london], london), same(london));
    for (final different in [
      RegisteredNode('other', london.location, london.ip, 1, true),
      RegisteredNode(london.id, london.location, tokyo.ip, 1, true),
      RegisteredNode(london.id, tokyo.location, london.ip, 1, true),
      RegisteredNode(london.id, london.location, london.ip, 1, false),
    ]) {
      expect(resolveTarget([different], london), isNull);
    }
  });

  test('a missing gateway cannot select the first available server', () {
    for (final gateway in [null, '192.0.2.42']) {
      expect(connectedNode(servers, gateway: gateway, verified: true), isNull);
    }
  });

  for (final tablet in [false, true]) {
    testWidgets(
      'country and globe follow only the verified peer, tablet=$tablet',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = tablet
            ? const Size(1024, 1366)
            : const Size(390, 880);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        Future<void> show(
          String? gateway, {
          bool active = false,
          bool verified = false,
          bool switching = false,
        }) async {
          final session = TabletVpn(
            gateway: gateway,
            active: active,
            verified: verified,
            switching: switching,
            busy: false,
            connect: (_) => fail('unexpected start'),
            disconnect: () => fail('unexpected disconnect'),
          );
          final atlas = ServerAtlas(
            fetch: () async => const DirectorySnapshot('192.0.2.1', servers),
            phone: tablet ? null : session,
            tablet: tablet ? session : null,
            devicePanel: const SizedBox(),
          );
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: tablet ? atlas : SingleChildScrollView(child: atlas),
              ),
            ),
          );
          await t.pumpAndSettle();
        }

        NetworkGlobe globe() =>
            t.widget<NetworkGlobe>(find.byType(NetworkGlobe));
        void check(String? id, String? country) {
          expect(globe().selected?.id, id);
          final headers = t.widgetList<CountryHeader>(
            find.byType(CountryHeader),
          );
          expect(headers, isNotEmpty);
          expect(headers.where((h) => h.selected).map((h) => h.name), [
            ?country,
          ]);
        }

        await show(null);
        check(null, null);
        await show(london.ip, active: true);
        check(null, null);
        await show(london.ip, active: true, verified: true);
        check('lon', 'United Kingdom');
        globe().onSelect(globe().nodes.firstWhere((n) => n.id == 'tok'));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('statistics-grip')), findsOneWidget);
        await t.tap(find.text('Show in servers'));
        await t.pumpAndSettle();
        check('lon', 'United Kingdom');
        await show(london.ip, active: true, verified: true, switching: true);
        check('lon', 'United Kingdom');
        await show(tokyo.ip, active: true, verified: true);
        check('tok', 'Japan');
        await show(tokyo.ip, verified: true);
        check(null, null);
        await show(null);
        check(null, null);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
