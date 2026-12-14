import 'package:material_ui/material_ui.dart';

import 'Service/fortiswire.dart';

class AdvancedConnectDialog extends StatefulWidget {
  const AdvancedConnectDialog({this.canConnect, super.key});

  final bool Function(String)? canConnect;

  @override
  State<AdvancedConnectDialog> createState() => _AdvancedConnectDialogState();
}

class _AdvancedConnectDialogState extends State<AdvancedConnectDialog> {
  final _key = TextEditingController();
  final _mtu = FortisWire.bundledMtu();
  bool _denied = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _test() {
    final allowed = widget.canConnect?.call(_key.text) ?? false;
    _key.clear();
    if (allowed) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _denied = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('FortisWire diagnostics'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _mtu == null
                ? 'Compatible codec unavailable.'
                : 'Codec self-test passed. Inner MTU $_mtu bytes.',
          ),
          const Text('Desktop preview only. No VPN tunnel is active.'),
          if (widget.canConnect != null) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _key,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              onSubmitted: (_) => _test(),
              decoration: InputDecoration(
                labelText: 'Test key',
                helperText: 'Any sample value works. Never enter a real key.',
                errorText: _denied
                    ? 'Test access denied or debug library unavailable.'
                    : null,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        if (widget.canConnect != null)
          FilledButton(onPressed: _test, child: const Text('Connect preview')),
      ],
    );
  }
}
