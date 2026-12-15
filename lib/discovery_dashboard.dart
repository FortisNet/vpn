import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'palette.dart';
import 'Service/mac_session.dart';

class DiscoveryDashboard extends StatefulWidget {
  const DiscoveryDashboard({
    super.key,
    this.fetch = fetchDirectory,
    this.createSession = NativeMacSession.new,
  });
  final MacSession Function() createSession;
  final Future<DirectorySnapshot> Function() fetch;

  @override
  State<DiscoveryDashboard> createState() => _DiscoveryDashboardState();
}

class _DiscoveryDashboardState extends State<DiscoveryDashboard> {
  DirectorySnapshot? snapshot;
  Timer? refresh;
  String? message;
  bool busy = false;
  DateTime? updated;
  RegisteredNode? selected;
  MacSession? session;
  ProbeStatus? status;
  String? failure;
  bool stopping = false;

  bool get canConnect =>
      snapshot?.nodes.any(
        (node) =>
            node.probeEnabled &&
            node.id == selected?.id &&
            node.ip == selected?.ip,
      ) ??
      false;

  Future<void> connect() async {
    final target = selected;
    if (session != null || stopping || target == null || !canConnect) {
      return;
    }
    final worker = widget.createSession();
    final progress = ProbeStatus(target.ip);
    setState(() {
      session = worker;
      status = progress;
      failure = null;
    });
    String error = 'The tunnel closed. Try connecting again.';
    try {
      await for (final event in worker.start(target.ip)) {
        if (!mounted || worker != session) break;
        if (event == 'ERROR enrollment') error = 'Device enrollment failed. Check the test network and available slots.';
        if (event == 'ERROR wrongGateway') {
          error = 'The signed profile is for a different gateway.';
        }
        if (event == 'ERROR keychain') {
          error = 'The device key is unavailable. Check Keychain access.';
        }
        if (event == 'ERROR probe') {
          error = 'The tunnel exit could not be verified.';
        }
        progress.receive(event);
        setState(() {});
      }
    } catch (_) {
      if (progress.text == 'Connecting…') {
        error = 'Could not start FortisWire. Use the Mac test build.';
      }
    } finally {
      await worker.stop();
      if (mounted && worker == session) {
        setState(() {
          session = null;
          status = null;
          failure = error;
        });
      }
    }
  }

  Future<void> disconnect() async {
    final worker = session;
    if (worker == null) return;
    setState(() {
      session = null;
      status = null;
      stopping = true;
    });
    await worker.stop();
    if (mounted) setState(() => stopping = false);
  }

  @override
  void initState() {
    super.initState();
    unawaited(load());
    refresh = Timer.periodic(const Duration(seconds: 30), (_) => load());
  }

  @override
  void dispose() {
    refresh?.cancel();
    unawaited(session?.stop());
    super.dispose();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() => busy = true);
    DirectorySnapshot? next;
    String? error;
    try {
      next = await widget.fetch();
    } on DirectoryRestricted {
      error =
          'This test directory is restricted. Retry from the approved network.';
    } catch (_) {
      error =
          'Could not reach the node directory. Check your network and refresh.';
    }
    if (!mounted) return;
    setState(() {
      final prior = selected;
      if (session == null) {
        selected = next?.nodes
            .where(
              (n) => n.id == prior?.id && n.ip == prior?.ip && n.probeEnabled,
            )
            .firstOrNull;
        if (prior == null &&
            next?.nodes.length == 1 &&
            next!.nodes.single.probeEnabled) {
          selected = next.nodes.single;
        }
      }
      snapshot = next;
      message = error;
      updated = DateTime.now();
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final data = snapshot;
    const muted = TextStyle(color: Palette.secondary);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
            children: [
              Row(
                children: [
                  Image.asset('assets/fortis_mark.png', width: 32, height: 32),
                  const SizedBox(width: 12),
                  const Text(
                    'Fortis VPN',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.shield_outlined,
                    color: status?.verified == true
                        ? Palette.accent
                        : Palette.muted,
                    size: 19,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    status?.verified == true
                        ? 'Test tunnel connected'
                        : session == null
                        ? 'VPN disconnected'
                        : 'Connecting…',
                    style: TextStyle(
                      color: status?.verified == true
                          ? Palette.accent
                          : Palette.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 36),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Palette.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Palette.line),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Your Mac’s public IP', style: muted),
                          const SizedBox(height: 8),
                          SelectableText(
                            data?.clientIp ?? '—',
                            style: const TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text(
                          'vpn.fortisnet.io',
                          style: TextStyle(color: Palette.accent),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          data == null
                              ? 'Test directory'
                              : 'Updated ${updated.toString().substring(11, 19)} · Every 30 seconds',
                          style: muted,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),
              Row(
                children: [
                  const Text(
                    'Registered nodes',
                    style: TextStyle(fontSize: 23, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: busy ? null : load,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (busy) const LinearProgressIndicator(minHeight: 2),
              if (message != null)
                Text(message!, style: const TextStyle(color: Palette.muted)),
              if (data != null && data.nodes.isEmpty)
                const Text(
                  'No nodes have checked in during the last 90 seconds.',
                  style: muted,
                ),
              for (final n in data?.nodes ?? const <RegisteredNode>[])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Material(
                    color: selected?.id == n.id
                        ? Palette.surface
                        : Palette.sidebar,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: selected?.id == n.id
                            ? Palette.accent
                            : Palette.line,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: !n.probeEnabled || session != null || stopping
                          ? null
                          : () => setState(() {
                              selected = n;
                              failure = null;
                            }),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          children: [
                            Icon(
                              selected?.id == n.id
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_off,
                              color: Palette.accent,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    n.location,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(n.id, style: muted),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Node IP', style: muted),
                                  const SizedBox(height: 5),
                                  Text(
                                    n.ip,
                                    style: const TextStyle(fontSize: 17),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  n.probeEnabled
                                      ? 'FortisWire test'
                                      : 'Discovery only',
                                  style: TextStyle(
                                    color: n.probeEnabled
                                        ? Palette.accent
                                        : Palette.muted,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  'Last check-in · ${n.age}s ago',
                                  style: muted,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      failure ??
                          status?.text ??
                          (selected == null
                              ? 'Select a test node'
                              : 'Selected · ${selected!.location}'),
                      style: TextStyle(
                        color: failure != null ? Palette.muted : Palette.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(158, 46),
                      backgroundColor: Palette.accent,
                      foregroundColor: Palette.darkInk,
                    ),
                    onPressed: stopping
                        ? null
                        : session != null
                        ? disconnect
                        : canConnect
                        ? connect
                        : null,
                    icon: const Icon(Icons.power_settings_new),
                    label: Text(
                      stopping
                          ? 'Disconnecting…'
                          : session == null
                          ? 'Connect'
                          : status?.verified == true
                          ? 'Disconnect'
                          : 'Cancel',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                'Only the FortisWire test runs through this tunnel. Other apps and system DNS still use your normal connection.',
                style: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
