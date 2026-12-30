import 'package:flutter_test/flutter_test.dart';
import 'package:fortis_vpn/tunnel_status.dart';

/// The screen's memory between snapshots, as `_AndroidLabState.refresh`
/// keeps it: a repeated identity changes nothing, anything else drops the
/// proof, and an unreadable snapshot shows an error over the last state.
class Screen {
  Screen({this.managed = true, this.protection = ProtectionLevel.optional});
  final bool managed;
  ProtectionLevel protection;
  RouteState state = RouteState.down;
  AndroidSnapshot? last;
  bool? verified;
  bool error = false;
  final lines = <String>[];

  AndroidTunnelView get view => AndroidTunnelView(
    state: state,
    protection: protection,
    managed: managed,
    verified: verified,
    gatewayIP: last?.peer,
  );
  bool get hasExitProof => !error && view.exitVerified;
  String get line => error ? 'VPN status unavailable' : view.statusLine();

  void feed(String? raw) {
    final next = AndroidSnapshot.parse(raw, managed: managed);
    if (!next.valid) {
      error = true;
      verified = null;
      last = null;
    } else if (error ||
        next.identity != last?.identity ||
        next.peer != last?.peer) {
      error = false;
      verified = null;
      last = next;
      state = next.state;
    }
    lines.add(line);
    // Exit verification needs a readable active
    // snapshot that names its association and gateway.
    if (hasExitProof) {
      expect(next.proven, isTrue, reason: '$raw');
      expect(next.state, RouteState.active, reason: '$raw');
    }
  }

  /// The independent exit check finished for the current snapshot.
  void prove() {
    if (!error && state == RouteState.active && last?.proven == true) {
      verified = true;
    }
    lines.add(line);
  }
}

const peer = '192.0.2.1';
const connected = 'VPN connected';
const protected = 'Protected · Verified exit · $peer';
String live(int association, [int elapsed = 1]) =>
    'active/$association/aes128/$elapsed/10/20/$peer/q:0:4';

