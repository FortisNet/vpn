import 'package:material_ui/material_ui.dart';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;

class RecoveryRejected implements Exception {
  const RecoveryRejected(this.reason);
  final String reason;
}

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
  String? rejected;
  Future<void> confirm() async {
    if (sending || !matches) return;
    setState(() => sending = true);
    var ok = false;
    try {
      ok = await widget.activate();
    } on RecoveryRejected catch (e) {
      if (mounted) {
        setState(() {
          sending = false;
          unknown = false;
          rejected = e.reason;
        });
      }
      return;
    } catch (_) {
      /* Retry the same candidate after a lost reply. */
    }
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, 'active');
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
    canPop: !sending && !unknown,
    child: AlertDialog(
      title: Text(
        checking ? 'Check your saved code' : 'Save your recovery code',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (rejected != null)
              Semantics(liveRegion: true, child: Text(rejected!)),
            if (unknown)
              Semantics(
                liveRegion: true,
                child: const Text(
                  'Activation unconfirmed. Keep both codes and retry this same code. Do not rely on the new code until confirmed.',
                ),
              ),
            if (rejected == null && !checking) ...[
              const Text(
                'Save this code in a password manager. Paid profiles also require approval from an enrolled device. Keep a separate passkey. Never share it with support.',
              ),
              const SizedBox(height: 12),
              SelectableText(widget.code),
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: widget.code));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Copied. Clear your clipboard after saving.',
                        ),
                      ),
                    );
                  }
                },
                child: const Text('Copy code'),
              ),
              const SizedBox(height: 12),
              const Text(
                'Confirm within 10 minutes. Your previous code stays active until you confirm.',
              ),
            ] else if (rejected == null) ...[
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
          onPressed: sending
              ? null
              : () => Navigator.pop(context, unknown ? 'unknown' : 'cancel'),
          child: const Text('Cancel'),
        ),
        if (rejected != null)
          FilledButton(
            onPressed: () => Navigator.pop(context, "replace"),
            child: const Text("Create a new code"),
          )
        else if (!checking)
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
