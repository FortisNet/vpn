import 'Service/resource_history.dart';
import 'app_stats_footer.dart';
import 'traffic_chart.dart';
import 'diagnostics.dart';
import 'account.dart';
import 'dashboard_notice.dart';
import 'journey_strings.dart';

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'enrollment.dart';
import 'Service/directory.dart';
import 'mobile_dashboard.dart';
import 'tunnel_status.dart';

export 'tunnel_status.dart' show RouteState, TunnelUsage;

class AndroidLab extends StatefulWidget {
  const AndroidLab({
    super.key,
    this.probe = verifyWeb,
    this.checkExit = verifyExit,
  });
  final Future<ExitEvidence> Function(String?) checkExit;
  final Future<bool> Function() probe;
  @override
  State<AndroidLab> createState() => _AndroidLabState();
}

Future<bool> verifyWeb() async {
  final trace = diagnostics.probe();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.headUrl(Uri.https('example.com', '/'));
    request.followRedirects = false;
    trace.sending(request);
    final response = await request.close().timeout(const Duration(seconds: 6));
    trace.responding(response);
    trace.success();
    return response.statusCode == 200;
  } catch (error) {
    trace.failure(error);
    rethrow;
  } finally {
    client.close(force: true);
  }
}

class _AndroidLabState extends State<AndroidLab> with WidgetsBindingObserver {
  static const channel = VpnChannel('fortiswire/android');
  RouteState state = RouteState.down;
  bool? verified;
  final proofAge = Stopwatch();
  Duration get proofLifetime => Duration(seconds: verified == true ? 60 : 10);
  bool quietTraffic = false;
  bool wrongExit = false;
  bool? device;
  bool publicTransport = false;
  bool dual = false;
  String? lastSnapshot, counterSession, historyPeer;
  bool statusKnown = false;
  int generation = 0;
  Timer? timer;
  bool pending = false;
  String? error;
  bool missingProfile = false;
  bool managed = false;
  bool unconfigured = false;
  bool updating = false;
  final invitation = TextEditingController();
  String? enrollmentMessage;

  int enrollmentEpoch = 0;
  void clearEnrollment() {
    enrollmentEpoch++;
    invitation.clear();
    setState(() => enrollmentMessage = null);
  }

  Future<void> showDeviceID() async {
    final page = enrollmentEpoch;
    if (updating || !foreground) return;
    final epoch = lifecycle;
    setState(() => updating = true);
    String? value;
    try {
      value = await channel.invokeMethod<String>('revocationID');
    } catch (_) {
      value = null;
    }
    if (!mounted) return;
    setState(() {
      updating = false;
      if (epoch != lifecycle || page != enrollmentEpoch) return;
      final match = RegExp(r'^([1-9]|[12][0-9]|3[0-2]) ([0-9a-f]{64})$')
          .firstMatch(value ?? '');
      enrollmentMessage = match == null
          ? 'Unable to verify this device profile.'
          : 'Slot ${match[1]}. Share this fingerprint only with your operator for revocation.\n${match[2]}';
    });
  }