void main() {
  test(
    'counter session is optional, separate from gateway proof and metrics',
    () {
      const id = '63fdf35a-d70a-44a1-b54f-1dfd899d34a0';
      const raw = 'active/1/aes128/2/10/20/192.0.2.1/q:0:2/metrics/1/2/3';
      final status = AndroidSnapshot.parse('$raw/session:$id', managed: true);
      expect(status.counterSession, id);
      expect(status.metrics, ['1', '20', '10', '2', '3', 'q:0:2']);
      expect(status.peer, '192.0.2.1');
      expect(
        AndroidSnapshot.parse('$raw/session:bad', managed: true).valid,
        isFalse,
      );
      expect(
        IosStatus.parse('connected 192.0.2.1 a session:bad').routed,
        isFalse,
      );
    },
  );
  group('Android snapshot', () {
    test('every native state maps to exactly one route state', () {
      const native = {
        'down': RouteState.down,
        'permission': RouteState.permission,
        'denied': RouteState.denied,
        'opening': RouteState.opening,
        'active': RouteState.active,
        'reconnecting': RouteState.reconnecting,
        'blocked': RouteState.blocked,
        'accessRejected': RouteState.accessRejected,
        'invalidCredentials': RouteState.invalidCredentials,
        'networkRetry': RouteState.networkRetry,
        'failed': RouteState.failed,
        'revoked': RouteState.revoked,
      };
      expect(native.values.toSet(), RouteState.values.toSet());
      for (final managed in [false, true]) {
        for (final entry in native.entries) {
          final snapshot = AndroidSnapshot.parse(entry.key, managed: managed);
          expect(snapshot.valid, isTrue, reason: entry.key);
          expect(snapshot.state, entry.value);
          expect(snapshot.identity, entry.key);
          expect(snapshot.proven, isFalse, reason: entry.key);
        }
      }
    });

    test('running, disconnected and routed partition the states', () {
      for (final state in RouteState.values) {
        expect(state.running, isNot(state.disconnected), reason: state.name);
        if (state.routed) expect(state.running, isTrue, reason: state.name);
      }
      expect(RouteState.values.where((state) => state.disconnected), [
        RouteState.down,
        RouteState.denied,
        RouteState.failed,
        RouteState.revoked,
      ]);
      expect(RouteState.permission.routed, isFalse);
      expect(RouteState.opening.routed, isFalse);
    });

    test('snapshots from the widget tests keep their meaning', () {
      var s = AndroidSnapshot.parse(
        'active/1/aes128/2/40/60/q:31:12/metrics/2000000000/120000/11534336',
        managed: false,
      );
      expect(s.state, RouteState.active);
      expect(s.association, 1);
      expect(s.cipher, 'AES-128-GCM');
      expect(s.identity, 'active/1/aes128');
      expect((s.usage!.elapsed, s.usage!.upload, s.usage!.download), (
        2,
        40,
        60,
      ));
      expect(s.metrics, ['2000000000', '60', '40', '120000', '11534336', 'q:31:12']);
      expect(s.proven, isTrue);

      s = AndroidSnapshot.parse(
        'active/1/aes128/1/10/20/metrics/1000000000/100000/10485760',
        managed: false,
      );
      expect(s.metrics, ['1000000000', '20', '10', '100000', '10485760']);

      s = AndroidSnapshot.parse('active/10/aes128/59/1024/1048576', managed: false);
      expect(s.usage!.download, 1048576);
      expect(s.metrics, isNull);

      for (final entry in const {
        'active/7': null,
        'active/1/gatewayAegis128l': 'AEGIS-128L',
        'active/1/aegis128l': 'AEGIS-128L · Lab',
        'active/2/chacha': 'ChaCha20-Poly1305',
      }.entries) {
        s = AndroidSnapshot.parse(entry.key, managed: false);
        expect(s.valid, isTrue, reason: entry.key);
        expect(s.cipher, entry.value);
        expect(s.identity, entry.key);
        expect(s.usage, isNull);
      }
    });

    test('a managed snapshot names its gateway', () {
      // The shape FortisService.snapshot() builds.
      final s = AndroidSnapshot.parse(live(4, 9), managed: true);
      expect(s.peer, peer);
      expect(s.association, 4);
      expect(s.identity, 'active/4/aes128');
      expect(s.usage!.elapsed, 9);
      expect(s.proven, isTrue);
      final metered = AndroidSnapshot.parse(
        'active/4/aes128/9/10/20/$peer/q:0:4/metrics/1/2/3',
        managed: true,
      );
      expect(metered.peer, peer);
      expect(metered.metrics, ['1', '20', '10', '2', '3', 'q:0:4']);
      // The lab suite is not accepted from a managed device.
      expect(AndroidSnapshot.parse('active/1/aegis128l', managed: true).valid, isFalse);
      // The lab build has no gateway field to read.
      expect(AndroidSnapshot.parse(live(4), managed: false).valid, isFalse);
    });

    test('active without its proof is never a verifiable tunnel', () {
      for (final raw in ['active', 'active/3', 'active/3/aes128', 'active/3/aes128/1/2/3']) {
        final s = AndroidSnapshot.parse(raw, managed: true);
        expect(s.valid, isTrue, reason: raw);
        expect(s.peer, isNull);
        expect(s.proven, isFalse, reason: raw);
        // Even a positive check cannot turn it into "Protected".
        final view = AndroidTunnelView(
          state: s.state,
          managed: true,
          verified: true,
          gatewayIP: s.peer,
        );
        expect(view.exitVerified, isFalse);
        expect(view.statusLine(), 'Exit IP unverified');
      }
      expect(AndroidSnapshot.parse('active', managed: false).proven, isFalse);
    });

    test('unknown, empty, malformed and truncated input fails safe', () {
      const bad = [
        null,
        '',
        ' ',
        '/',
        'q:1:2',
        'Active',
        'ACTIVE/1/aes128',
        ' active',
        'active ',
        'active\n',
        'connected',
        'protected',
        'verified',
        'active/',
        'active/0',
        'active/-1',
        'active/x',
        'active/1/',
        'active/1/unknown',
        'active/1/aes128/',
        'active/1/aes128/1',
        'active/1/aes128/1/10',
        'active/1/aes128/1/10/',
        'active/1/aes128/1/-1/0',
        'active/1/aes128/1/10/x',
        'active/1/aes128/1/10/20/',
        'active/1/aes128/1/10/20/gateway',
        'active/1/aes128/1/10/20/2001:db8::1',
        'active/1/aes128/1/10/20/192.0.2',
        'active/1/aes128/1/10/20/$peer/extra',
        'active/1/aes128/1/10/20/metrics/1/2',
        'active//aes128',
        'down/1',
        'down/extra',
        'blocked/1/aes128',
        'revoked/1',
        'revoked/',
        'reconnecting/active',
        'active/1/aes128/1/10/20/$peer/q:0:4/metrics/1/2/3/4',
        '\u0000',
        'null',
      ];
      for (final managed in [false, true]) {
        for (final raw in bad) {
          final s = AndroidSnapshot.parse(raw, managed: managed);
          expect(s.valid, isFalse, reason: '$raw');
          expect(s.state, RouteState.failed);
          expect(s.routed, isFalse);
          expect(s.proven, isFalse);
          expect(s.peer, isNull);
          expect(s.usage, isNull);
          expect(s.cipher, isNull);
          for (final protection in ProtectionLevel.values) {
            expect(mayClaimBlockedOutside(s.state, protection), isFalse);
          }
        }
      }
    });

    test('every prefix of a full snapshot is safe', () {
      const full = 'active/12/aes128/30/1000/2000/$peer/q:0:4/metrics/1/2/3';
      for (var end = 0; end < full.length; end++) {
        final s = AndroidSnapshot.parse(full.substring(0, end), managed: true);
        // A cut can leave a shorter readable snapshot, never a gateway that
        // the full one did not name.
        if (s.peer != null) expect(s.peer, peer);
        if (!s.valid) expect(s.proven, isFalse);
        if (s.valid) expect(s.state, RouteState.active);
      }
    });
  });

  group('protection', () {
    test('every Android answer maps to its level', () {
      const native = {
        'continuous': ProtectionLevel.continuous,
        'blockedOutside': ProtectionLevel.blockedOutside,
        'alwaysOn': ProtectionLevel.alwaysOn,
        'optional': ProtectionLevel.optional,
        'interrupted': ProtectionLevel.interrupted,
        'unknown': ProtectionLevel.unknown,
      };
      expect(native.values.toSet(), ProtectionLevel.values.toSet());
      native.forEach((name, level) => expect(ProtectionLevel.parse(name), level));
      for (final raw in [null, '', 'Continuous', 'continuous ', 'lockdown', 'true', 'active']) {
        expect(ProtectionLevel.parse(raw), ProtectionLevel.unknown, reason: '$raw');
      }
    });

    test('blocking outside the tunnel needs a held route and lockdown', () {
      const routed = {
        RouteState.active,
        RouteState.reconnecting,
        RouteState.blocked,
        RouteState.accessRejected,
        RouteState.invalidCredentials,
        RouteState.networkRetry,
      };
      const lockdown = {ProtectionLevel.continuous, ProtectionLevel.blockedOutside};
      for (final state in RouteState.values) {
        for (final protection in ProtectionLevel.values) {
          expect(
            mayClaimBlockedOutside(state, protection),
            routed.contains(state) && lockdown.contains(protection),
            reason: '${state.name} ${protection.name}',
          );
          expect(
            AndroidTunnelView(state: state, protection: protection).blockedOutside,
            mayClaimBlockedOutside(state, protection),
          );
        }
      }
    });

    test('the settings line never overstates Android blocking', () {
      for (final protection in ProtectionLevel.values) {
        final line = AndroidTunnelView(
          state: RouteState.active,
          protection: protection,
        ).protectionLine;
        expect(
          line.contains('blocking is enabled') || line.contains('blocking are enabled'),
          protection.lockdown,
          reason: protection.name,
        );
      }
    });
  });

  group('Android status line', () {
    test('verification alone never promises Android blocking', () {
      for (final policy in ProtectionLevel.values) {
        final view = AndroidTunnelView(state: RouteState.active,
            managed: true, verified: true, gatewayIP: peer, protection: policy);
        expect(view.exitVerified, isTrue);
        expect(view.statusLine(hideIp: true),
            'VPN connected');
      }
    });

    test('only a verified managed exit says VPN connected', () {
      for (final state in RouteState.values) {
        for (final managed in [false, true]) {
          for (final verified in [null, false, true]) {
            for (final gateway in [null, peer]) {
              final view = AndroidTunnelView(
                state: state,
                managed: managed,
                verified: verified,
                gatewayIP: gateway,
                protection: ProtectionLevel.continuous,
              );
              final expected =
                  state == RouteState.active &&
                  managed &&
                  verified == true &&
                  gateway != null;
              expect(view.exitVerified, expected);
              expect(view.statusLine().contains('Protected'), isFalse);
              expect(view.statusLine(hideIp: true) == 'VPN connected', expected);
            }
          }
        }
      }
    });

    test('revoked is not protected and offers a reconnect', () {
      for (final protection in ProtectionLevel.values) {
        final view = AndroidTunnelView(
          state: RouteState.revoked,
          protection: protection,
          managed: true,
          verified: true,
          gatewayIP: peer,
        );
        expect(view.exitVerified, isFalse);
        expect(view.running, isFalse);
        expect(view.disconnected, isTrue);
        expect(view.blockedOutside, isFalse);
        expect(
          view.statusLine(),
          'Protection turned off by Android or another VPN app · Reconnect',
        );
      }
    });

    test('an interrupted tunnel is reported only while down', () {
      const interrupted = ProtectionLevel.interrupted;
      expect(
        const AndroidTunnelView(state: RouteState.down, protection: interrupted).statusLine(),
        'Protection interrupted · Reconnect',
      );
      expect(const AndroidTunnelView(state: RouteState.down).statusLine(), 'Disconnected');
      expect(
        const AndroidTunnelView(state: RouteState.opening, protection: interrupted).statusLine(),
        'Authenticating gateway…',
      );
    });
  });

  group('Android scenarios', () {
    test('Wi-Fi drops and returns', () {
      final screen = Screen()
        ..feed('down')
        ..feed('permission')
        ..feed('opening')
        ..feed(live(1))
        ..prove()
        ..feed(live(1, 2))
        ..feed('networkRetry')
        ..feed('reconnecting')
        ..feed(live(2))
        ..prove();
      expect(screen.lines, [
        'Disconnected',
        'Waiting for Android permission',
        'Authenticating gateway…',
        'Checking exit IP…',
        connected,
        connected,
        'Service unreachable · Retrying · VPN traffic paused',
        'Reconnecting · VPN traffic paused',
        'Checking exit IP…',
        connected,
      ]);
    });

    test('a missed reconnect still drops the proof', () {
      // The poll never saw the outage: only the association changed.
      final screen = Screen()
        ..feed(live(1))
        ..prove()
        ..feed(live(2));
      expect(screen.lines, ['Checking exit IP…', connected, 'Checking exit IP…']);
      expect(screen.hasExitProof, isFalse);
    });

    test('Wi-Fi drops and never returns', () {
      final screen = Screen()
        ..feed(live(1))
        ..prove()
        ..feed('reconnecting')
        ..feed('networkRetry')
        ..feed('reconnecting')
        ..feed('blocked')
        ..feed('blocked')
        ..prove();
      expect(screen.lines.sublist(2), [
        'Reconnecting · VPN traffic paused',
        'Service unreachable · Retrying · VPN traffic paused',
        'Reconnecting · VPN traffic paused',
        'Gateway lost · VPN traffic paused',
        'Gateway lost · VPN traffic paused',
        'Gateway lost · VPN traffic paused',
      ]);
      expect(screen.view.running, isTrue);
      expect(screen.hasExitProof, isFalse);
      // Without lockdown the app may not say Android blocks the bypass.
      expect(screen.view.blockedOutside, isFalse);
      screen.protection = ProtectionLevel.continuous;
      expect(screen.view.blockedOutside, isTrue);
    });

    test('access rejected or credentials refused mid-session', () {
      for (final entry in const {
        'accessRejected': 'Access denied · VPN traffic paused',
        'invalidCredentials': 'Verification failed · VPN traffic paused',
      }.entries) {
        final screen = Screen()
          ..feed(live(1))
          ..prove()
          ..feed(entry.key)
          ..prove();
        expect(screen.lines, ['Checking exit IP…', connected, entry.value, entry.value]);
        expect(screen.hasExitProof, isFalse);
        expect(screen.view.running, isTrue);
      }
    });

    test('consent revoked while active', () {
      final screen = Screen(protection: ProtectionLevel.continuous)
        ..feed(live(1))
        ..prove()
        ..feed('revoked')
        ..prove();
      const revoked = 'Protection turned off by Android or another VPN app · Reconnect';
      expect(screen.lines, ['Checking exit IP…', connected, revoked, revoked]);
      expect(screen.hasExitProof, isFalse);
      expect(screen.view.running, isFalse);
      expect(screen.view.blockedOutside, isFalse);
      // The normal way back: permission, handshake, a new association.
      screen
        ..feed('permission')
        ..feed('opening')
        ..feed(live(2));
      expect(screen.hasExitProof, isFalse);
      screen.prove();
      expect(screen.lines.last, connected);
    });

    test('process restarted', () {
      final screen = Screen()
        ..feed(live(5))
        ..prove()
        ..feed('down')
        ..feed('opening')
        ..feed(live(1))
        ..prove();
      expect(screen.lines, [
        'Checking exit IP…',
        connected,
        'Disconnected',
        'Authenticating gateway…',
        'Checking exit IP…',
        connected,
      ]);
      // After a kill Android reports the interruption with the down state.
      final killed = Screen(protection: ProtectionLevel.interrupted)..feed('down');
      expect(killed.lines, ['Protection interrupted · Reconnect']);
    });

    test('duplicated and out-of-order snapshots', () {
      final screen = Screen()
        ..feed(live(3))
        ..feed(live(3))
        ..prove()
        ..feed(live(3, 2))
        ..feed(live(3, 2));
      expect(screen.hasExitProof, isTrue);
      // A late snapshot of the previous association is a different session.
      screen.feed(live(2, 40));
      expect(screen.hasExitProof, isFalse);
      screen.feed(live(3, 3));
      expect(screen.hasExitProof, isFalse);
      screen.prove();
      expect(screen.hasExitProof, isTrue);
      // A late outage report between two live ones drops the proof as well.
      screen
        ..feed('reconnecting')
        ..feed('reconnecting')
        ..feed(live(3, 4));
      expect(screen.lines.last, 'Checking exit IP…');
      // The gateway changed under the same association.
      screen
        ..prove()
        ..feed('active/3/aes128/5/10/20/192.0.2.2');
      expect(screen.hasExitProof, isFalse);
    });

    test('garbage between two live snapshots', () {
      for (final raw in [null, '', 'active/3/aes128/1/10', 'active/3/unknown', 'protected']) {
        final screen = Screen()
          ..feed(live(3))
          ..prove()
          ..feed(raw);
        expect(screen.lines.last, 'VPN status unavailable', reason: '$raw');
        expect(screen.hasExitProof, isFalse);
        screen.feed(live(3));
        expect(screen.lines.last, 'Checking exit IP…');
        expect(screen.hasExitProof, isFalse);
      }
    });

    test('active without a gateway never becomes Protected', () {
      final screen = Screen()
        ..feed('active')
        ..prove()
        ..feed('active/1/aes128')
        ..prove()
        ..feed('active/1/aes128/1/10/20')
        ..prove();
      expect(screen.lines.toSet(), {'Checking exit IP…'});
      expect(screen.hasExitProof, isFalse);
    });
  });

  group('iOS status', () {
    test('every native string maps to exactly one state', () {
      const native = {
        'simulatorUnavailable': IosTunnelState.simulatorUnavailable,
        'connected': IosTunnelState.connected,
        'recovering': IosTunnelState.recovering,
        'connecting': IosTunnelState.connecting,
        'disconnecting': IosTunnelState.disconnecting,
        'disconnected': IosTunnelState.disconnected,
        'installed': IosTunnelState.installed,
        'unconfigured': IosTunnelState.unconfigured,
        'invalid': IosTunnelState.invalid,
        'denied': IosTunnelState.denied,
        'wrongGateway': IosTunnelState.wrongGateway,
        'failed': IosTunnelState.failed,
        'busy': IosTunnelState.busy,
        'enrollmentFailed': IosTunnelState.enrollmentFailed,
        'forgotten': IosTunnelState.forgotten,
        'cleanupFailed': IosTunnelState.cleanupFailed,
        'removalFailed': IosTunnelState.removalFailed,
      };
      // The derived states are never read from a status string.
      const derived = {
        IosTunnelState.accessRejected,
        IosTunnelState.invalidCredentials,
        IosTunnelState.revoked,
      };
      expect(
        {...native.values, ...derived, IosTunnelState.unknown},
        IosTunnelState.values.toSet(),
      );
      for (final state in derived) {
        expect(IosStatus.parse(state.name).state, IosTunnelState.unknown);
      }
      native.forEach((name, state) {
        final status = IosStatus.parse(name);
        expect(status.state, state);
        expect(status.peer, isNull);
        expect(status.routed, isFalse);
      });
      expect(IosTunnelState.values.where((s) => IosStatus.parse(s.name).active), [
        IosTunnelState.connected,
        IosTunnelState.recovering,
        IosTunnelState.connecting,
        IosTunnelState.disconnecting,
      ]);
      expect(IosStatus.parse('disconnected').observed, isTrue);
      expect(IosStatus.parse('installed').observed, isTrue);
      expect(IosStatus.parse('unconfigured').observed, isFalse);
    });

    test('strings from the widget tests keep their meaning', () {
      var status = IosStatus.parse(
        'connected 192.0.2.1 session1 1000000000 1000000 500000 10100 1048576 20200 2097152 q:31:12',
      );
      expect(status.routed, isTrue);
      expect(status.peer, '192.0.2.1');
      expect(status.association, 'session1');
      expect(status.metrics, [
        '1000000000',
        '1000000',
        '500000',
        '10100',
        '1048576',
        '20200',
        '2097152',
        'q:31:12',
      ]);
      status = IosStatus.parse('connected 192.0.2.1');
      expect((status.peer, status.association, status.metrics), ('192.0.2.1', null, null));
      status = IosStatus.parse('recovering 192.0.2.1');
      expect(status.state, IosTunnelState.recovering);
      expect(status.peer, isNull);
      expect(status.statusLine(), startsWith('Traffic paused.'));
    });

    test('unknown, empty and malformed strings are not protected', () {
      for (final raw in [
        null,
        '',
        ' ',
        'Connected',
        'connected\n',
        ' connected',
        'protected',
        'revoked',
        'accessRejected',
        'invalidCredentials',
        'superseded',
        'active',
        'unknown',
        'disconnected 192.0.2.1',
        '{"device":"public"}',
      ]) {
        final status = IosStatus.parse(raw);
        expect(status.state, IosTunnelState.unknown, reason: '$raw');
        expect(status.active, isFalse);
        expect(status.observed, isFalse);
        expect(status.routed, isFalse);
        expect(
          status.statusLine(gatewayIP: peer, verifiedPeer: peer),
          'Unable to read the iOS VPN status.',
        );
      }
    });

    test('a connected tunnel without a readable gateway stays unverified', () {
      for (final raw in ['connected', 'connected ', 'connected  session1', 'connected gateway session1 0 0 0', 'connected 192.0.2']) {
        final status = IosStatus.parse(raw);
        expect(status.state, IosTunnelState.connected, reason: raw);
        expect(status.active, isTrue);
        expect(status.routed, isFalse, reason: raw);
        expect(status.peer, isNull);
        expect(status.metrics, isNull);
        expect(
          status.statusLine(gatewayIP: status.peer, verifiedPeer: null),
          'iOS reported a connected tunnel. Traffic has not been verified.',
        );
      }
    });

    test('only a connected tunnel with a matching proof says Protected', () {
      for (final state in IosTunnelState.values) {
        final status = IosStatus.parse(
          state == IosTunnelState.connected ? 'connected $peer s' : state.name,
        );
        for (final verified in [null, peer, '192.0.2.2']) {
          expect(
            status.statusLine(gatewayIP: status.peer, verifiedPeer: verified).contains('Protected'),
            state == IosTunnelState.connected && verified == peer,
            reason: '${state.name} $verified',
          );
        }
      }
    });

    test('every start failure code maps to its reason', () {
      const codes = {
        1: IosStartFailure.leaseFailed,
        2: IosStartFailure.handshakeFailed,
        3: IosStartFailure.setupTimeout,
        4: IosStartFailure.networkSettingsFailed,
        5: IosStartFailure.accessRejected,
        6: IosStartFailure.credentialsInvalid,
      };
      expect({...codes.values, IosStartFailure.unknown}, IosStartFailure.values.toSet());
      codes.forEach((code, reason) {
        expect(IosStartFailure.parse(code), reason);
        expect(reason.terminal, code >= 5);
      });
      for (final code in [null, 0, -1, 7, 255, 5.0, '5', '6', true, [5], {'code': 6}]) {
        final reason = IosStartFailure.parse(code);
        expect(reason, IosStartFailure.unknown, reason: '$code');
        expect(reason.terminal, isFalse);
      }
    });

    test('every protection answer maps to its configuration', () {
      const wanted = {
        'absent': false,
        'idle': false,
        'ready': true,
        'disabled': true,
        'removed': true,
        'altered': true,
      };
      expect(
        {...wanted.keys, 'unknown'},
        IosConfiguration.values.map((value) => value.name).toSet(),
      );
      for (final entry in wanted.entries) {
        for (final onDemand in [0, 1]) {
          for (final reconnect in [0, 1]) {
            final p = IosProtection.parse(
              '${entry.key} wanted:${entry.value ? 1 : 0} onDemand:$onDemand reconnect:$reconnect',
            );
            expect(p.configuration.name, entry.key);
            expect(p.wanted, entry.value);
            expect(p.onDemand, onDemand == 1);
            expect(p.reconnect, reconnect == 1);
            expect(
              p.withdrawn,
              const {'disabled', 'removed', 'altered'}.contains(entry.key),
            );
          }
        }
      }
    });

    test('a malformed protection answer is unknown', () {
      for (final raw in [
        null,
        '',
        ' ',
        'ready',
        'removed',
        'removed wanted:1',
        'removed wanted:1 onDemand:0',
        'removed wanted:1 onDemand:0 reconnect:',
        'removed wanted:1 onDemand:0 reconnect:1 extra:1',
        'removed  wanted:1 onDemand:0 reconnect:1',
        ' removed wanted:1 onDemand:0 reconnect:1',
        'removed wanted:1 onDemand:0 reconnect:1 ',
        'Removed wanted:1 onDemand:0 reconnect:1',
        'unknown wanted:1 onDemand:0 reconnect:1',
        'revoked wanted:1 onDemand:0 reconnect:1',
        'removed wanted:2 onDemand:0 reconnect:1',
        'removed wanted:true onDemand:0 reconnect:1',
        'removed wanted:1:1 onDemand:0 reconnect:1',
        'removed wanted onDemand:0 reconnect:1',
        'removed onDemand:0 wanted:1 reconnect:1',
        'removed wanted:1 ondemand:0 reconnect:1',
        'removed wanted:1 wanted:1 wanted:1',
        // The configuration contradicts wanted.
        'removed wanted:0 onDemand:0 reconnect:1',
        'ready wanted:0 onDemand:1 reconnect:1',
        'idle wanted:1 onDemand:0 reconnect:1',
        'absent wanted:1 onDemand:0 reconnect:1',
        'disconnected',
        'connected 192.0.2.1 s1',
      ]) {
        final p = IosProtection.parse(raw);
        expect(p.configuration, IosConfiguration.unknown, reason: '$raw');
        expect(p.withdrawn, isFalse);
        expect((p.wanted, p.onDemand, p.reconnect), (false, false, false));
      }
    });

    test('only a tunnel that is down is explained', () {
      final removed = IosProtection.parse('removed wanted:1 onDemand:0 reconnect:1');
      final ready = IosProtection.parse('ready wanted:1 onDemand:1 reconnect:1');
      for (final state in IosTunnelState.values) {
        final status = IosStatus.parse(
          state == IosTunnelState.connected ? 'connected $peer s' : state.name,
        );
        final down = const {
          IosTunnelState.disconnected,
          IosTunnelState.installed,
        }.contains(status.state);
        for (final failure in [null, ...IosStartFailure.values]) {
          for (final protection in [null, IosProtection.unknown, ready, removed]) {
            final result = status.explained(protection: protection, failure: failure);
            final expected = !down
                ? status.state
                : protection == removed
                ? IosTunnelState.revoked
                : failure == IosStartFailure.accessRejected
                ? IosTunnelState.accessRejected
                : failure == IosStartFailure.credentialsInvalid
                ? IosTunnelState.invalidCredentials
                : status.state;
            expect(result.state, expected, reason: '${state.name} $failure');
            expect(result.peer, status.peer);
            if (result.state != status.state) {
              expect(result.active, isFalse);
              expect(result.routed, isFalse);
              // Connect stays offered.
              expect(result.observed, isTrue);
              expect(
                result.statusLine(gatewayIP: peer, verifiedPeer: peer),
                isNot(contains('Protected')),
              );
            }
          }
        }
      }
      String line(String protection) => IosStatus.parse('installed')
          .explained(protection: IosProtection.parse(protection))
          .statusLine();
      for (final state in ['removed', 'disabled', 'altered']) {
        expect(
          line('$state wanted:1 onDemand:0 reconnect:1'),
          'Protection turned off in iOS Settings · Reconnect',
        );
      }
      expect(line('ready wanted:1 onDemand:1 reconnect:1'), startsWith('Device profile saved'));
      expect(line('garbage'), startsWith('Device profile saved'));
      final refused = IosStatus.parse('disconnected');
      expect(
        refused.explained(failure: IosStartFailure.accessRejected).statusLine(),
        'Access denied',
      );
      expect(
        refused.explained(failure: IosStartFailure.credentialsInvalid).statusLine(),
        'Verification failed',
      );
    });

    test('Wi-Fi drops and returns', () {
      String? gateway, verified;
      final lines = <String>[];
      for (final raw in [
        'disconnected',
        'connecting',
        'connected $peer s1',
        'connected $peer s1 +proof',
        'recovering $peer',
        'recovering',
        'connected $peer s2',
        'garbage',
        'disconnected',
      ]) {
        final proof = raw.endsWith(' +proof');
        final status = IosStatus.parse(proof ? raw.substring(0, raw.length - 7) : raw);
        // As the widget does: no gateway, or a new association, no proof.
        if (status.peer == null || !proof) verified = null;
        gateway = status.peer;
        if (proof) verified = gateway;
        final line = status.statusLine(gatewayIP: gateway, verifiedPeer: verified);
        if (line.contains('Protected')) expect(status.routed, isTrue);
        lines.add(line);
      }
      expect(lines, [
        'Disconnected',
        'Connecting or restoring the tunnel…',
        'Checking exit IP…',
        protected,
        startsWith('Traffic paused.'),
        startsWith('Traffic paused.'),
        'Checking exit IP…',
        'Unable to read the iOS VPN status.',
        'Disconnected',
      ]);
    });
  });
}
