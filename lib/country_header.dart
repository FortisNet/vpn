import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'Service/node_load.dart';
import 'palette.dart';

class CountryHeader extends StatefulWidget {
  const CountryHeader({
    super.key,
    required this.name,
    required this.nodes,
    required this.onConnect,
    this.onToggle,
    this.expanded = true,
    this.fresh = true,
  });
  final String name;
  final List<RegisteredNode> nodes;
  final VoidCallback? onToggle, onConnect;
  final bool expanded, fresh;
  @override
  State<CountryHeader> createState() => _CountryHeaderState();
}

class _CountryHeaderState extends State<CountryHeader> {
  bool hover = false, focus = false;
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onConnect != null;
    final action = enabled ? Palette.accent : Palette.secondary;
    final load = widget.fresh ? countryLoad(widget.nodes) : 'CPU unavailable';
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              enabled: enabled,
              label: 'Connect to ${widget.name}',
              value: load,
              excludeSemantics: true,
              onTap: widget.onConnect,
              child: InkWell(
                key: ValueKey('country-${widget.name}'),
                onTap: widget.onConnect,
                onFocusChange: (v) => setState(() => focus = v),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 12,
                    horizontal: 6,
                  ),
                  child: Row(
                    children: [
                      Text(
                        countryFlag(widget.name),
                        style: const TextStyle(fontSize: 18),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              load,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Palette.secondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 68,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: enabled && (hover || focus)
                              ? const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    'Connect',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: Palette.accent,
                                    ),
                                  ),
                                )
                              : Icon(
                                  Icons.power_settings_new,
                                  size: 22,
                                  color: action,
                                ),
                        ),
                      ),
                    ],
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
              icon: Icon(
                widget.expanded ? Icons.expand_less : Icons.expand_more,
              ),
            ),
        ],
      ),
    );
  }
}
