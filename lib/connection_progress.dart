import 'package:material_ui/material_ui.dart';

import 'palette.dart';

/// Each step follows a directory or native state. The handshake doesn't expose
/// individual protocol messages, and a standby may already be authenticated.
enum ConnectionStep {
  checking(
    Icons.dns_outlined,
    'Checking availability',
    'Looking for a ready VPN gateway.',
  ),
  preparing(
    Icons.shield_outlined,
    'Preparing FortisWire',
    'Checking device access and VPN settings.',
  ),
  permission(
    Icons.shield_outlined,
    'Waiting for permission',
    'Allow Android to set up the VPN tunnel.',
  ),
  handshake(
    Icons.key_rounded,
    'FortisWire handshake',
    'Authentication and key exchange secure the tunnel.',
  ),
  switching(
    Icons.swap_horiz,
    'Switching gateways',
    'FortisWire checks the new gateway’s authentication and encrypted path before moving traffic.',
  ),
  recovering(
    Icons.sync,
    'Reconnecting',
    'FortisWire is trying to restore the encrypted tunnel.',
  ),
  verifying(
    Icons.public,
    'Checking the exit',
    'Confirming that internet traffic leaves through the new gateway.',
  );

  const ConnectionStep(this.icon, this.title, this.description);
  final IconData icon;
  final String title, description;
}

class ConnectionProgress extends StatelessWidget {
  const ConnectionProgress(this.step, {super.key, this.target});
  final ConnectionStep step;
  final String? target;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        color: Palette.surface,
        border: Border(top: BorderSide(color: Palette.line)),
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              Icon(step.icon, size: 18, color: Palette.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      children: [
                        Text(
                          step.title,
                          style: const TextStyle(
                            color: Palette.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (target != null)
                          Text(
                            'IP · $target',
                            style: const TextStyle(
                              color: Palette.text,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      step.description,
                      style: const TextStyle(
                        color: Palette.secondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
