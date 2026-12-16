import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

// SelectableText exposes a read-only EditableText. The macOS accessibility
// bridge can send startEditing to its static native peer on a value change.
// Keep this a plain text node and expose copying as a separate action.
class CopyableValue extends StatelessWidget {
  const CopyableValue(
    this.value, {
    required this.label,
    required this.style,
    super.key,
  });

  final String? value;
  final String label;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final text = value;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(text ?? '—', style: style)),
        if (text != null) CopyButton(text: text, label: label),
      ],
    );
  }
}

class CopyButton extends StatelessWidget {
  const CopyButton({required this.text, required this.label, super.key});
  final String text;
  final String label;

  Future<void> _copy(BuildContext context) async {
    var message = '$label copied';
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } on PlatformException {
      message = 'Could not copy to the clipboard.';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Copy $label',
    excludeFromSemantics: true,
    child: IconButton(
      onPressed: () => _copy(context),
      icon: Icon(Icons.copy_outlined, size: 19, semanticLabel: 'Copy $label'),
    ),
  );
}
