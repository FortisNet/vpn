import 'server_search.dart';
import 'journey_strings.dart';

import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'Service/node_load.dart';
import 'palette.dart';
import 'country_label.dart';
import 'Service/country_region.dart';

class CountryHeader extends StatefulWidget {
  const CountryHeader({
    super.key,
    required this.name,
    this.search,
    required this.nodes,
    required this.onConnect,
    this.onToggle,
    this.selected = false,
    this.switching = false,
    this.expanded = true,
    this.fresh = true,
  });
  final String name;
  final ServerSearch? search;
  final List<RegisteredNode> nodes;
  final VoidCallback? onToggle, onConnect;
  final bool expanded, fresh, selected, switching;
  @override
  State<CountryHeader> createState() => _CountryHeaderState();
}

class _CountryHeaderState extends State<CountryHeader> {
  bool hover = false, focus = false;
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onConnect != null;
    final region = CountryRegion.lookup(widget.name)?.region;
    final highlighted = hover || focus;
    final header = Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            enabled: enabled,
            selected: widget.selected,
            label: JourneyStrings.of(context).connectTo(widget.name),
            value: [
              if (region != null) region.label,
              widget.fresh ? countryLoad(widget.nodes) : 'CPU unavailable',
            ].join(', '),
            excludeSemantics: true,
            onTap: widget.onConnect,
            child: MouseRegion(
              onEnter: (_) => setState(() => hover = true),
              onExit: (_) => setState(() => hover = false),
              child: AnimatedContainer(
                key: ValueKey('country-background-${widget.name}'),
                duration: const Duration(milliseconds: 120),
                decoration: BoxDecoration(
                  color: highlighted ? Palette.rowHover : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('country-${widget.name}'),
                    onTap: widget.onConnect,
                    onFocusChange: (v) => setState(() => focus = v),
                    hoverColor: Colors.transparent,
                    focusColor: Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Text(
                              countryFlag(widget.name),
                              style: const TextStyle(fontSize: 22, height: 1),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: CountryLabel(
                                widget.name,
                                search: widget.search,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w400,
                                  color: Palette.text,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            if ((highlighted ||
                                    Platform.isAndroid ||
                                    Platform.isIOS) &&
                                MediaQuery.textScalerOf(context).scale(13) <=
                                    20)
                              Text(
                                JourneyStrings.of(context).localize(
                                  widget.switching
                                      ? (widget.selected
                                            ? 'Connected'
                                            : 'Switch')
                                      : 'Connect',
                                ),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: enabled
                                      ? Palette.text
                                      : Palette.secondary,
                                ),
                              )
                            else
                              Icon(
                                Icons.swap_horiz,
                                size: 22,
                                color: enabled
                                    ? Palette.secondary
                                    : const Color(0xff697d88),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (widget.onToggle != null)
          IconButton(
            key: ValueKey('expand-${widget.name}'),
            tooltip:
                '${widget.expanded ? "Collapse" : "Expand"} ${widget.name}',
            onPressed: widget.onToggle,
            color: Palette.secondary,
            icon: Icon(
              widget.expanded ? Icons.arrow_drop_up : Icons.arrow_drop_down,
            ),
          ),
      ],
    );

    return DecoratedBox(
      key: ValueKey('country-group-${widget.name}'),
      decoration: BoxDecoration(
        color: widget.selected
            ? Palette.selectedNode
            : widget.expanded
            ? Palette.surface
            : Colors.transparent,
        borderRadius: widget.expanded
            ? const BorderRadius.vertical(top: Radius.circular(14))
            : BorderRadius.circular(14),
      ),
      child: header,
    );
  }
}

/// Continue the header background on each lazy list item, rounding only
/// the final row so offscreen servers do not need to be laid out together.
class CountryNodeRow extends StatelessWidget {
  const CountryNodeRow({super.key, required this.last, required this.child});

  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: last ? const EdgeInsets.only(bottom: 6) : null,
    decoration: BoxDecoration(
      color: Palette.surface,
      borderRadius: last
          ? const BorderRadius.vertical(bottom: Radius.circular(14))
          : null,
    ),
    padding: EdgeInsets.only(bottom: last ? 6 : 4),
    child: child,
  );
}
