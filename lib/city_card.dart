import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'Service/node_load.dart';
import 'palette.dart';
import 'journey_strings.dart';

class CityCard extends StatefulWidget {
  const CityCard({
    super.key,
    required this.node,
    required this.selected,
    required this.onTap,
    required this.action,
  });

  final RegisteredNode node;
  final bool selected;
  final VoidCallback? onTap;
  final String? action;

  @override
  State<CityCard> createState() => _CityCardState();
}

class _CityCardState extends State<CityCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final highlighted = _hovered || _focused;
    const radius = BorderRadius.all(Radius.circular(9));
    return Semantics(
      button: widget.action != null,
      selected: widget.selected,
      enabled: widget.onTap != null,
      onTap: widget.onTap,
      excludeSemantics: true,
      label: widget.action == 'Connect'
          ? JourneyStrings.of(context).connectTo(node.city)
          : [if (widget.action != null) widget.action!, node.city].join(' · '),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (value) => setState(() => _focused = value),
          child: Material(
            color: highlighted
                ? Palette.rowHover
                : widget.selected
                ? Palette.selectedNode
                : Palette.sidebar,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(
                color: widget.selected ? Palette.accent : Palette.line,
              ),
            ),
            child: InkWell(
              borderRadius: radius,
              hoverColor: Colors.transparent,
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.location_on_outlined,
                      size: 15,
                      color: widget.selected
                          ? Palette.accent
                          : Palette.secondary,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            node.city,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            node.ip,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Palette.secondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      flex: 4,
                      child: FittedBox(
                        alignment: Alignment.centerRight,
                        fit: BoxFit.scaleDown,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              node.vpnReady
                                  ? 'FortisWire'
                                  : node.saved
                                  ? 'Saved'
                                  : 'Discovery only',
                              style: TextStyle(
                                color: node.vpnReady
                                    ? Palette.accent
                                    : Palette.muted,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              node.loadLabel,
                              style: const TextStyle(
                                color: Palette.secondary,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.action case final label?)
                      SizedBox(
                        key: ValueKey('connect-node-${node.id}'),
                        width: 70,
                        height: 48,
                        child: Center(
                          child: Semantics(
                            label: label,
                            excludeSemantics: true,
                            child: highlighted || label != 'Connect'
                                ? FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: widget.onTap == null
                                            ? Palette.secondary
                                            : Palette.text,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  )
                                : const Icon(
                                    Icons.swap_horiz,
                                    size: 22,
                                    color: Palette.secondary,
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
