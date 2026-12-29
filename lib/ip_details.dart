import 'package:material_ui/material_ui.dart';

import 'journey_strings.dart';
import 'palette.dart';

/// Only display addresses observed by the directory. A selected gateway is
/// not evidence of the address seen by websites, even during a connection.
class IpDetailsButton extends StatelessWidget {
  const IpDetailsButton({
    super.key,
    required this.visible,
    required this.origin,
    required this.disconnected,
    required this.verified,
    required this.child,
    this.masked = false,
  });

  final String? visible, origin;
  final bool disconnected, verified, masked;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => showDialog<void>(
        context: context,
        builder: (context) => _IpDialog(
          visible: masked ? null : visible,
          origin: masked
              ? null
              : disconnected
              ? visible
              : origin,
          masked: masked,
          disconnected: disconnected,
          verified: verified,
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: child,
      ),
    ),
  );
}

class _IpDialog extends StatefulWidget {
  const _IpDialog({
    required this.visible,
    required this.origin,
    required this.masked,
    required this.disconnected,
    required this.verified,
  });

  final String? visible, origin;
  final bool disconnected, verified, masked;

  @override
  State<_IpDialog> createState() => _IpDialogState();
}

class _IpDialogState extends State<_IpDialog> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Don't leave a snapshot of the user's addresses open on return.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = JourneyStrings.of(context).localize;
    final gap = SizedBox(height: AppTheme.cardGap(context));
    Widget address(String label, String? ip, String description) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr(label), style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(
          widget.masked
              ? '••••••••'
              : ip == null || ip.isEmpty
              ? tr('Not available')
              : ip,
          style: const TextStyle(fontSize: 18, color: Palette.accent),
        ),
        Text(tr(description)),
      ],
    );
    return AlertDialog(
      scrollable: true,
      title: Text(tr('Your IP addresses')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'An IP address tells websites where to send the pages you open.',
            ),
          ),
          gap,
          address(
            'Original IP',
            widget.origin,
            widget.disconnected
                ? 'The address your network uses while Fortis VPN is off.'
                : !widget.masked && (widget.origin?.isEmpty ?? true)
                ? 'We did not see your network’s address before the VPN started.'
                : 'The last address we saw before Fortis VPN connected. It can change when you switch networks.',
          ),
          gap,
          address(
            'Visible IP',
            widget.visible,
            'The address FortisNet saw at the last check. Websites usually see this address too.',
          ),
          gap,
          Text(
            tr(
              widget.disconnected
                  ? 'With Fortis VPN off, these addresses are usually the same. Turn it on and websites normally see the VPN server’s address instead.'
                  : widget.verified
                  ? 'Websites you visit through the VPN see the VPN server’s address instead of your network’s address. They can still recognize you if you sign in.'
                  : 'We could not confirm that this address belongs to the VPN. Check your connection status before browsing.',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
      ],
    );
  }
}
