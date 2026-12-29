import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';
import 'ip_details.dart';
import 'journey_strings.dart';
import 'palette.dart';

class ConnectionHeader extends StatelessWidget {
  const ConnectionHeader({
    super.key,
    required this.status,
    required this.verified,
    required this.disconnected,
    required this.publicIp,
    this.originIp,
    required this.hideIp,
    required this.expanded,
    required this.onToggle,
    required this.action,
    required this.onPressed,
  });

  final String? status;
  final String action;
  final bool verified, disconnected, hideIp, expanded;
  final String? publicIp, originIp;
  final VoidCallback onToggle;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ip = IpDetailsButton(
      visible: publicIp,
      origin: originIp,
      disconnected: disconnected,
      verified: verified,
      masked: hideIp,
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            Text(
              '${JourneyStrings.of(context).localize('Visible IP')}: ',
              style: const TextStyle(fontSize: 15),
            ),
            if (hideIp)
              const Text('••••••••')
            else
              Flexible(
                child: CopyableValue(
                  publicIp,
                  label: 'public IP',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    final color = verified
        ? Palette.accent
        : disconnected
        ? const Color(0xffff627c)
        : Palette.muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: status == null
                  ? ip
                  : Semantics(
                      liveRegion: true,
                      child: Text(
                        JourneyStrings.of(context).localize(status!),
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w800,
                          fontSize: 20,
                        ),
                      ),
                    ),
            ),
            IconButton(
              tooltip: JourneyStrings.of(context)
                  .localize(expanded ? 'Hide globe' : 'Show globe'),
              onPressed: onToggle,
              style: IconButton.styleFrom(
                backgroundColor: Palette.surface,
                foregroundColor: Palette.text,
              ),
              icon: Icon(expanded ? Icons.chevron_left : Icons.chevron_right),
            ),
          ],
        ),
        if (status != null) ip,
        const SizedBox(height: 10),
        FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: verified
                ? Palette.surface
                : const Color(0xff6947ed),
            foregroundColor: Colors.white,
            side: action == 'Quick Connect'
                ? const BorderSide(color: Colors.white54)
                : null,
            minimumSize: const Size(double.infinity, 46),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Text(JourneyStrings.of(context).localize(action)),
        ),
      ],
    );
  }
}
