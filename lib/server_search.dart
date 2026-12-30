import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'Service/country_region.dart';
import 'Service/preview_vpn_service.dart';
import 'Service/node_load.dart';
import 'journey_strings.dart';
import 'palette.dart';

/// Each word must match this same server. Escape user input so dots in an
/// address and characters like '[' are literal, including in highlights.
class ServerSearch {
  ServerSearch(String input, {required this.hideIp})
    : terms = input
          .trim()
          .split(RegExp(r'[\s,]+'))
          .where((word) => word.isNotEmpty)
          .toSet()
          .map(
            (word) => RegExp(
              RegExp.escape(word),
              caseSensitive: false,
              unicode: true,
            ),
          )
          .toList();

  final bool hideIp;
  final List<RegExp> terms;
  bool get active => terms.isNotEmpty;

  static final _codes = {
    for (final entry in previewLocations) entry.country: entry.countryCode,
    for (final region in CountryRegion.values)
      for (final entry in region.members.entries) entry.value: entry.key,
  };

  bool _alias(RegExp term, String country) =>
      term.pattern.length == 2 &&
      (term.hasMatch(_codes[country] ?? '') ||
          (country == 'United Kingdom' && term.hasMatch('UK')));

  bool matches(RegisteredNode node) {
    if (!active) return true;
    final country = node.country;
    final city = node.city;
    return terms.every(
      (term) =>
          term.hasMatch(country) ||
          term.hasMatch(city) ||
          (!hideIp && term.hasMatch(node.ip)) ||
          _alias(term, country),
    );
  }

  static const mark = TextStyle(
    backgroundColor: Color(0xffffda85),
    color: Palette.darkInk,
  );

  Text label(
    String value, {
    required TextStyle style,
    String? semanticsLabel,
    bool country = false,
    String suffix = '',
  }) {
    final ranges = [for (final term in terms) ...term.allMatches(value)]
      ..sort((a, b) => a.start.compareTo(b.start));
    // A directory abbreviation such as UK may not occur in the printed name.
    final alias =
        country && ranges.isEmpty && terms.any((term) => _alias(term, value));
    if (ranges.isEmpty && !alias) {
      return Text(
        value + suffix,
        style: style,
        semanticsLabel: semanticsLabel,
        maxLines: country ? 1 : null,
        overflow: country ? TextOverflow.ellipsis : null,
      );
    }
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final match in ranges) {
      if (match.end <= cursor) continue;
      if (match.start > cursor) {
        spans.add(TextSpan(text: value.substring(cursor, match.start)));
        cursor = match.start;
      }
      spans.add(
        TextSpan(text: value.substring(cursor, match.end), style: mark),
      );
      cursor = match.end;
    }
    if (cursor < value.length || suffix.isNotEmpty) {
      spans.add(
        TextSpan(
          text: value.substring(cursor) + suffix,
          style: alias ? mark : null,
        ),
      );
    }
    return Text.rich(
      TextSpan(children: spans),
      style: style,
      semanticsLabel: semanticsLabel,
      maxLines: country ? 1 : null,
      overflow: country ? TextOverflow.ellipsis : null,
    );
  }
}

class ServerSearchField extends StatelessWidget {
  const ServerSearchField({
    super.key,
    required this.controller,
    required this.onChanged,
  });
  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    return TextField(
      controller: controller,
      onChanged: (_) => onChanged(),
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      // Filtering runs on each edit. Keep the first country and server
      // visible above the keyboard so closing it is never a search step.
      textInputAction: TextInputAction.done,
      scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 172),
      onTapOutside: (_) => FocusScope.of(context).unfocus(),
      decoration: InputDecoration(
        hintText: strings.localize('Servers'),
        hintStyle: const TextStyle(color: Palette.secondary),
        prefixIcon: const Icon(Icons.search, color: Palette.accent),
        filled: true,
        fillColor: Palette.surface,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: strings.localize('Clear search'),
                onPressed: () {
                  controller.clear();
                  onChanged();
                },
                icon: const Icon(Icons.close),
              ),
      ),
    );
  }
}
