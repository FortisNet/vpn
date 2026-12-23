import 'app_stats_footer.dart';
import 'traffic_chart.dart';
import 'diagnostics.dart';
import 'account.dart';

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'enrollment.dart';
import 'Service/directory.dart';
import 'mobile_dashboard.dart';

enum RouteState {
  down,
  permission,
  denied,
  opening,
  active,
  reconnecting,
  blocked,
  accessRejected,
  invalidCredentials,
  networkRetry,
  failed,
}

class TunnelUsage {
  const TunnelUsage(this.elapsed, this.upload, this.download);
  final int elapsed;
  final int upload;
  final int download;

  static TunnelUsage parse(List<String> fields) {
    final values = fields.map(int.parse).toList();
    if (values.length != 3 || values.any((value) => value < 0)) {
      throw const FormatException();
    }
    return TunnelUsage(values[0], values[1], values[2]);
  }
}

class AndroidLab extends StatefulWidget {
  const AndroidLab({super.key, this.probe = verifyWeb});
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
    final response = await request.close().timeout(const Duration(seconds: 6));
    trace.status = response.statusCode;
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
  String? lastSnapshot;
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

  Future<void> showDeviceID() async {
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
      if (epoch != lifecycle) return;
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
    final payload = enrollmentRequest(invitation.text);
    if (forget) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Remove device credentials?'),
          content: const Text(
            'This deletes your local signing key and VPN profile. Ask the operator to revoke the device on the gateway.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true || epoch != lifecycle) return;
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
      if (epoch == lifecycle) {
        enrollmentMessage = !ok
            ? 'Device update failed. Check your invitation and network.'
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
      RouteState.reconnecting || RouteState.networkRetry => ConnectionStep.recovering,
      RouteState.active when managed && verified == null && !switching => ConnectionStep.verifying,
      _ => null,
    };
  }
  int switchID = 0;

  String? policy;
  DateTime? lastAdmission;
  Future<void> readProtection() async {
    if (!AccountGate.present(context)) return;
    final revision = lifecycle;
    String? value;
    try {
      value = await channel.invokeMethod<String>('protectionPolicy');
      if (value == 'interrupted') {
        final t = await channel.invokeMethod<int>('lastAdmission');
        if (t != null && t > 0 && mounted && revision == lifecycle) {
          lastAdmission = DateTime.fromMillisecondsSinceEpoch(t);
        }
      }
    } catch (_) {
      value = null;
    }
    if (mounted && foreground && revision == lifecycle && policy != value) {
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
  final history = TrafficHistory();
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
            RouteState.down || RouteState.denied => const Duration(minutes: 1),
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
    final resumed = value == AppLifecycleState.resumed;
    if (resumed == foreground) return;
    foreground = resumed;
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
            if (mounted && foreground && state == RouteState.down) {
              refresh('connect', gateway: gateway);
            }
          },
        )) {
      return;
    }
    if (action == 'disconnect' || action == 'connect') resetSwitch();
    if (action == 'connect') {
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
      final parts = name?.split('/') ?? [];
      if (parts.isEmpty) throw const FormatException();
      if (parts.last.startsWith('q:')) parts.removeLast();
      final qualityIndex = parts.length - 5;
      final quality = qualityIndex >= 6 && parts[qualityIndex].startsWith('q:')
          ? parts.removeAt(qualityIndex)
          : null;
      final wasDegraded = history.degraded;
      if (parts.first == 'active' &&
          parts.length >= 10 &&
          parts[parts.length - 4] == 'metrics') {
        history.update([
          parts[parts.length - 3],
          parts[5],
          parts[4],
          parts[parts.length - 2],
          parts.last,
          ?quality,
        ], singleProcess: true);
        parts.removeRange(parts.length - 4, parts.length);
      } else {
        history.clear();
      }
      String? peer;
      if (managed && parts.length == 7 && parts.first == 'active') {
        peer = parts.removeLast();
        if (InternetAddress.tryParse(peer)?.type != InternetAddressType.IPv4) {
          throw const FormatException();
        }
      }
      final metered = parts.length == 6 && parts.first == 'active';
      final sample = metered ? TunnelUsage.parse(parts.sublist(3)) : null;
      final fields = metered ? parts.sublist(0, 3) : parts;
      if (fields.length > 1 && (int.tryParse(fields[1]) ?? 0) <= 0) {
        throw const FormatException();
      }
      // New counters are not a new session. Never repeat HTTPS per poll.
      final identity = fields.join('/');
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
      if (lastSnapshot == identity &&
          gatewayIP == peer &&
          error == null &&
          !expired) {
        // Only quality transitions affect the server directory. Ordinary
        // counters belong to the statistics panel, even within one second.
        usage.value = sample;
        if (wasDegraded != history.degraded) setState(() {});
        return;
      }
      final next = RouteState.values.byName(fields.first);
      final suite = switch (fields) {
        ['active', _, 'aes128'] => 'AES-128-GCM',
        ['active', _, 'gatewayAegis128l'] => 'AEGIS-128L',
        ['active', _, 'aegis128l'] when !managed => 'AEGIS-128L · Lab',
        ['active', _, 'chacha'] => 'ChaCha20-Poly1305',
        ['active', _] || [_] => null,
        _ => throw const FormatException(),
      };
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
      var evidence = await verifyExit(peer);
      if (mounted &&
          current == generation &&
          peer == gatewayIP &&
          foreground &&
          !switching) {
        if (evidence == ExitEvidence.matched &&
            !await AccountGate.verifiedExit(context, recheck: () async {
              if (mounted && foreground && state == RouteState.active && !switching) {
                await check(++generation);
              }
            })) {
          evidence = ExitEvidence.unavailable;
        }
        if (!mounted ||
            current != generation ||
            peer != gatewayIP ||
            !foreground ||
            switching) {
          return;
        }
        unawaited(readProtection());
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
    channel.setMethodCallHandler(null);
    usage.dispose();
    invitation.dispose();
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final exitVerified = managed && state == RouteState.active && verified == true;
    AccountGate.reportProtection(
      context,
      exitVerified,
      disconnected: state == RouteState.down || state == RouteState.denied || state == RouteState.failed,
    );
    final running = [
      RouteState.permission,
      RouteState.opening,
      RouteState.active,
      RouteState.reconnecting,
      RouteState.blocked,
      RouteState.accessRejected,
      RouteState.invalidCredentials,
      RouteState.networkRetry,
    ].contains(state);
    final message = switch (state) {
      RouteState.down =>
        policy == 'interrupted'
            ? 'Protection interrupted · Reconnect'
            : 'Disconnected',
      RouteState.permission => 'Waiting for Android permission',
      RouteState.denied => 'VPN permission denied',
      RouteState.opening => 'Authenticating gateway…',
      RouteState.active =>
        switchMessage ??
            switch (verified) {
              true =>
                managed
                    ? (AccountGate.hideIp(context)
                          ? 'Protected'
                          : 'Protected · Verified exit · $gatewayIP')
                    : 'HTTPS verified',
              false =>
                managed
                    ? (wrongExit
                          ? 'Unexpected exit IP · Check connection'
                          : 'Exit IP unverified')
                    : 'Tunnel open · HTTPS failed',
              null => managed ? 'Checking exit IP…' : 'Checking example.com…',
            },
      RouteState.reconnecting => 'Reconnecting · Traffic blocked',
      RouteState.accessRejected => 'Access denied · Traffic blocked',
      RouteState.invalidCredentials => 'Verification failed · Traffic blocked',
      RouteState.networkRetry =>
        'Service unreachable · Retrying · Traffic blocked',
      RouteState.blocked => 'Gateway lost · Traffic blocked',
      RouteState.failed => 'Tunnel unavailable',
    };
    return MobileDashboard(
      footer: (node, measuredAt, checking) => ValueListenableBuilder<TunnelUsage?>(
        valueListenable: usage,
        builder: (context, sample, _) => AppStatsFooter(
          sample == null ? null : history,
          step: checking != null ? ConnectionStep.checking : progress,
          target: checking?.ip ?? targetIP,
          usage: sample == null
              ? null
              : (elapsed: sample.elapsed, down: sample.download, up: sample.upload),
          gateway: gatewayIP,
          node: node,
          readHealth: fetchGatewayHealth,
          measuredAt: measuredAt,
          hideIp: AccountGate.hideIp(context),
        ),
      ),
      tablet: TabletVpn(
        degraded: history.degraded,
        connect: (ip) => refresh('connect', gateway: ip),
        gateway: gatewayIP,
        switchTo: managed ? switchExit : null,
        switching: switching,
        disconnect: () => refresh('disconnect'),
        active: running,
        verified: exitVerified,
        busy: updating,
        message:
            error ??
            (unconfigured && !running && policy != 'interrupted'
                ? 'Disconnected'
                : message),
      ),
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
        if (policy == 'interrupted' && !running && lastAdmission != null)
          Text(
            'Last tunnel started ${lastAdmission.toString().split(".").first}. Traffic may have left the VPN since then.',
          ),
        if ((managed || policy == 'interrupted') &&
            AccountGate.present(context)) ...[
          Text(switch (policy) {
            'continuous' => 'Android Always-on VPN and blocking are enabled.',
            'blockedOutside' => 'Android blocks connections outside the VPN.',
            'alwaysOn' =>
              'Always-on is enabled. Traffic outside the VPN is allowed.',
            'optional' => 'If Android stops the VPN, traffic can leave the tunnel before it restarts.',
            _ => 'Check Android settings for always-on and blocking status.',
          }),
          TextButton(
            onPressed: openVpnSettings,
            child: const Text('Android VPN settings'),
          ),
          const Text(
            'For continuous protection, enable Always-on VPN and Block connections without VPN. Blocking also applies after Disconnect until you turn it off in Settings.',
          ),
        ],
        if (!running && (managed || device == false))
          ExpansionTile(
            title: const Text('Advanced · Device credentials'),
            initiallyExpanded: !AccountGate.present(context),
            children: [
              if (enrollmentMessage != null) SelectableText(enrollmentMessage!),
              if (managed)
                TextButton(
                  onPressed: updating ? null : showDeviceID,
                  child: const Text('Show device ID for revocation'),
                ),
              if (managed)
                TextButton(
                  onPressed: updating ? null : () => updateDevice(forget: true),
                  child: const Text('Forget this device'),
                )
              else
                ExpansionTile(
                  title: const Text('Device enrollment'),
                  children: [
                    const Text(
                      '$enrollmentHint The VPN routes all apps through that gateway. Enrollment and automatic renewal send a public key and proof to vpn.fortisnet.io outside the tunnel.',
                    ),
                    TextField(
                      controller: invitation,
                      obscureText: true,
                      enableIMEPersonalizedLearning: false,
                      autocorrect: false,
                      enableSuggestions: false,
                      enabled: !updating,
                      maxLength: 1024,
                      decoration: const InputDecoration(
                        labelText: 'App invitation',
                      ),
                    ),
                    FilledButton(
                      onPressed: updating ? null : () => updateDevice(),
                      child: const Text('Enroll this device'),
                    ),
                  ],
                ),
            ],
          ),
        const SizedBox(height: 32),
        Text(
          unconfigured || device == null
              ? (AccountGate.present(context)
                    ? 'Quick Connect chooses an available server. You can also choose a country.'
                    : 'Open Device enrollment before connecting.')
              : managed
              ? 'All apps use this VPN. DNS uses 1.1.1.1. IPv6 is blocked. Disconnect to restore routing.'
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
