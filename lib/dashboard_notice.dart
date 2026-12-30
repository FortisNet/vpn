import 'package:material_ui/material_ui.dart';

import 'palette.dart';

enum NoticeKind { information, warning }

/// The caller owns the condition, localized copy and optional action.
/// Showing the card never starts an update or changes VPN state.
class DashboardNotice extends StatelessWidget {
  const DashboardNotice({
    super.key,
    required this.message,
    this.kind = NoticeKind.information,
    this.action,
    this.secondaryAction,
    this.onDismiss,
  });

  final VoidCallback? onDismiss;
  final String message;
  final NoticeKind kind;
  final ({String label, VoidCallback onPressed})? action, secondaryAction;

  @override
  Widget build(BuildContext context) {
    final warning = kind == NoticeKind.warning;
    final accent = warning ? Palette.muted : Palette.accent;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Card(
        elevation: 0,
        color: Color.alphaBlend(accent.withValues(alpha: .07), Palette.surface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: accent.withValues(alpha: .4)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    warning ? Icons.warning_amber_rounded : Icons.info_outline,
                    color: accent,
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      message,
                      style: const TextStyle(
                        color: Palette.text,
                        fontSize: 14,
                        height: 1.45,
                      ),
                    ),
                  ),
                  if (onDismiss != null)
                    IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      onPressed: onDismiss,
                      icon: const Icon(Icons.close, size: 19),
                    ),
                ],
              ),
              if (action != null || secondaryAction != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      for (final button in [?action, ?secondaryAction])
                        TextButton(
                          onPressed: button.onPressed,
                          child: Text(button.label),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
