import 'app_stats_footer.dart';
import 'traffic_chart.dart';
import 'diagnostics.dart';
import 'account.dart';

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
  final history = TrafficHistory();
  final input = TextEditingController();
  String? message, proof, revocationID, gatewayIP;
  bool switching = false;
  ConnectionStep? progress;
  String? targetIP;
  int proofEpoch = 0;
  // The last refused start, until the user acts or a tunnel comes up.
  IosStartFailure? startFailure;
  String? verifiedPeer, association;
  final proofAge = Stopwatch();

  void invalidateExit() {
    proofEpoch++;
    verifiedPeer = null;
    proofAge.stop();
  }

  Future<void> checkExit(String peer) async {
    final token = ++proofEpoch;
    var evidence = await verifyExit(peer);
    if (!mounted ||
        !foreground ||
        !active ||
        switching ||
        token != proofEpoch ||
        peer != gatewayIP) {
      return;
    }
    if (evidence == ExitEvidence.matched &&
        !await AccountGate.verifiedExit(context, recheck: () async {
          if (mounted && foreground && active && !switching && gatewayIP != null) {
            await checkExit(gatewayIP!);
          }
        })) {
      evidence = ExitEvidence.unavailable;
    }
    if (!mounted ||
        token != proofEpoch ||
        !foreground ||
        !active ||
        switching ||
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
        gatewayIP = null;
        input.clear();
        proof = null;
        message = null;
        revocationID = null;
        active = false;
        observed = false;
      });
    } else if (!pending && (configuredShell || interacted)) {
      unawaited(run('status'));
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    channel.setMethodCallHandler(null);
    input.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> confirmRemoval(BuildContext context) async {
    final epoch = generation;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remove this device profile?'),
        content: const Text(
          'This deletes the local FortisNet VPN configuration, pending invitation and device signing key. '
          'You will need a new invitation. Ask your operator to revoke the old device on the gateway.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Remove profile'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true || epoch != generation || active) return;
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
        if (nextPeer != gatewayIP || nextAssociation != association) history.clear();
        if (progress == ConnectionStep.handshake) history.established();
        final metrics = status.metrics;
        if (metrics != null) history.update(metrics);
        if (nextPeer != gatewayIP ||
            nextAssociation != association ||
            proofAge.elapsed.inSeconds >= 60) {
          invalidateExit();
        }
        association = nextAssociation;
        gatewayIP = nextPeer;
      } else if (action == 'status' ||
          status.state == IosTunnelState.connected) {
        // A tunnel that names no readable gateway keeps no earlier proof.
        history.clear();
        invalidateExit();
        gatewayIP = null;
      }
      connected = status.state == IosTunnelState.connected;
      busy = status.state == IosTunnelState.busy;
      if (status.observed) {
        observed = true;
        active = status.active;
      } else if (action == 'status' ||
          status.state == IosTunnelState.unconfigured ||
          status.state == IosTunnelState.invalid) {
        active = observed = false;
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
      message = status.statusLine(
        configuredShell: configuredShell,
        gatewayIP: gatewayIP,
        verifiedPeer: verifiedPeer,
      );
    });
    if (connected && gatewayIP != null && verifiedPeer == null) {
      unawaited(checkExit(gatewayIP!));
    }
    if (active || busy) {
      timer = Timer(
        Duration(
          seconds: connected ? (verifiedPeer == null ? 10 : 5) : 1,
        ),
        () => run('status'),
      );
    }
  }

  bool get exitVerified =>
      active && verifiedPeer != null && verifiedPeer == gatewayIP;

  @override
  Widget build(BuildContext context) {
    AccountGate.reportProtection(
      context,
      exitVerified,
      disconnected: !active,
    );
    return dashboard(context);
  }

  Widget dashboard(BuildContext context) => MobileDashboard(
    footer: (node, measuredAt, checking) => AppStatsFooter(
      active && gatewayIP != null ? history : null,
      step: checking != null ? ConnectionStep.checking : progress,
      target: checking?.ip ?? targetIP,
      gateway: gatewayIP,
      node: node,
      readHealth: fetchGatewayHealth,
      measuredAt: measuredAt,
      hideIp: AccountGate.hideIp(context),
    ),
    tablet: TabletVpn(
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
      if (!active)
        ExpansionTile(
          title: Text(
            configuredShell
                ? 'Advanced · Device enrollment'
                : 'Device enrollment',
          ),
          children: [
            if (revocationID != null) SelectableText(revocationID!),
            if (observed && !active)
              TextButton(
                onPressed: pending ? null : () => run('revocationID'),
                child: const Text('Show device ID for revocation'),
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
              decoration: const InputDecoration(
                labelText: 'Invitation or signed profile',
              ),
            ),
            const Text(
              '$enrollmentHint Enrollment sends your public key and proof to vpn.fortisnet.io. The VPN renews this certificate automatically while in use.',
            ),
            FilledButton(
              onPressed: pending ? null : () => run('enroll'),
              child: const Text('Enroll this device'),
            ),
            const Text('Manual enrollment'),
            Wrap(
              children: [
                TextButton(
                  onPressed: pending ? null : () => run('request'),
                  child: const Text('Create proof'),
                ),
                TextButton(
                  onPressed: pending ? null : () => run('install'),
                  child: const Text('Install profile'),
                ),
              ],
            ),
            if (proof != null) SelectableText(proof!),
            Builder(
              builder: (context) => TextButton(
                onPressed: pending ? null : () => confirmRemoval(context),
                child: const Text('Forget this device'),
              ),
            ),
          ],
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
