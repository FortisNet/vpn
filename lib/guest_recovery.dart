import 'package:material_ui/material_ui.dart';

/// The candidate stays in memory. Only a confirmed replacement is activated.
class GuestRecoveryDialog extends StatefulWidget {
  const GuestRecoveryDialog({
    super.key,
    required this.code,
    required this.activate,
  });
  final String code;
  final Future<bool> Function() activate;

  @override
  State<GuestRecoveryDialog> createState() => _GuestRecoveryDialogState();
}

class _GuestRecoveryDialogState extends State<GuestRecoveryDialog> {
  bool sending = false, unknown = false;
  Future<void> confirm() async {
    if (sending || !matches) return;
    setState(() => sending = true);
    var ok = false;
    try {
      ok = await widget.activate();
    } catch (_) {
      /* Retry the same candidate after a lost reply. */
    }
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      sending = false;
      unknown = true;
    });
  }

  bool checking = false;
  bool matches = false;
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !sending,
    child: AlertDialog(
      title: Text(
        checking ? 'Check your saved code' : 'Save your recovery code',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (unknown)
              Semantics(
                liveRegion: true,
                child: const Text(
                  'Activation unconfirmed. Keep both codes and retry this same code. Do not rely on the new code until confirmed.',
                ),
              ),
            if (!checking) ...[
              const Text(
                'Save this code in a password manager. Anyone with it can take over your VPN profile. Never share it with support.',
              ),
              const SizedBox(height: 12),
              SelectableText(widget.code),
              const SizedBox(height: 12),
              const Text(
                'Confirm within 10 minutes. Your previous code stays active until you confirm.',
              ),
            ] else ...[
              const Text('Paste or enter the full code from your saved copy.'),
              TextField(
                maxLength: 43,
                enabled: !sending,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Saved recovery code',
                ),
                onChanged: (value) =>
                    setState(() => matches = value == widget.code),
              ),
              const Text(
                'On a new device, choose Recover account and use the full code to create a passkey. Recovery signs out the lost device.',
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: sending ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        if (!checking)
          FilledButton(
            onPressed: () => setState(() => checking = true),
            child: const Text('I saved it'),
          )
        else ...[
          TextButton(
            onPressed: sending
                ? null
                : () => setState(() {
                    checking = false;
                    matches = false;
                  }),
            child: const Text('Show again'),
          ),
          FilledButton(
            onPressed: matches && !sending ? confirm : null,
            child: Text(unknown ? 'Retry activation' : 'Activate code'),
          ),
        ],
      ],
    ),
  );
}
