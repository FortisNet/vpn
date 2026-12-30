// Independent audit cases for the Original IP exchange. Documentation
// addresses only (RFC 5737).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:material_ui/material_ui.dart';

import 'mobile_lifecycle.dart';

const london = RegisteredNode(
  'uk1',
  'London, UK',
  '192.0.2.1',
  0,
  true,
  false,
  80,
);
const home = '198.51.100.7';
const cafe = '203.0.113.9';

typedef Vpn = ({bool active, bool known, String? id});

void main() {
  late ValueNotifier<Vpn> vpn;
  late Map<String, String> provider; // native volatile memory
  late List<(String, String?)> calls;
  late int failures; // exchanges to drop
  late Future<DirectorySnapshot> Function() fetch;
  late bool acceptConnect;

  setUp(() {
    vpn = ValueNotifier((active: false, known: true, id: null));
    provider = {};
    calls = [];
    failures = 0;
    acceptConnect = true;
    fetch = () async =>
        DirectorySnapshot(vpn.value.active ? london.ip : home, const [london]);
  });

  Future<void> mount(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1024, 900);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: vpn,
            builder: (_, v, _) => ServerAtlas(
              fetch: () => fetch(),
              devicePanel: const SizedBox(),
              tablet: TabletVpn(
                active: v.active,
                verified: v.active,
                busy: false,
                statusKnown: v.known,
                gateway: v.active ? london.ip : null,
                counterSession: v.id,
                sessionOrigin: (session, candidate) async {
                  calls.add((session, candidate));
                  if (failures > 0) {
                    failures--;
                    throw TimeoutException('lost reply');
                  }
                  if (candidate != null) {
                    provider.putIfAbsent(session, () => candidate);
                  }
                  return provider[session];
                },
                connect: (_) {
                  if (acceptConnect) {
                    vpn.value = (active: true, known: true, id: 'one');
                  }
                },
                disconnect: () =>
                    vpn.value = (active: false, known: true, id: null),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<String?> original(WidgetTester t) async {
    if (find.byTooltip('Show public IP').evaluate().isNotEmpty) {
      await t.tap(find.byTooltip('Show public IP'));
      await t.pumpAndSettle();
    }
    await t.tap(find.textContaining('Visible IP'));
    await t.pumpAndSettle();
    String? seen;
    for (final ip in [home, cafe, london.ip]) {
      // The first card is Original IP.
      final cards = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(ip),
      );
      if (cards.evaluate().isNotEmpty) {
        final dialog = t
            .widgetList<Text>(
              find.descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(Text),
              ),
            )
            .map((w) => w.data)
            .toList();
        final label = dialog.indexOf('Original IP');
        if (dialog[label + 1] == ip) seen = ip;
      }
    }
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    return seen;
  }

  Future<void> connect(WidgetTester t) async {
    await t.tap(find.byTooltip('Expand United Kingdom'));
    await t.pumpAndSettle();
    await t.tap(find.text(london.ip));
    await t.pumpAndSettle();
  }

  testWidgets('O0 baseline: explicit connect seeds once, survives recreation', (
    t,
  ) async {
    await mount(t);
    await connect(t);
    expect(provider, {'one': home});
    expect(await original(t), home);
    await t.pumpWidget(const SizedBox());
    await mount(t);
    expect(await original(t), home);
    expect(calls.last, ('one', null));
  });

  testWidgets(
    'O1 one lost reply after recreation is retried on a later foreground',
    (t) async {
      await mount(t);
      await connect(t);
      await t.pumpWidget(const SizedBox());
      failures = 1;
      await mount(t);
      backgroundApp(t);
      await t.pump();
      foregroundApp(t);
      await t.pumpAndSettle();
      expect(
        await original(t),
        home,
        reason: 'provider still holds the address',
      );
    },
  );

  testWidgets('O2 a lost first exchange still reaches the provider later', (
    t,
  ) async {
    failures = 1;
    await mount(t);
    await connect(t);
    expect(await original(t), home);
    backgroundApp(t);
    await t.pump();
    foregroundApp(t);
    await t.pumpAndSettle();
    expect(provider, {
      'one': home,
    }, reason: 'the candidate was never delivered');
  });

  testWidgets('O3 tunnel started outside the app has no original address', (
    t,
  ) async {
    await mount(t);
    vpn.value = (active: true, known: true, id: 'ext');
    await t.pumpAndSettle();
    expect(calls, [('ext', null)]);
    expect(provider, isEmpty);
    expect(await original(t), isNull);
  });

  testWidgets('O4 cold start with the VPN already active', (t) async {
    vpn.value = (active: false, known: false, id: null);
    fetch = () async => const DirectorySnapshot('192.0.2.1', [london]);
    await mount(t);
    vpn.value = (active: true, known: true, id: 'ext');
    await t.pumpAndSettle();
    expect(calls, [('ext', null)]);
    expect(await original(t), isNull);
  });

  testWidgets(
    'O5 directory reply from inside the tunnel arriving after disconnect',
    (t) async {
      await mount(t);
      await connect(t);
      final slow = Completer<DirectorySnapshot>();
      fetch = () => slow.future;
      await t.tap(find.byTooltip('Refresh directory'));
      await t.pump();
      fetch = () =>
          Completer<DirectorySnapshot>().future; // post-disconnect read hangs
      vpn.value = (active: false, known: true, id: null);
      await t.pump();
      slow.complete(const DirectorySnapshot('192.0.2.1', [london]));
      await t.pump();
      await t.pump();
      fetch = () async => const DirectorySnapshot('192.0.2.1', [london]);
      acceptConnect = true;
      vpn.value = (active: true, known: true, id: 'two');
      await t.pumpAndSettle();
      expect(calls.where((c) => c.$2 == london.ip), isEmpty);
      expect(provider.containsValue(london.ip), isFalse);
    },
  );

  testWidgets('O6 an outside start cannot inherit a refused tap', (t) async {
    acceptConnect = false;
    await mount(t);
    await connect(t); // gate refuses: no tunnel
    expect(calls, isEmpty);
    // The device moves to another network and the directory sees it.
    fetch = () async =>
        DirectorySnapshot(vpn.value.active ? london.ip : cafe, const [london]);
    await t.tap(find.byTooltip('Refresh directory'));
    await t.pumpAndSettle();
    vpn.value = (active: true, known: true, id: 'ext');
    await t.pumpAndSettle();
    expect(calls.single.$2, isNull);
  });

  testWidgets(
    'O7 connect tapped while native status is unknown sends nothing',
    (t) async {
      await mount(t);
      vpn.value = (active: false, known: false, id: null);
      await t.pumpAndSettle();
      await connect(t);
      await t.pumpAndSettle();
      expect(calls.every((c) => c.$2 == null), isTrue);
    },
  );

  testWidgets('O8 a reply for an old session cannot label a new tunnel', (
    t,
  ) async {
    await mount(t);
    await connect(t);
    await t.pumpWidget(const SizedBox());
    final late_ = Completer<String?>();
    final answers = <String, Future<String?>>{'one': late_.future};
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1024, 900);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: vpn,
            builder: (_, v, _) => ServerAtlas(
              fetch: () async => const DirectorySnapshot('192.0.2.1', [london]),
              devicePanel: const SizedBox(),
              tablet: TabletVpn(
                active: v.active,
                verified: v.active,
                busy: false,
                gateway: london.ip,
                counterSession: v.id,
                sessionOrigin: (s, _) => answers[s] ?? Future.value(null),
                connect: (_) {},
                disconnect: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    vpn.value = (active: true, known: true, id: 'two');
    await t.pump();
    late_.complete(home);
    await t.pumpAndSettle();
    expect(await original(t), isNull);
  });
}
