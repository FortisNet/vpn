import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/directory.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:material_ui/material_ui.dart';

const first = RegisteredNode('a', 'London, UK', '192.0.2.1', 1, true);
const second = RegisteredNode('b', 'London, UK', '192.0.2.2', 1, true);
const listing = DirectorySnapshot('192.0.2.1', [first, second]);

void main() {
  for (final tablet in [false, true]) {
    testWidgets(
      'first country tap joins an in-flight refresh, tablet=$tablet',
      (t) async {
        t.view.physicalSize = tablet
            ? const Size(1024, 1366)
            : const Size(390, 880);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final response = Completer<DirectorySnapshot>();
        final starts = <String>[];
        var reads = 0;
        final vpn = TabletVpn(
          active: false,
          busy: false,
          connect: starts.add,
          disconnect: () {},
        );
        final atlas = ServerAtlas(
          fetch: () async => ++reads == 1 ? listing : await response.future,
          tablet: tablet ? vpn : null,
          phone: tablet ? null : vpn,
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
        await t.tap(find.byTooltip('Expand United Kingdom'));
        await t.pump();
        await t.tap(find.text('United Kingdom'));
        await t.tap(find.text('United Kingdom'));
        expect(starts, isEmpty);
        response.complete(DirectorySnapshot(first.ip, [second]));
        await t.pumpAndSettle();
        expect(starts, [second.ip]);
        expect(reads, 2);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
    for (final outcome in [
      'ready',
      'offline',
      'withdrawn',
      'stale',
      'expired',
      'reassigned',
      'background',
      'changed',
    ]) {
      testWidgets(
        'switch during ${tablet ? "tablet" : "phone"} refresh: $outcome',
        (t) async {
          t.view.physicalSize = tablet
              ? const Size(1024, 1366)
              : const Size(390, 880);
          t.view.devicePixelRatio = 1;
          addTearDown(t.view.resetPhysicalSize);
          addTearDown(t.view.resetDevicePixelRatio);
          final response = Completer<DirectorySnapshot>();
          var requests = 0;
          final switches = <String>[];
          final current = ValueNotifier(first.ip);
          addTearDown(current.dispose);
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ValueListenableBuilder<String>(
                  valueListenable: current,
                  builder: (_, ip, child) {
                    final vpn = TabletVpn(
                      active: true,
                      busy: false,
                      gateway: ip,
                      connect: (_) => fail('reconnected'),
                      disconnect: () => fail('disconnected'),
                      switchTo: switches.add,
                    );
                    final atlas = ServerAtlas(
                      fetch: () async =>
                          ++requests == 3 ? response.future : listing,
                      tablet: tablet ? vpn : null,
                      phone: tablet ? null : vpn,
                      devicePanel: const SizedBox(),
                    );
                    return tablet ? atlas : SingleChildScrollView(child: atlas);
                  },
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          await t.tap(find.byTooltip('Expand United Kingdom'));
          await t.pumpAndSettle();
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await t.pump();
          expect(requests, 3);
          final button = find.text('Switch').last;
          await t.ensureVisible(button);
          await t.tap(button);
          await t.tap(button);
          await t.pump();
          expect(switches, isEmpty);
          final checking = find
              .widgetWithText(tablet ? FilledButton : TextButton, 'Checking…')
              .last;
          expect(t.widget<ButtonStyleButton>(checking).onPressed, isNull);
          if (outcome == 'background') {
            t.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          }
          if (outcome == 'changed') {
            current.value = second.ip;
            await t.pump();
          }
          if (outcome == 'offline') {
            response.completeError(Exception('offline'));
          } else {
            response.complete(switch (outcome) {
              'withdrawn' => const DirectorySnapshot('192.0.2.1', [first]),
              'stale' => DirectorySnapshot(first.ip, [first, second.savedCopy]),
              'expired' => const DirectorySnapshot('192.0.2.1', [
                first,
                RegisteredNode('b', 'London, UK', '192.0.2.2', 30, true),
              ]),
              'reassigned' => const DirectorySnapshot('192.0.2.1', [
                first,
                RegisteredNode('b', 'London, UK', '192.0.2.3', 1, true),
              ]),
              _ => listing,
            });
          }
          await t.pumpAndSettle();
          expect(switches, outcome == 'ready' ? [second.ip] : isEmpty);
          if (outcome == 'ready') expect(requests, 3);
          await t.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
}
