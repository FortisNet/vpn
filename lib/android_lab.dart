import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

enum RouteState {
  down,
  permission,
  denied,
  opening,
  active,
  reconnecting,
  blocked,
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

  static String bytes(int value) {
    const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
    var unit = 0;
    var size = value.toDouble();
    while (size >= 1024 && unit < units.length - 1) {
      size /= 1024;
      unit++;
    }
    return '${size.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }

  String get duration =>
      '${elapsed ~/ 60}:${(elapsed % 60).toString().padLeft(2, '0')}';
}

class AndroidLab extends StatefulWidget {
  const AndroidLab({super.key, this.probe = verifyWeb});
  final Future<bool> Function() probe;
  @override
  State<AndroidLab> createState() => _AndroidLabState();
}

Future<bool> verifyWeb() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.headUrl(Uri.https('example.com', '/'));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 6));
    return response.statusCode == 200;
  } finally {
    client.close(force: true);
  }
}

class _AndroidLabState extends State<AndroidLab> with WidgetsBindingObserver {
  static const channel = MethodChannel('fortiswire/android');
  RouteState state = RouteState.down;
  bool? verified;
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
    final payload = invitation.text.trim();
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
  String? queued;
  String? cipher;
  TunnelUsage? usage;
  int lifecycle = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    startPolling();
  }

  void startPolling() {
    timer?.cancel();
    refresh('status');
    timer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => refresh('status'),
    );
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
    generation++;
    timer?.cancel();
    lastSnapshot = null;
    setState(() {
      verified = null;
      cipher = null;
      usage = null;
    });
    if (resumed) startPolling();
  }

  Future<void> refresh(String action) async {
    if (action == 'connect') enrollmentMessage = null;
    if (pending) {
      if (action != 'status') queued = action;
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
      final response = channel.invokeMethod<String>(action);
      final name = action == 'status'
          ? await response.timeout(const Duration(seconds: 3))
          : await response;
      if (!mounted || epoch != lifecycle || queued != null) return;
      if (missingProfile && action == 'status' && name == 'down') return;
      missingProfile = false;
      final parts = name?.split('/') ?? [];
      if (parts.isEmpty) throw const FormatException();
      final metered = parts.length == 6 && parts.first == 'active';
      final sample = metered ? TunnelUsage.parse(parts.sublist(3)) : null;
      final fields = metered ? parts.sublist(0, 3) : parts;
      if (fields.length > 1 && (int.tryParse(fields[1]) ?? 0) <= 0) {
        throw const FormatException();
      }
      // New counters are not a new session. Never repeat HTTPS per poll.
      final identity = fields.join('/');
      if (lastSnapshot == identity && error == null) {
        if (sample?.elapsed != usage?.elapsed) setState(() => usage = sample);
        return;
      }
      final next = RouteState.values.byName(fields.first);
      final suite = switch (fields) {
        ['active', _, 'aes128'] => 'AES-128-GCM',
        ['active', _, 'chacha'] => 'ChaCha20-Poly1305',
        ['active', _] || [_] => null,
        _ => throw const FormatException(),
      };
      lastSnapshot = identity;
      final current = ++generation;
      setState(() {
        state = next;
        cipher = suite;
        usage = sample;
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
        usage = null;
        missingProfile = e is PlatformException && e.code == 'missing_profile';
        error = missingProfile
            ? (managed || unconfigured
                  ? 'Check device enrollment before connecting'
                  : 'Start the staging launcher first')
            : 'VPN status unavailable';
      });
    } finally {
      pending = false;
      final next = queued;
      queued = null;
      if (mounted &&
          (next == 'disconnect' ||
              (foreground && (next != null || epoch != lifecycle)))) {
        unawaited(refresh(next ?? 'status'));
      }
    }
  }

  Future<void> check(int current) async {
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
    invitation.dispose();
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final running = [
      RouteState.permission,
      RouteState.opening,
      RouteState.active,
      RouteState.reconnecting,
      RouteState.blocked,
    ].contains(state);
    final message = switch (state) {
      RouteState.down => 'Disconnected',
      RouteState.permission => 'Waiting for Android permission',
      RouteState.denied => 'VPN permission denied',
      RouteState.opening => 'Authenticating gateway…',
      RouteState.active => switch (verified) {
        true => 'HTTPS verified',
        false => 'Tunnel open · HTTPS failed',
        null => 'Checking example.com…',
      },
      RouteState.reconnecting => 'Reconnecting · Traffic blocked',
      RouteState.blocked => 'Gateway lost · Traffic blocked',
      RouteState.failed => 'Tunnel unavailable',
    };
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Image.asset('assets/fortis_mark.png', height: 70),
                  const SizedBox(height: 20),
                  const Text(
                    'FortisWire',
                    style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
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
                  const SizedBox(height: 48),
                  Text(
                    error ??
                        (unconfigured && !running
                            ? 'No device profile'
                            : message),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20),
                  ),
                  if (cipher != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      cipher!,
                      style: const TextStyle(color: Colors.tealAccent),
                    ),
                  ],
                  if (usage case final sample?) ...[
                    const SizedBox(height: 18),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 20,
                      runSpacing: 12,
                      children: [
                        for (final item in [
                          ('Session', sample.duration),
                          ('Uploaded', TunnelUsage.bytes(sample.upload)),
                          ('Downloaded', TunnelUsage.bytes(sample.download)),
                        ])
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                item.$1,
                                style: const TextStyle(color: Colors.white70),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item.$2,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (running || (!unconfigured && device != null))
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
                      child: const Text('Retry HTTPS check'),
                    ),
                  if (!running && (managed || device == false)) ...[
                    if (enrollmentMessage != null)
                      SelectableText(enrollmentMessage!),
                    if (managed)
                      TextButton(
                        onPressed: updating ? null : showDeviceID,
                        child: const Text('Show device ID for revocation'),
                      ),
                    if (managed)
                      TextButton(
                        onPressed: updating
                            ? null
                            : () => updateDevice(forget: true),
                        child: const Text('Forget this device'),
                      )
                    else
                      ExpansionTile(
                        title: const Text('Device enrollment'),
                        children: [
                          const Text(
                            'Use an app invitation from a trusted operator. The VPN routes all apps through that gateway. Enrollment and automatic renewal send a public key and proof to enroll.fortisnet.io outside the tunnel.',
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
                  const SizedBox(height: 32),
                  Text(
                    unconfigured || device == null
                        ? 'Enroll with a private invitation from your operator before connecting.'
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}
