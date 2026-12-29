import 'package:material_ui/material_ui.dart';

import 'journey_strings.dart';
import 'palette.dart';

/// Shared dashboard and profile tabs. The parent owns the
/// selection so a tap can also trigger page-specific work, such as loading receipts.
class SectionTabs extends StatelessWidget {
  const SectionTabs({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    assert(selectedIndex >= 0 && selectedIndex < labels.length);
    final strings = JourneyStrings.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final fontSize = box.maxWidth < 350 ? 11.0 : 13.0;
        // Every target grows to the height of the tallest translated label.
        return Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.intrinsicHeight,
          children: [
            TableRow(
              children: [
                for (var i = 0; i < labels.length; i++)
                  _tab(i, strings.localize(labels[i]), fontSize),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _tab(int index, String label, double fontSize) {
    final selected = index == selectedIndex;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: () => onSelected(index),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
          alignment: Alignment.center,
          foregroundDecoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 2,
                color: selected ? Palette.accent : Palette.line,
              ),
            ),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              color: selected ? Palette.accent : Palette.secondary,
            ),
          ),
        ),
      ),
    );
  }
}
