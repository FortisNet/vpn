import 'package:material_ui/material_ui.dart';

/// The candidate stays in memory. Only a confirmed replacement is activated.
class GuestRecoveryDialog extends StatefulWidget {
  const GuestRecoveryDialog({super.key, required this.code});
  final String code;

  @override
  State<GuestRecoveryDialog> createState() => _GuestRecoveryDialogState();
}

class _GuestRecoveryDialogState extends State<GuestRecoveryDialog> {
  bool checking = false;
  bool matches = false;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(checking ? 'Check your saved code' : 'Save your recovery code'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
            const Text(
              'Enter the last six characters from your saved copy. Capital letters matter.',
            ),
            TextField(
              maxLength: 6,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Last six characters',
              ),
              onChanged: (value) => setState(
                () =>
                    matches = value.length == 6 && widget.code.endsWith(value),
              ),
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
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancel'),
      ),
      if (!checking)
        FilledButton(
          onPressed: () => setState(() => checking = true),
          child: const Text('I saved it'),
        )
      else ...[
        TextButton(
          onPressed: () => setState(() {
            checking = false;
            matches = false;
          }),
          child: const Text('Show again'),
        ),
        FilledButton(
          onPressed: matches ? () => Navigator.pop(context, true) : null,
          child: const Text('Activate code'),
        ),
      ],
    ],
  );
}
