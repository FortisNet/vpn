import 'Service/resource_history.dart';
import 'app_stats_footer.dart';
import 'traffic_chart.dart';
import 'diagnostics.dart';
import 'dashboard_notice.dart';
import 'account.dart';
import 'journey_strings.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'enrollment.dart';
import 'Service/directory.dart';
import 'mobile_dashboard.dart';
import 'tunnel_status.dart';

class IosVpnApp extends StatefulWidget {
  const IosVpnApp({super.key});

  @override
  State<IosVpnApp> createState() => _IosVpnAppState();
}

class _IosVpnAppState extends State<IosVpnApp> with WidgetsBindingObserver {
  static const channel = VpnChannel('fortiswire/ios');
  final resources = ResourceHistory();
  late final history = TrafficHistory(onResources: resources.record);
  final input = TextEditingController();
  String? message, proof, revocationID, gatewayIP;
  String? simulatorWarning;
  bool switching = false;
  ConnectionStep? progress;
  String? targetIP;
  int proofEpoch = 0;
  // The last refused start, until the user acts or a tunnel comes up.
  IosStartFailure? startFailure;
  String? verifiedPeer, association, counterSession, historyPeer;
  bool _confirmedOff = false;
  final proofAge = Stopwatch();

  void invalidateExit() {
    proofEpoch++;
    verifiedPeer = null;
    proofAge.stop();
  }

  Future<void> checkExit(String peer) async {
    final token = ++proofEpoch;
    final evidence = await verifyExit(peer);
    if (!mounted ||
        !foreground ||
        !active ||
        switching ||
        token != proofEpoch ||
        peer != gatewayIP) {
      return;
    }
    setState(() {
      progress = null;
      verifiedPeer = evidence == ExitEvidence.matched ? peer : null;
      proofAge
        ..reset()
        ..start();
      message = switch (evidence) {
        ExitEvidence.matched => 'Protected · Verified exit · $peer',
        ExitEvidence.mismatch => 'Unexpected exit IP · Check connection',
        ExitEvidence.unavailable => 'Exit IP unverified',
      };
    });
  }

  Future<void> switchExit(String target) async {
    if (!AccountGate.allowConnection(context)) return;
    if (!foreground || pending || !active || switching) return;
    invalidateExit();
    final request = generation;
    timer?.cancel();
    setState(() {
      switching = true;
      targetIP = target;
      progress = ConnectionStep.switching;
      message = 'Switching gateways…';
    });
    String? result;
    try {
      result = await channel
          .invokeMethod<String>('switch', {'gateway': target})
          .timeout(const Duration(seconds: 25));
    } catch (_) {
      result = null;
    }
    if (!mounted || request != generation) return;
    setState(() {
      switching = false;
      if (result == 'switched') {
        history.clear();
        gatewayIP = target;
      }
      targetIP = null;
      progress = null;
      message = result == 'switched'
          ? 'Gateway switched'
          : 'Switch failed. Checking the current gateway…';
    });
    timer = Timer(const Duration(seconds: 1), () => run('status'));
  }

