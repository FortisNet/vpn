import 'package:material_ui/material_ui.dart';

import 'journey_strings.dart';
import 'palette.dart';

/// Only display addresses observed by the directory. A selected gateway is
/// not evidence of the address seen by websites, even during a connection.
class IpDetailsButton extends StatefulWidget {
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
  State<IpDetailsButton> createState() => _IpDetailsButtonState();
}

class _IpDetailsButtonState extends State<IpDetailsButton> {
  // The dialog lives on a separate route. Feed it the current state rather
  // than capturing "verified" when it opened. Never retain the button tree.
  final _dialog = ValueNotifier<_IpDialog?>(null);
  DialogRoute<void>? _route;

  _IpDialog get snapshot => _IpDialog(
    visible: widget.masked ? null : widget.visible,
    origin: widget.masked
        ? null
        : widget.disconnected
        ? widget.visible
        : widget.origin,
    masked: widget.masked,
    disconnected: widget.disconnected,
    verified: widget.verified,
  );

  @override
  void didUpdateWidget(IpDetailsButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _route != null) _dialog.value = snapshot;
    });
  }

  @override
  void dispose() {
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
    _dialog.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_route != null) return;
    _dialog.value = snapshot;
    final route = DialogRoute<void>(
      context: context,
      builder: (_) => ValueListenableBuilder(
        valueListenable: _dialog,
        builder: (_, value, _) => value ?? const SizedBox.shrink(),
      ),
    );
    _route = route;
    await Navigator.of(context, rootNavigator: true).push(route);
    if (mounted) {
      _route = null;
      await route.completed;
      if (mounted && _route == null) _dialog.value = null;
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: _open,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: widget.child,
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
    final text = Theme.of(context).textTheme;
    Widget address(String label, String? ip, String description) =>
        Card.outlined(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(label), style: text.bodySmall),
                const SizedBox(height: 4),
                Text(
                  widget.masked
                      ? '••••••••'
                      : ip == null || ip.isEmpty
                      ? tr('Not available')
                      : ip,
                  style: text.bodyMedium,
                ),
                const SizedBox(height: 6),
                Text(tr(description), style: text.bodySmall),
              ],
            ),
          ),
        );
    return AlertDialog(
      scrollable: true,
      title: Text(tr('Your IP addresses')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          address(
            'Original IP',
            widget.origin,
            widget.disconnected
                ? 'The address your network uses while Fortis VPN is off.'
                : !widget.masked && (widget.origin?.isEmpty ?? true)
                ? 'We did not see your network’s address before the VPN started.'
                : 'Your network’s last known address before the VPN connected.',
          ),
          gap,
          address(
            'Visible IP',
            widget.visible,
            'The address websites usually see, based on our last check.',
          ),
          gap,
          Text(
            tr(
              widget.disconnected
                  ? 'With Fortis VPN off, these addresses usually match. Turn it on to show websites the VPN server’s address.'
                  : widget.verified
                  ? 'Websites you visit through the VPN see the server’s address. They can still recognize you if you sign in.'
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
