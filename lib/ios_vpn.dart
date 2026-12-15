import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'enrollment.dart';

class IosVpnApp extends StatefulWidget {
  const IosVpnApp({super.key});

  @override
  State<IosVpnApp> createState() => _IosVpnAppState();
}

class _IosVpnAppState extends State<IosVpnApp> with WidgetsBindingObserver {
  static const channel = MethodChannel('fortiswire/ios');
  final input = TextEditingController();
  String? message, proof, revocationID;
  bool pending = false, foreground = true, active = false, observed = false;
  Timer? timer;
  int generation = 0;
  bool interacted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    timer?.cancel();
    if (!foreground) {
      generation++;
      setState(() {
        input.clear();
        proof = null;
        message = null;
        revocationID = null;
        active = false;
        observed = false;
      });
    } else if (!pending && interacted) {
      unawaited(run('status'));
    }
  }

  @override
  void dispose() {
    timer?.cancel();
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

  Future<void> run(String action) async {
    if (pending || !foreground) return;
    timer?.cancel();
    interacted = true;
    final request = ++generation;
    final enrollment = ['request', 'install', 'enroll'].contains(action);
    final payload = action == 'enroll'
        ? enrollmentRequest(input.text)
        : enrollment
        ? input.text.trim()
        : null;
    setState(() {
      pending = true;
      revocationID = null;
      if (enrollment || action == 'forget') proof = null;
      if (action == 'forget' || action == 'enroll') {
        input.clear();
        observed = false;
      }
    });
    String? value;
    try {
      value = await channel
          .invokeMethod<String>(action, payload)
          .timeout(Duration(seconds: action == 'status' ? 5 : 120));
    } catch (_) {
      value = null;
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
      if ([
        'recovering',
        'connecting',
        'disconnecting',
        'connected',
        'disconnected',
        'installed',
      ].contains(value)) {
        observed = true;
        active = [
          'recovering',
          'connecting',
          'disconnecting',
          'connected',
        ].contains(value);
      } else if (action == 'status' ||
          value == 'unconfigured' ||
          value == 'invalid') {
        active = observed = false;
      }
      message = switch (value) {
        'enrollmentFailed' => 'Enrollment could not be confirmed. Check your device status. If no profile is installed, retry the same invitation or contact your operator.',
        'forgotten' => 'Local profile and device key removed. Enroll again with a new invitation.',
        'cleanupFailed' =>
          'Device cleanup incomplete. Unlock the device and retry removal.',
        'removalFailed' => 'iOS could not remove the configuration. Device credentials were kept.',
        'unconfigured' =>
          'No device profile. Open Device enrollment to get started.',
        'disconnected' => 'Disconnected',
        'recovering' => 'Traffic paused. Retrying up to four times. If this persists, disconnect and reconnect.',
        'connecting' => 'Connecting or restoring the tunnel…',
        'disconnecting' => 'Disconnecting…',
        'connected' =>
          'iOS reported a connected tunnel. Traffic has not been verified.',
        'installed' =>
          'Device profile saved. Connect to authorize the VPN in iOS.',
        'denied' => 'iOS did not save the VPN configuration.',
        'failed' => 'iOS could not start the tunnel.',
        'invalid' => 'Check the enrollment data, certificate validity and access to the device key.',
        'busy' => 'Wait for the current operation or disconnect first.',
        _ => 'Unable to read the iOS VPN status.',
      };
    });
    if (active || value == 'busy') {
      timer = Timer(
        Duration(seconds: value == 'connected' ? 5 : 1),
        () => run('status'),
      );
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true),
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset('assets/fortis_mark.png', height: 64),
                const SizedBox(height: 16),
                const Text(
                  'FortisNet VPN',
                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Device testing only. Enrollment shares your public key and proof with the operator. Connecting routes device traffic through the selected gateway. It sees your source IP, destination addresses and traffic timing. DNS queries go to 1.1.1.1. Use only a trusted operator.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                if (message != null)
                  Text(message!, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                if (revocationID != null) SelectableText(revocationID!),
                if (observed && !active)
                  TextButton(
                    onPressed: pending ? null : () => run('revocationID'),
                    child: const Text('Show device ID for revocation'),
                  ),
                if (observed)
                  FilledButton(
                    onPressed: pending
                        ? null
                        : () => run(active ? 'disconnect' : 'connect'),
                    child: Text(active ? 'Disconnect' : 'Connect'),
                  ),
                TextButton(
                  onPressed: pending ? null : () => run('status'),
                  child: const Text('Check iOS VPN status'),
                ),
                if (!active)
                  ExpansionTile(
                    title: const Text('Device enrollment'),
                    children: [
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
                          onPressed: pending
                              ? null
                              : () => confirmRemoval(context),
                          child: const Text('Forget this device'),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
