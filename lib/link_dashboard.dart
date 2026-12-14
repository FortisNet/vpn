import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'Service/fortis_link.dart';
import 'desktop_tray.dart';
import 'palette.dart';

class LinkDashboard extends StatefulWidget {
  const LinkDashboard({super.key, required this.path, this.tray});
  final String path;
  final DesktopTray? tray;

  @override
  State<LinkDashboard> createState() => _LinkDashboardState();
}

class _LinkDashboardState extends State<LinkDashboard> {
  late final link = FortisLink(widget.path);
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    link.addListener(_changed);
    unawaited(_startTray());
  }

  Future<void> _startTray() async {
    try {
      await widget.tray?.start((_) => link.toggle());
      if (mounted) {
        _ready = true;
        _changed();
      }
    } catch (_) {
      debugPrint('System tray unavailable');
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (_ready && widget.tray != null) {
      final snapshot = TraySnapshot(
        nodes: const [],
        connected: null,
        busy: link.busy,
        error: null,
        linkStatus: link.status,
        linkActive: link.active,
      );
      unawaited(
        widget.tray!.update(snapshot).catchError((Object _) {
          debugPrint('System tray update unavailable');
        }),
      );
    }
  }

  @override
  void dispose() {
    link.dispose();
    widget.tray?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final opening = link.state == LinkState.opening;
    final details = switch (link.state) {
      LinkState.diagnostic => 'The private DNS test passed. This device’s traffic stays on its usual network.',
      LinkState.internet =>
        link.direct
            ? 'Linux tunnel active. Flutter verified HTTPS from the assigned VPN address.'
            : 'Flutter reached example.com over HTTPS through FortisWire and Node OS. Other Mac apps and system DNS are unchanged.',
      LinkState.routed => 'The Linux test client routes only 192.0.2.2 through the tunnel. Desktop traffic and DNS are unchanged.',
      LinkState.failed => 'Check the local agent, peer and certificates. No preview connection was substituted.',
      LinkState.opening =>
        link.internet
            ? 'Verifying the server certificate, tunnel DNS and an HTTPS request from Flutter.'
            : 'Waiting for both certificate checks and an encrypted response from fortis.test.',
      LinkState.closing =>
        'Waiting for the local agent to release the session.',
      LinkState.down =>
        link.direct
            ? 'Connect this Linux network namespace to Node OS. The agent manages the default route until disconnect.'
            : link.internet
            ? 'Connect the isolated Linux client to Node OS and send an HTTPS request from Flutter. Your desktop routes stay unchanged.'
            : 'Connect to the configured test peer. This lab link provides no internet exit.',
    };
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Palette.sidebar,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Palette.line),
              ),
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        Image.asset('assets/fortis_mark.png', width: 32),
                        const Text(
                          'FortisWire',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          link.internet ? 'INTERNET TEST' : 'PRIVATE LAB',
                          style: const TextStyle(
                            color: Palette.muted,
                            letterSpacing: 1.3,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 36),
                    Icon(
                      link.active
                          ? Icons.verified_user_outlined
                          : Icons.shield_outlined,
                      size: 54,
                      color: link.active ? Palette.accent : Palette.secondary,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      link.status,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      details,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Palette.secondary,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 30),
                    FilledButton(
                      onPressed: link.state == LinkState.closing
                          ? null
                          : link.toggle,
                      child: Text(
                        opening
                            ? 'Cancel'
                            : link.active
                            ? 'Disconnect'
                            : 'Connect to peer',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