  bool pending = false, foreground = true, active = false, observed = false;
  Timer? timer;
  int generation = 0;
  bool interacted = false;
  bool configuredShell = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!configuredShell && AccountGate.present(context)) {
      configuredShell = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && foreground && !pending) unawaited(run('status'));
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler((call) async {
      if (call.method == 'startFailure') {
        diagnostics.startFailure(call.arguments);
        final failure = IosStartFailure.parse(call.arguments);
        if (failure.terminal && mounted) {
          startFailure = failure;
          if (foreground && interacted && !pending && !switching) {
            await run('status');
          }
        }
      }
      if (call.method == 'exchange') {
        diagnostics.exchange(call.arguments);
      }
      if (call.method == 'statusChanged' &&
          mounted &&
          foreground &&
          interacted &&
          !pending &&
          !switching) {
        await run('status');
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    timer?.cancel();
    if (!foreground) {
      invalidateExit();
      generation++;
      setState(() {
        switching = false;
        progress = null;
        targetIP = null;
        // Suspending the UI does not disconnect the provider. Keep its
        // counter identity, but require a fresh exit check on return.
        input.clear();
        proof = null;
        message = null;
        revocationID = null;
        observed = false;
        _confirmedOff = false;
      });
    } else if (!pending && (configuredShell || interacted)) {
      unawaited(run('status'));
    }
  }

  @override
  void dispose() {
    resources.dispose();
    timer?.cancel();
    channel.setMethodCallHandler(null);
    input.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  int enrollmentEpoch = 0;
  void clearEnrollment() {
    enrollmentEpoch++;
    input.clear();
    setState(() {
      proof = null;
      revocationID = null;
      if (message?.startsWith('Slot ') == true ||
          message?.startsWith('Send the proof') == true) {
        message = 'Disconnected';
      }
    });
  }

  Future<void> confirmRemoval(BuildContext context) async {
    if (!await AccountGate.canForget(context)) {
      if (mounted) {
        setState(
          () => message = 'This key is used for account access. Device removal is unavailable.',
        );
      }
      return;
    }
    if (!context.mounted || pending || active) return;
    final epoch = generation;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          JourneyStrings.of(context).localize('Remove this device profile?'),
        ),
        content: Text(
          JourneyStrings.of(context).localize(
            'This deletes the local FortisNet VPN configuration, pending invitation and device signing key. '
            'You will need a new invitation. Ask your operator to revoke the old device on the gateway.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(JourneyStrings.of(context).localize('Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(JourneyStrings.of(context).localize('Remove profile')),
          ),
        ],
      ),
    );
    if (!mounted || approved != true || epoch != generation || active) return;
    if (!context.mounted ||
        !await AccountGate.canForget(context) ||
        !mounted ||
        active ||
        pending) {
      return;
    }
    await run('forget');
  }

  Future<void> run(String action, {String? gateway}) async {
    if (action == 'connect' &&
        !AccountGate.allowConnection(
          context,
          preferred: gateway,
          resume: () {
            if (mounted && foreground && !active) {
              run('connect', gateway: gateway);
            }
          },
        )) {
      return;
    }
    if (pending || !foreground || (switching && action != 'disconnect')) return;
    if (action != 'status') {
      invalidateExit();
      startFailure = null;
    }
    if (action == 'disconnect') {
      progress = null;
      targetIP = null;
      generation++;
      switching = false;
      gatewayIP = null;
    }
    timer?.cancel();
    interacted = true;
    final request = ++generation;
    final page = enrollmentEpoch;
    final enrollment = ['request', 'install', 'enroll'].contains(action);
    final payload = gateway != null
        ? {'gateway': gateway}
        : action == 'enroll'
        ? enrollmentRequest(input.text)
        : enrollment
        ? input.text.trim()
        : null;
    setState(() {
      pending = true;
      if (action == 'connect') {
        targetIP = gateway;
        progress = ConnectionStep.preparing;
      }
      revocationID = null;
      if (enrollment || action == 'forget') proof = null;
      if (action == 'forget' || action == 'enroll') {
        input.clear();
        observed = false;
      }
    });
    String? value;
    var connected = false, busy = false;
    try {
      value = await channel
          .invokeMethod<String>(action, payload)
          .timeout(Duration(seconds: action == 'status' ? 5 : 120));
    } catch (_) {
      value = null;
    }
    var status = IosStatus.parse(value);
    if (action == 'status' && mounted && request == generation) {
      if (status.active) {
        startFailure = null;
      } else if (status.observed) {
        // Why a tunnel is down: Settings may have taken the configuration.
        IosProtection? protection;
        try {
          protection = IosProtection.parse(
            await channel
                .invokeMethod<String>('protection')
                .timeout(const Duration(seconds: 5)),
          );
        } catch (_) {
          // An older native side has no such method.
        }
        status = status.explained(
          protection: protection,
          failure: startFailure,
        );
      }
    }
    if (!mounted) return;
    if (request != generation) {
      setState(() => pending = false);
      if (foreground) unawaited(run('status'));
      return;
    }
    setState(() {
      pending = false;
      if (page != enrollmentEpoch &&
          (action == 'revocationID' || action == 'request')) {
        return;
      }
      if (action == 'revocationID') {
        final match = RegExp(r'^([1-9]|[12][0-9]|3[0-2]) ([0-9a-f]{64})$')
            .firstMatch(value ?? '');
        if (match == null) {
          message = 'Unable to verify this device profile.';
          observed = false;
        } else {
          revocationID = match[2];
          message =
              'Slot ${match[1]}. Share this certificate fingerprint only with your operator to revoke this device.';
        }
        return;
      }
      if (action == 'request' && value?.startsWith('{') == true) {
        proof = value;
        input.clear();
        message = 'Send the proof below to the operator. Then paste the signed profile.';
        return;
      }
      if (value == 'installed') input.clear();
      final nextPeer = status.peer;
      if (nextPeer != null) {
        final nextAssociation = status.association;
        final newSession = counterSession != status.counterSession;
        if (nextPeer != historyPeer ||
            nextAssociation != association ||
            newSession) {
          history.clear();
        }
        historyPeer = nextPeer;
        if (progress == ConnectionStep.handshake) history.established();
        final metrics = status.metrics;
        counterSession = status.counterSession;
        if (metrics != null) history.update(metrics, session: counterSession);
        if (newSession ||
            nextPeer != gatewayIP ||
            nextAssociation != association ||
            proofAge.elapsed.inSeconds >= 60) {
          invalidateExit();
        }
        association = nextAssociation;
        gatewayIP = nextPeer;
      } else if (action == 'status' ||
          status.observed ||
          status.state == IosTunnelState.unconfigured) {
        // A missing IPC reply is not evidence the tunnel stopped.
        if ((status.observed && !status.active) ||
            status.state == IosTunnelState.unconfigured) {
          historyPeer = null;
          history.clear();
          counterSession = null;
          association = null;
        }
        invalidateExit();
        gatewayIP = null;
      }
      if (action == 'status' ||
          status.observed ||
          status.state == IosTunnelState.unconfigured) {
        _confirmedOff =
            status.state == IosTunnelState.unconfigured ||
            (status.observed && !status.active);
      }
      connected = status.state == IosTunnelState.connected;
      busy = status.state == IosTunnelState.busy;
      if (status.observed) {
        observed = true;
        active = status.active;
      } else if (action == 'status' ||
          status.state == IosTunnelState.unconfigured ||
          status.state == IosTunnelState.invalid) {
        observed = false;
        // A transient provider read failure cannot prove a disconnect.
        active = counterSession != null && !_confirmedOff;
      }
      if (action == 'connect' || action == 'status') {
        progress = switch (status.state) {
          IosTunnelState.connecting => ConnectionStep.handshake,
          IosTunnelState.recovering => ConnectionStep.recovering,
          IosTunnelState.connected
              when gatewayIP != null && verifiedPeer == null =>
            ConnectionStep.verifying,
          _ => null,
        };
        if (status.state != IosTunnelState.connecting) targetIP = null;
      }
      final line = status.statusLine(
        configuredShell: configuredShell,
        gatewayIP: gatewayIP,
        verifiedPeer: verifiedPeer,
      );
      // Only a status read can establish or clear the simulator limitation.
      // Enrollment and other commands can still report their own results.
      if (action == 'status') {
        simulatorWarning = status.state == IosTunnelState.simulatorUnavailable
            ? line
            : null;
      }
      message = status.state == IosTunnelState.simulatorUnavailable ? null : line;
    });
    if (connected && gatewayIP != null && verifiedPeer == null) {
      unawaited(checkExit(gatewayIP!));
    }
    if (foreground && (active || busy)) {
      timer = Timer(
        Duration(seconds: connected ? (verifiedPeer == null ? 10 : 5) : 1),
        () => run('status'),
      );
    }
  }

  bool get exitVerified =>
      active && verifiedPeer != null && verifiedPeer == gatewayIP;

  @override
  Widget build(BuildContext context) {
    AccountGate.reportProtection(
      context, exitVerified, disconnected: _confirmedOff && !active,
      unavailable: simulatorWarning != null,
    );
    return dashboard(context);
  }

  Widget dashboard(BuildContext context) => MobileDashboard(
    notice: simulatorWarning == null
        ? null
        : DashboardNotice(
            kind: NoticeKind.warning,
            message: JourneyStrings.of(context).localize(simulatorWarning!),
          ),
    footer: (node, measuredAt, checking) => AppStatsFooter(
      active && gatewayIP != null ? history : null,
      resources: resources,
      step: checking != null ? ConnectionStep.checking : progress,
      target: checking?.ip ?? targetIP,
      gateway: gatewayIP,
      node: node,
      readHealth: fetchGatewayHealth,
      measuredAt: measuredAt,
      hideIp: AccountGate.hideIp(context),
    ),
    tablet: TabletVpn(
      showStatus: simulatorWarning == null || message != null,
      statusKnown: foreground && (observed || _confirmedOff),
      counterSession: counterSession,
      sessionOrigin: (id, candidate) => channel.invokeMethod<String>(
        'sessionOrigin', {'id': id, 'address': candidate},
      ),
      degraded: history.degraded,
      connect: (ip) => run('connect', gateway: ip),
      gateway: gatewayIP,
      switching: switching,
      switchTo: switchExit,
      disconnect: () => run('disconnect'),
      busy: pending,
      active: active,
      verified: exitVerified,
      message:
          verifiedPeer != null &&
              verifiedPeer == gatewayIP &&
              AccountGate.hideIp(context)
          ? 'Protected'
          : message,
    ),
    clearEnrollment: clearEnrollment,
    enrollment: [
      if (active)
        Text(
          JourneyStrings.of(
            context,
          ).localize('Disconnect the VPN before changing device enrollment.'),
        )
      else ...[
        if (message != null && configuredShell && message != 'Disconnected')
          Text(JourneyStrings.of(context).localize(message!)),
        if (revocationID != null) SelectableText(revocationID!),
        if (observed && !active)
          TextButton(
            onPressed: pending ? null : () => run('revocationID'),
            child: Text(
              JourneyStrings.of(context)
                  .localize('Show device ID for revocation'),
            ),
          ),
        TextField(
          controller: input,
          enabled: !pending,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          obscureText: true,
          maxLines: 1,
          maxLength: 65536,
          decoration: InputDecoration(
            labelText: JourneyStrings.of(context)
                .localize('Invitation or signed profile'),
          ),
        ),
        Text(
          JourneyStrings.of(context).polish
              ? 'Użyj zaproszenia operatora. Rejestracja wysyła klucz publiczny i dowód do vpn.fortisnet.io. VPN automatycznie odnawia certyfikat podczas używania.'
              : '$enrollmentHint Enrollment sends your public key and proof to vpn.fortisnet.io. The VPN renews this certificate automatically while in use.',
        ),
        FilledButton(
          onPressed: pending ? null : () => run('enroll'),
          child: Text(
            JourneyStrings.of(context).localize('Enroll this device'),
          ),
        ),
        Text(JourneyStrings.of(context).localize('Manual enrollment')),
        Wrap(
          children: [
            TextButton(
              onPressed: pending ? null : () => run('request'),
              child: Text(JourneyStrings.of(context).localize('Create proof')),
            ),
            TextButton(
              onPressed: pending ? null : () => run('install'),
              child: Text(
                JourneyStrings.of(context).localize('Install profile'),
              ),
            ),
          ],
        ),
        if (proof != null) SelectableText(proof!),
        if (!configuredShell || AccountGate.manualRemovalVisible(context))
          Builder(
            builder: (context) => TextButton(
              onPressed: pending ? null : () => confirmRemoval(context),
              child: Text(
                JourneyStrings.of(context).localize('Forget this device'),
              ),
            ),
          ),
      ],
    ],
    controls: [
      if (message != null && !configuredShell)
        Text(message!, textAlign: TextAlign.center),
      const SizedBox(height: 12),
      if (!configuredShell && observed)
        FilledButton(
          onPressed: pending
              ? null
              : () => run(active ? 'disconnect' : 'connect'),
          child: Text(active ? 'Disconnect' : 'Connect'),
        ),
      if (!configuredShell)
        TextButton(
          onPressed: pending ? null : () => run('status'),
          child: const Text('Check iOS VPN status'),
        ),
      const SizedBox(height: 16),
      if (!configuredShell)
        const Text(
          'Device testing only. Enrollment shares your public key and proof with the operator. Connecting routes device traffic through the enrolled gateway. It sees your source IP, destination addresses and traffic timing. DNS queries go to 1.1.1.1. Use only a trusted operator.',
          style: TextStyle(fontSize: 12, color: Colors.white70),
          textAlign: TextAlign.center,
        ),
      const SizedBox(height: 16),
    ],
  );
}
