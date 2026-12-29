import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';
import 'palette.dart';
import 'log_search.dart';

/// Accept only the sanitized preview. Rendering and copying share one string.
class LogPreview extends StatelessWidget {
  const LogPreview({
    super.key,
    required this.position,
    required this.label,
    required this.value,
    required this.query,
  });

  final int position;
  final String label;
  final String value;
  final LogSearch query;

  @override
  Widget build(BuildContext context) => LogSection(
    position: position,
    label: label,
    trailing: CopyButton(label: label.toLowerCase(), text: value),
    initiallyExpanded: query.contains(value),
    child: _JsonText(value, query),
  );
}

class LogSection extends StatelessWidget {
  const LogSection({
    super.key,
    required this.position,
    required this.label,
    this.trailing,
    this.initiallyExpanded = false,
    required this.child,
  });
  final int position;
  final String label;
  final Widget? trailing;
  final bool initiallyExpanded;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return ExpansionTile(
      // Positions are stable within the filtered snapshot, even during updates.
      key: PageStorageKey((position, label)),
      initiallyExpanded: initiallyExpanded,
      shape: shape,
      collapsedShape: shape,
      backgroundColor: Palette.background,
      collapsedBackgroundColor: Palette.background,
      controlAffinity: ListTileControlAffinity.leading,
      tilePadding: const EdgeInsets.only(right: 4, left: 8),
      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: Text(
        label,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: Palette.accent,
        ),
      ),
      trailing: trailing,
      children: [child],
    );
  }
}

class _JsonText extends StatelessWidget {
  const _JsonText(this.value, this.query);
  final String value;
  final LogSearch query;

  // Match quoted strings before punctuation, including escaped quotes.
  // Leave whitespace intact so the screen matches the clipboard exactly.
  static final _token = RegExp(
    r'"(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|true|false|null|[{}\[\],:]',
  );

  static Color _color(String token, bool key) {
    if (key) return Palette.accent;
    if (token == '"[masked]"' || token == '"[omitted]"') {
      return Palette.secondary;
    }
    if (token.startsWith('"')) return const Color(0xffc2e8ac);
    if (token == 'true' || token == 'false' || token == 'null') {
      return const Color(0xffd6b5ff);
    }
    if (token.length == 1 && '{}[],:'.contains(token)) return Palette.secondary;
    return Palette.muted;
  }

  Iterable<TextSpan> _spans() sync* {
    var start = 0;
    for (final match in _token.allMatches(value)) {
      if (match.start > start) {
        yield TextSpan(text: value.substring(start, match.start));
      }
      final token = match[0]!;
      final key = token.startsWith('"') && value.startsWith(':', match.end);
      yield query.span(token, style: TextStyle(color: _color(token, key)));
      start = match.end;
    }
    if (start < value.length) yield TextSpan(text: value.substring(start));
  }

  @override
  Widget build(BuildContext context) {
    if (!value.startsWith('{') && !value.startsWith('[')) {
      return query.text(
        value,
        style: const TextStyle(color: Palette.secondary),
      );
    }
    return Text.rich(
      TextSpan(children: _spans().toList()),
      textDirection: TextDirection.ltr,
      style: const TextStyle(
        fontFamily: 'monospace',
        fontSize: 13,
        height: 1.45,
      ),
    );
  }
}
