import 'package:material_ui/material_ui.dart';

import 'diagnostics.dart';
import 'palette.dart';

/// A search is captured when opening the sheet. Only sanitized event text
/// is searched, rendered or used to explain a match in the results list.
class LogSearch {
  LogSearch(String input) {
    for (final term in input.toLowerCase().split(RegExp(r'\s+')).toSet()) {
      if (term.isEmpty) continue;
      final explicit = term.startsWith('#');
      final number = int.tryParse(explicit ? term.substring(1) : term);
      if (number == null) {
        words.add(term);
      } else if (explicit) {
        ids.add(number);
      } else {
        numbers.add(number);
      }
    }
  }

  final words = <String>[];
  final ids = <int>{};
  final numbers = <int>{};
  bool get active => words.isNotEmpty || ids.isNotEmpty || numbers.isNotEmpty;

  bool matches(DiagnosticEvent event) =>
      ids.every((id) => id == event.id) &&
      numbers.every((n) => n == event.id || n == event.status) &&
      words.every((term) => event.searchText.contains(term));

  bool contains(String text) =>
      words.isNotEmpty && words.any(text.toLowerCase().contains);

  // A numeric query matches IDs and HTTP codes only, never timestamps.
  static final _number = RegExp(r'#(\d+)|HTTP (\d+)');
  static const mark = TextStyle(
    backgroundColor: Color(0xffffda85),
    color: Palette.darkInk,
  );

  TextSpan span(String text, {TextStyle? style}) {
    if (!active) return TextSpan(text: text, style: style);
    final ranges = <(int, int)>[];
    final lower = text.toLowerCase();
    for (final term in words) {
      var i = lower.indexOf(term);
      while (i >= 0) {
        ranges.add((i, i + term.length));
        i = lower.indexOf(term, i + term.length);
      }
    }
    if (ids.isNotEmpty || numbers.isNotEmpty) {
      for (final match in _number.allMatches(text)) {
        final id = match[1] != null;
        final n = int.tryParse(match[1] ?? match[2]!);
        if ((id && ids.contains(n)) || numbers.contains(n)) {
          ranges.add((match.start + (id ? 0 : 5), match.end));
        }
      }
    }
    if (ranges.isEmpty) return TextSpan(text: text, style: style);
    ranges.sort((a, b) => a.$1.compareTo(b.$1));
    final spans = <TextSpan>[];
    int cursor = 0;
    for (final (start, end) in ranges) {
      if (end <= cursor) continue;
      if (start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, start)));
        cursor = start;
      }
      spans.add(TextSpan(text: text.substring(cursor, end), style: mark));
      cursor = end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return TextSpan(style: style, children: spans);
  }

  Text text(String value, {required TextStyle style}) =>
      Text.rich(span(value), style: style);

  /// Show the matching field when the abbreviated list row hides the hit.
  String? contextLine(DiagnosticEvent event, String visible) {
    if (words.isEmpty) return null;
    final hidden = words
        .where((term) => !visible.toLowerCase().contains(term))
        .toList();
    if (hidden.isEmpty) return null;
    final snippets = <String>{};
    for (final value in [
      event.source,
      ...event.details.values,
      ...event.previews.values,
      event.line,
      if (event.pending) 'Pending',
      if (event.failed) 'Failure',
      if (event.start != null || event.pending)
        (event.start ?? event.time).toLocal().toIso8601String().substring(
          11,
          19,
        ),
    ]) {
      for (final line in value.split('\n')) {
        if (!hidden.any(line.toLowerCase().contains)) continue;
        snippets.add(line.trim());
        hidden.removeWhere(line.toLowerCase().contains);
        if (hidden.isEmpty) return snippets.join(' · ');
      }
    }
    return snippets.isEmpty ? null : snippets.join(' · ');
  }
}