  Future<void> updateDevice({bool forget = false}) async {
    if (updating || !foreground) return;
    final epoch = lifecycle;
    final page = enrollmentEpoch;
    final payload = enrollmentRequest(invitation.text);
    if (forget) {
      if (!await AccountGate.canForget(context)) {
        if (mounted) {
          setState(
            () => enrollmentMessage = 'This key is used for account access. Device removal is unavailable.',
          );
        }
        return;
      }
      if (!mounted ||
          updating ||
          epoch != lifecycle ||
          page != enrollmentEpoch) {
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            JourneyStrings.of(context).localize('Remove device credentials?'),
          ),
          content: Text(
            JourneyStrings.of(context).localize(
              'This deletes your local signing key and VPN profile. Ask the operator to revoke the device on the gateway.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(JourneyStrings.of(context).localize('Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(JourneyStrings.of(context).localize('Remove')),
            ),
          ],
        ),
      );
      if (!mounted ||
          confirmed != true ||
          epoch != lifecycle ||
          page != enrollmentEpoch) {
        return;
      }
      if (!await AccountGate.canForget(context) ||
          !mounted ||
          epoch != lifecycle ||
          page != enrollmentEpoch ||
          updating) {
        return;
      }
    }
    setState(() {
      updating = true;
      invitation.clear();
      enrollmentMessage = null;
    });
    bool ok = false;
    try {
      ok =
          await channel.invokeMethod<String>(
            forget ? 'forget' : 'enroll',
            forget ? null : payload,
          ) ==
          'ok';
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      updating = false;
      device = null;
      missingProfile = false;
      if (epoch == lifecycle && page == enrollmentEpoch) {
        enrollmentMessage = !ok
            ? forget
                  ? 'Could not remove device credentials. Check the device profile before retrying.'
                  : 'Device update failed. Check your invitation and network.'
            : forget
            ? 'Local credentials removed.'
            : 'Device enrolled. Connect when ready.';
      }
    });
    if (foreground) unawaited(refresh('status'));
  }

  bool foreground = true;
  String? queued, queuedIP, gatewayIP, switchMessage;
  bool switching = false;
  String? targetIP;
  bool preparing = false;

  ConnectionStep? get progress {
    if (preparing) return ConnectionStep.preparing;
    if (!foreground || error != null) return null;
    if (switching && targetIP != gatewayIP) return ConnectionStep.switching;
    return switch (state) {
      RouteState.permission => ConnectionStep.permission,
      RouteState.opening => ConnectionStep.handshake,
      RouteState.reconnecting ||
      RouteState.networkRetry => ConnectionStep.recovering,
      RouteState.active when managed && verified == null && !switching =>
        ConnectionStep.verifying,
      _ => null,
    };
  }

  int switchID = 0;

  ProtectionLevel? policy;
  DateTime? lastAdmission;
  int policyRequest = 0;
  Future<void> readProtection() async {
    if (!AccountGate.present(context)) return;
    final request = ++policyRequest;
    final revision = lifecycle;
    ProtectionLevel? value;
    try {
      value = ProtectionLevel.parse(
        await channel
            .invokeMethod<String>('protectionPolicy')
            .timeout(const Duration(seconds: 2)),
      );
      if (value == ProtectionLevel.interrupted) {
        final t = await channel.invokeMethod<int>('lastAdmission');
        if (t != null && t > 0 && mounted && revision == lifecycle) {
          lastAdmission = DateTime.fromMillisecondsSinceEpoch(t);
        }
      }
    } catch (_) {
      value = null;
    }
    if (mounted &&
        foreground &&
        request == policyRequest &&
        revision == lifecycle &&
        policy != value) {
      setState(() => policy = value);
    }
  }

  Future<void> openVpnSettings() async {
    try {
      if (await channel.invokeMethod<bool>('vpnSettings') == true) return;
    } catch (_) {
      // Device policy or the vendor may restrict the settings screen.
    }
    if (mounted) {
      setState(() => error = 'Open VPN settings in Android Settings.');
    }
  }

  Future<void> switchExit(String target) async {
    if (!AccountGate.allowConnection(context)) return;
    if (!foreground || switching || state != RouteState.active || !managed) {
      return;
    }
    final attempt = ++switchID;
    setState(() {
      switching = true;
      generation++;
      verified = null;
      lastSnapshot = null;
      targetIP = target;
      switchMessage = 'Switching gateways…';
    });
    String? result;
    try {
      result = await channel
          .invokeMethod<String>('switch', {'gateway': target})
          .timeout(const Duration(seconds: 24));
    } catch (_) {
      result = null;
    }
    if (!mounted || switchID != attempt) return;
    setState(() {
      switching = false;
      targetIP = null;
      switchMessage = result == 'switched'
          ? null
          : 'Switch failed. Check the active gateway.';
    });
    lastSnapshot = null;
    await refresh('status');
  }

  void resetSwitch() {
    switchID++;
    gatewayIP = switchMessage = targetIP = null;
    preparing = false;
    switching = false;
  }

  String? cipher;
  final resources = ResourceHistory();
  late final history = TrafficHistory(onResources: resources.record);
  final usage = ValueNotifier<TunnelUsage?>(null);
  int lifecycle = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'profileChanged' && mounted) {
        device = null;
        lifecycle++;
        lastSnapshot = null;
      }
      if ((call.method == 'statusChanged' || call.method == 'profileChanged') &&
          mounted &&
          foreground) {
        if (pending) {
          queued ??= 'status';
        } else {
          await refresh('status');
        }
      }
    });
    syncStatus();
  }

  void syncStatus() {
    timer?.cancel();
    unawaited(readProtection());
    refresh('status');
  }

  void scheduleStatus() {
    timer?.cancel();
    // Native events report transitions. The timer samples visible charts
    // and bounds recovery time if a status event was missed.
    var delay = !managed && !unconfigured
        ? const Duration(milliseconds: 500)
        : error != null
        ? const Duration(seconds: 2)
        : switch (state) {
            RouteState.active => Duration(seconds: quietTraffic ? 10 : 2),
            RouteState.down ||
            RouteState.denied ||
            RouteState.revoked => const Duration(minutes: 1),
            _ => const Duration(seconds: 5),
          };
    if (managed &&
        state == RouteState.active &&
        !switching &&
        verified != null) {
      final remaining = proofLifetime - proofAge.elapsed;
      if (remaining < delay) delay = remaining;
    }
    timer = Timer(delay, () => refresh('status'));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState value) {
    // Android may freeze Dart timers in Doze. Close repeatable sockets
    // before suspension instead of relying on their timeout after wake.
    if (value == AppLifecycleState.paused || value == AppLifecycleState.hidden) {
      abortListings();
      AccountClient.cutReads();
    }
    final resumed = value == AppLifecycleState.resumed;
    if (resumed == foreground) return;
    foreground = resumed;
    policy = null;
    statusKnown = false;
    invitation.clear();
    enrollmentMessage = null;
    device = null;
    lifecycle++;
    resetSwitch();
    generation++;
    timer?.cancel();
    lastSnapshot = null;
    setState(() {
      verified = null;
      cipher = null;
      usage.value = null;
    });
    if (resumed) syncStatus();
  }

  Future<void> refresh(String action, {String? gateway}) async {
    if (action == 'connect' &&
        !AccountGate.allowConnection(
          context,
          resume: () {
            if (mounted &&
                foreground &&
                (state == RouteState.down || state == RouteState.revoked)) {
              refresh('connect', gateway: gateway);
            }
          },
        )) {
      return;
    }
    if (action == 'disconnect' || action == 'connect') resetSwitch();
    if (action == 'connect') {
      abortListings();
      AccountClient.cutReads();
      setState(() {
        preparing = true;
        targetIP = gateway;
        enrollmentMessage = null;
      });
    }
    if (pending) {
      if (action != 'status') {
        queued = action;
        queuedIP = gateway;
      }
      return;
    }
    pending = true;
    final epoch = lifecycle;
    try {
      if (device == null && action != 'disconnect') {
        final scope = await channel
            .invokeMethod<String>('scope')
            .timeout(const Duration(seconds: 3));
        if (!mounted || epoch != lifecycle) return;
        setState(() {
          unconfigured = scope == 'unconfigured';
          managed = scope == 'managed';
          dual = scope == 'dual';
          publicTransport = dual || scope == 'public';
          device = managed || publicTransport || scope == 'device';
        });
      }
      final response = channel.invokeMethod<String>(
        action,
        gateway == null ? null : {'gateway': gateway},
      );
      final name = action == 'status'
          ? await response.timeout(const Duration(seconds: 3))
          : await response;
      if (!mounted || epoch != lifecycle || queued != null) return;
      if (missingProfile && action == 'status' && name == 'down') return;
      missingProfile = false;
      final snapshot = AndroidSnapshot.parse(name, managed: managed);
      if (!snapshot.valid) throw const FormatException();
      statusKnown = true;
      // Settings can change while the exit, counters and tunnel ID stay
      // unchanged. Never reuse a prior session’s blocking guarantee.
      if (snapshot.state != state ||
          snapshot.counterSession != counterSession) {
        policy = null;
        policyRequest++;
      }
      if (managed && snapshot.state.routed) unawaited(readProtection());
      final wasDegraded = history.degraded;
      final metrics = snapshot.metrics;
      if (snapshot.state == RouteState.active) {
        if (counterSession != snapshot.counterSession ||
            historyPeer != snapshot.peer) {
          history.clear();
        }
        historyPeer = snapshot.peer;
        counterSession = snapshot.counterSession;
        if (metrics != null) {
          history.update(metrics, singleProcess: true, session: counterSession);
        }
      } else if (snapshot.state.disconnected) {
        historyPeer = counterSession = null;
        history.clear();
      }
      final peer = snapshot.peer;
      final sample = snapshot.usage;
      // New counters are not a new session. Never repeat HTTPS per poll.
      final identity = '${snapshot.identity}:${snapshot.counterSession}';
      quietTraffic =
          sample != null &&
          lastSnapshot == identity &&
          gatewayIP == peer &&
          sample.upload == usage.value?.upload &&
          sample.download == usage.value?.download &&
          !history.degraded;
      final expired =
          managed &&
          !switching &&
          verified != null &&
          proofAge.elapsed >= proofLifetime;
      if (!preparing &&
          lastSnapshot == identity &&
          gatewayIP == peer &&
          error == null &&
          !expired) {
        // Only quality transitions affect the server directory. Ordinary
        // counters belong to the statistics panel, even within one second.
        usage.value = sample;
        if (wasDegraded != history.degraded) setState(() {});
        return;
      }
      final next = snapshot.state;
      final suite = snapshot.cipher;
      lastSnapshot = identity;
      final current = ++generation;
      setState(() {
        final requested = targetIP;
        if (next != RouteState.active) resetSwitch();
        if (next == RouteState.opening || next == RouteState.permission) {
          targetIP = requested;
        }
        if (!switching && next == RouteState.active) targetIP = null;
        preparing = false;
        gatewayIP = peer;
        state = next;
        cipher = suite;
        usage.value = sample;
        error = null;
        verified = null;
      });
      if (foreground && action != 'disconnect' && state == RouteState.active) {
        unawaited(check(current));
      }
    } catch (e) {
      if (!mounted || epoch != lifecycle) return;
      generation++;
      lastSnapshot = null;
      statusKnown = false;
      setState(() {
        verified = null;
        cipher = null;
        usage.value = null;
        preparing = false;
        targetIP = null;
        missingProfile = e is PlatformException && e.code == 'missing_profile';
        error = missingProfile
            ? (managed || unconfigured
                  ? 'Check device enrollment before connecting'
                  : 'Start the staging launcher first')
            : 'VPN status unavailable';
      });
    } finally {
      pending = false;
      if (mounted && foreground) scheduleStatus();
      final next = queued;
      final address = queuedIP;
      queued = queuedIP = null;
      if (mounted &&
          (next == 'disconnect' ||
              (foreground && (next != null || epoch != lifecycle)))) {
        unawaited(refresh(next ?? 'status', gateway: address));
      }
    }
  }

  Future<void> check(int current) async {
    if (managed) {
      final peer = gatewayIP;
      final evidence = await widget.checkExit(peer);
      if (mounted &&
          current == generation &&
          peer == gatewayIP &&
          foreground &&
          !switching) {
        setState(() {
          proofAge
            ..reset()
            ..start();
          wrongExit = evidence == ExitEvidence.mismatch;
          verified = evidence == ExitEvidence.matched;
        });
      }
      return;
    }
    bool ok;
    try {
      ok = await widget.probe().timeout(const Duration(seconds: 12));
    } catch (_) {
      ok = false;
    }
    if (mounted && current == generation) setState(() => verified = ok);
  }

  @override
  void dispose() {
    resources.dispose();
    channel.setMethodCallHandler(null);
    usage.dispose();
    invitation.dispose();
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final protection = policy ?? ProtectionLevel.unknown;
    final interrupted = protection == ProtectionLevel.interrupted;
    final view = AndroidTunnelView(
      state: state,
      protection: protection,
      managed: managed,
      verified: verified,
      wrongExit: wrongExit,
      gatewayIP: gatewayIP,
    );
    final exitVerified = view.exitVerified;
    AccountGate.reportProtection(
      context,
      exitVerified,
      // Even with lockdown, a shared Android service UID was observed
      // sending outside the tunnel after Doze. Report only what we verified.
      exitOnly: true,
      disconnected: foreground && statusKnown && view.disconnected,
    );
    final running = view.running;
    final message = view.statusLine(
      hideIp: AccountGate.hideIp(context),
      switchMessage: switchMessage,
    );
    final pl = JourneyStrings.of(context).polish;
    return MobileDashboard(
      notice:
          foreground &&
              exitVerified &&
              !view.blockedOutside &&
              AccountGate.present(context)
          ? DashboardNotice(
              kind: NoticeKind.warning,
              message: pl
                  ? 'Niektóre usługi Androida mogą łączyć się poza VPN. W ustawieniach Fortis VPN włącz „VPN zawsze włączony” i „Blokuj połączenia bez VPN”. Blokada działa także po rozłączeniu lub upływie darmowego czasu.'
                  : 'Some Android services may connect outside the VPN. For stronger protection, enable Always-on VPN and Block connections without VPN. This also blocks internet after disconnect or when free time ends.',
              action: (
                label: pl ? 'Ustawienia VPN' : 'Android VPN settings',
                onPressed: openVpnSettings,
              ),
            )
          : null,
      footer: (node, measuredAt, checking) =>
          ValueListenableBuilder<TunnelUsage?>(
            valueListenable: usage,
            builder: (context, sample, _) => AppStatsFooter(
              sample == null ? null : history,
              resources: resources,
              step: checking != null ? ConnectionStep.checking : progress,
              target: checking?.ip ?? targetIP,
              usage: sample == null
                  ? null
                  : (
                      elapsed: sample.elapsed,
                      down: sample.download,
                      up: sample.upload,
                    ),
              gateway: gatewayIP,
              node: node,
              readHealth: fetchGatewayHealth,
              measuredAt: measuredAt,
              hideIp: AccountGate.hideIp(context),
            ),
          ),
      tablet: TabletVpn(
        statusKnown: foreground && statusKnown,
        counterSession: counterSession,
        sessionOrigin: (id, candidate) => channel.invokeMethod<String>(
          'sessionOrigin',
          {'id': id, 'address': candidate},
        ),
        degraded: history.degraded,
        connect: (ip) => refresh('connect', gateway: ip),
        gateway: gatewayIP,
        switchTo: managed ? switchExit : null,
        switching: switching,
        disconnect: () => refresh('disconnect'),
        active: running,
        verified: exitVerified,
        // Permission may be pending while native status still says down.
        // Keep the pre-connect address until the result is known.
        busy: updating || preparing,
        message:
            error ??
            (unconfigured &&
                    !running &&
                    !interrupted &&
                    state != RouteState.revoked
                ? 'Disconnected'
                : message),
      ),
      clearEnrollment: clearEnrollment,
      enrollment: [
        if (running)
          Text(
            JourneyStrings.of(
              context,
            ).localize('Disconnect the VPN before changing device enrollment.'),
          )
        else if (managed || device == false) ...[
          if (enrollmentMessage != null)
            SelectableText(
              JourneyStrings.of(context).localize(enrollmentMessage!),
            ),
          if (managed)
            TextButton(
              onPressed: updating ? null : showDeviceID,
              child: Text(
                JourneyStrings.of(context)
                    .localize('Show device ID for revocation'),
              ),
            ),
          if (managed &&
              (!AccountGate.present(context) ||
                  AccountGate.manualRemovalVisible(context)))
            TextButton(
              onPressed: updating ? null : () => updateDevice(forget: true),
              child: Text(
                JourneyStrings.of(context).localize('Forget this device'),
              ),
            ),
          if (!managed) ...[
            Text(
              JourneyStrings.of(context).polish
                  ? 'Użyj zaproszenia operatora. Ruch wszystkich aplikacji przejdzie przez tę bramę. Podczas rejestracji i odnawiania klucz publiczny oraz dowód są wysyłane do vpn.fortisnet.io poza tunelem.'
                  : '$enrollmentHint The VPN routes all apps through that gateway. Enrollment and automatic renewal send a public key and proof to vpn.fortisnet.io outside the tunnel.',
            ),
            TextField(
              controller: invitation,
              obscureText: true,
              enableIMEPersonalizedLearning: false,
              autocorrect: false,
              enableSuggestions: false,
              enabled: !updating,
              maxLength: 1024,
              decoration: InputDecoration(
                labelText: JourneyStrings.of(context)
                    .localize('App invitation'),
              ),
            ),
            FilledButton(
              onPressed: updating ? null : () => updateDevice(),
              child: Text(
                JourneyStrings.of(context).localize('Enroll this device'),
              ),
            ),
          ],
        ] else
          Text(
            JourneyStrings.of(context).localize(
              'Manual device setup is unavailable for this VPN configuration.',
            ),
          ),
      ],
      controls: [
        if (!AccountGate.present(context)) ...[
          Text(
            unconfigured || device == null
                ? 'FortisNet VPN for Android'
                : managed
                ? 'Android  ·  Managed device'
                : device == true
                ? 'Android  ·  Full emulator'
                : 'Android  ·  App-only test',
            style: const TextStyle(color: Colors.tealAccent),
          ),
          const SizedBox(height: 12),
          Text(
            error ?? (unconfigured && !running ? 'No device profile' : message),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 20),
          ),
          if (cipher != null) ...[
            const SizedBox(height: 12),
            Text(cipher!, style: const TextStyle(color: Colors.tealAccent)),
          ],
        ],
        const SizedBox(height: 24),
        if (state == RouteState.denied)
          const Text('Tap Connect again and allow Android to set up the VPN.'),
        if (!AccountGate.present(context) &&
            (running || (!unconfigured && device != null)))
          FilledButton(
            onPressed: updating
                ? null
                : () => refresh(running ? 'disconnect' : 'connect'),
            child: Text(running ? 'Disconnect' : 'Connect'),
          ),
        if (state == RouteState.active && verified == false)
          TextButton(
            onPressed: () {
              if (state != RouteState.active || verified != false) {
                return;
              }
              setState(() => verified = null);
              unawaited(check(++generation));
            },
            child: Text(managed ? 'Verify exit again' : 'Retry HTTPS check'),
          ),
        if (interrupted && !running && lastAdmission != null)
          Text(
            'Last tunnel started ${lastAdmission.toString().split(".").first}. Traffic may have left the VPN since then.',
          ),
        if ((managed || interrupted) && AccountGate.present(context)) ...[
          Text(view.protectionLine),
          TextButton(
            onPressed: openVpnSettings,
            child: const Text('Android VPN settings'),
          ),
          Text(
            pl
                ? 'Nawet przy włączonej blokadzie niektóre usługi Androida mogą łączyć się poza VPN. Blokada pozostaje aktywna po rozłączeniu.'
                : 'Even with blocking enabled, some Android services may connect outside the VPN. Blocking stays enabled after Disconnect.',
          ),
        ],
        const SizedBox(height: 32),
        Text(
          unconfigured || device == null
              ? (AccountGate.present(context)
                    ? 'Quick Connect chooses an available server. You can also choose a country.'
                    : 'Open Manual device setup before connecting.')
              : managed
              ? 'The VPN requests device-wide routing. DNS uses 1.1.1.1. The tunnel blocks IPv6.'
              : device == true
              ? dual
                    ? 'All emulator apps use this test VPN. Public IPv4 TCP and UDP are forwarded. IPv6 is limited to the isolated test server.'
                    : publicTransport
                    ? 'All emulator apps use this test VPN. Public IPv4 TCP and UDP are forwarded. DNS is limited to the configured resolver.'
                    : 'All emulator apps use this test VPN. Only DNS and HTTPS are forwarded. Disconnect to restore routing.'
              : 'Only this app uses the VPN. Disconnect to release its route.',
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
