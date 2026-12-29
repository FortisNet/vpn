import 'package:material_ui/material_ui.dart';

import 'palette.dart';

/// Shared grip for the resource footer and log sheet. The surrounding
/// sheet owns the drag gesture, including touches directly on the grip.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key, required this.gripKey});

  final Key gripKey;

  @override
  Widget build(BuildContext context) {
    // An already-open route can retain its original handle after hot reload.
    // Only draw our grip when the surrounding sheet has none of its own.
    final sheet = context.findAncestorWidgetOfExactType<BottomSheet>();
    if (sheet != null &&
        (sheet.showDragHandle ??
            (sheet.enableDrag &&
                Theme.of(context).bottomSheetTheme.showDragHandle == true))) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Container(
          key: gripKey,
          height: AppTheme.gripSize.height,
          width: AppTheme.gripSize.width,
          decoration: BoxDecoration(
            color: AppTheme.gripColor,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
      ),
    );
  }
}
