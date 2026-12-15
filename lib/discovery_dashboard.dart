import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'palette.dart';

class DiscoveryDashboard extends StatefulWidget {
  const DiscoveryDashboard({super.key, this.fetch = fetchDirectory});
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

  @override
  void initState() {
    super.initState();
    unawaited(load());
    refresh = Timer.periodic(const Duration(seconds: 30), (_) => load());
  }

  @override
  void dispose() {
    refresh?.cancel();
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
                  const Icon(
                    Icons.shield_outlined,
                    color: Palette.muted,
                    size: 19,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'VPN disconnected',
                    style: TextStyle(color: Palette.muted),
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
                          const Text('Your public IP', style: muted),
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
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Palette.sidebar,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Palette.line),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.dns_outlined,
                        color: Palette.accent,
                        size: 29,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              n.location,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 17,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(n.id, style: muted),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Node IP', style: muted),
                            const SizedBox(height: 6),
                            SelectableText(
                              n.ip,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            n.vpnReady ? 'VPN available' : 'Discovery only',
                            style: TextStyle(
                              color: n.vpnReady
                                  ? Palette.accent
                                  : Palette.muted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Check-in at refresh · ${n.age}s ago',
                            style: muted,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              const Text(
                'This test checks node registration. Your internet traffic still uses your normal connection.',
                style: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
