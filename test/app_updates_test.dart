import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/Service/app_updates.dart';
import 'package:fortis_vpn/account.dart';
import 'package:fortis_vpn/dashboard_notice.dart';
import 'package:fortis_vpn/mobile_dashboard.dart';
import 'package:material_ui/material_ui.dart';

import 'mobile_continuity_test.dart' show directory;

Map<String, dynamic> policy(String status, {int revision = 1}) => {
  'platform': 'ios',
  'release': '0.1.1+9',
  'revision': revision,
  'destination': 'store',
  'status': status,
  'target': status == 'current' ? null : '0.1.1+10',
};

void main() {
  const storage = FlutterSecureStorage();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('policy applies to this install only and links are fixed', () {
    AppUpdate parse(Map<String, dynamic> data, {String platform = 'ios'}) =>
        AppUpdate.parse(data, platform: platform, release: '0.1.1+9');
    final v = policy('required');
    for (final bad in [
      {'target': '0.1.1+9'},
      {'target': '0.1.0+999'},
      {'platform': 'android'},
      {'release': '0.1.1+10'},
      {'destination': 'https://example.org'},
      {'target': '1.2.3+1\n'},
      {'status': 'other'},
    ]) {
      expect(() => parse({...v, ...bad}), throwsFormatException);
    }
    expect(parse(v).link.toString(), 'https://apps.apple.com/app/id6847127023');
    expect(
      parse({
        ...v,
        'platform': 'android',
      }, platform: 'android').link.queryParameters['id'],
      'io.fortisnet.vpn',
    );
    expect(
      parse({
        ...v,
        'platform': 'macos',
        'destination': 'website',
      }, platform: 'macos').link.host,
      'vpn.fortisnet.io',
    );
  });
  test('cached minimum expires and cannot block an upgraded client', () async {
    var now = DateTime.utc(2027);
    AppUpdates monitor([String release = '0.1.1+9']) => AppUpdates(
      () => Future.error(Exception('offline')),
      storage,
      platform: 'ios',
      release: release,
      now: () => now,
    );
    final live = monitor();
    live.accept(policy('required'));
    await Future<void>.delayed(Duration.zero);
    final restored = monitor();
    await restored.refresh();
    expect(restored.blocked, isTrue);
    final updated = monitor('0.1.1+10');
    await updated.refresh();
    expect(updated.blocked, isFalse);
    now = now.add(const Duration(hours: 24));
    await restored.refresh();
    expect(restored.blocked, isFalse);
    expect(restored.notice, isNull);
  });
  test(
    'late responses, suppression, rollback and overlapping checks',
    () async {
      final reply = Completer<Map<String, dynamic>>();
      var calls = 0;
      final updates = AppUpdates(
        () {
          calls++;
          return reply.future;
        },
        storage,
        platform: 'ios',
        release: '0.1.1+9',
      );
      await updates.refresh(withheld: () async => true);
      expect(calls, 0);
      expect(updates.blocked, isFalse);
      final pending = updates.refresh();
      expect(updates.refresh(), same(pending));
      updates.accept(policy('required', revision: 2));
      updates.dismiss();
      reply.complete(policy('current'));
      await pending;
      expect(calls, 1);
      expect(updates.blocked, isTrue);
      expect(updates.notice?.required, isTrue);
      updates.accept(policy('current', revision: 3));
      expect(updates.blocked, isFalse);
      expect(updates.notice?.target, isNull);
    },
  );
  for (final status in ['recommended', 'required']) {
    testWidgets('$status shows the card and preserves disconnect', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.reset);
      int disconnected = 0;
      Uri? opened;
      late AppUpdates updates;
      await t.pumpWidget(
        AccountGate(
          client: AccountClient(),
          withheld: () async => false,
          createUpdates: (vault) => updates = AppUpdates(
            () async => policy(status),
            vault,
            platform: 'ios',
            release: '0.1.1+9',
          ),
          openExternal: (url) async {
            opened = url;
            return true;
          },
          child: MobileDashboard(
            controls: const [],
            fetch: () async => directory,
            tablet: TabletVpn(
              active: true,
              busy: false,
              disconnect: () => disconnected++,
              connect: (_) => fail('unexpected connect'),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(DashboardNotice), findsOneWidget);
      expect(find.textContaining('0.1.1+10'), findsOneWidget);
      final dashboard = t.element(find.byType(MobileDashboard));
      expect(AccountGate.waiting(dashboard), status == 'required');
      if (status == 'required') {
        expect(AccountGate.allowConnection(dashboard), isFalse);
        expect(find.byIcon(Icons.close), findsNothing);
      }
      await t.tap(find.text('Update app'));
      await t.pumpAndSettle();
      expect(opened?.host, 'apps.apple.com');
      await t.tap(find.text('Disconnect').first);
      await t.pumpAndSettle();
      expect(disconnected, 1);
      if (status == 'recommended') {
        await t.tap(find.byIcon(Icons.close));
        await t.pumpAndSettle();
        expect(find.byType(DashboardNotice), findsNothing);
        updates.accept(policy('required', revision: 2));
        await t.pumpAndSettle();
        expect(find.byType(DashboardNotice), findsOneWidget);
      }
      updates.accept(policy('current', revision: 3));
      await t.pumpAndSettle();
      expect(find.byType(DashboardNotice), findsNothing);
      expect(AccountGate.waiting(dashboard), isFalse);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
