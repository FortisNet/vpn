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
    this.flag,
    this.onToggle,
    this.expanded = true,
    this.desktop = false,
    this.fresh = true,
  });
  final String name;
  final List<RegisteredNode> nodes;
  final String? flag;
  final VoidCallback? onToggle, onConnect;
  final bool expanded, desktop, fresh;
  @override
  State<CountryHeader> createState() => _CountryHeaderState();
}

class _CountryHeaderState extends State<CountryHeader> {
  bool hover = false, focus = false;
  @override
  Widget build(BuildContext context) {
    final show = !widget.expanded && (!widget.desktop || hover || focus);
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: Focus(
        onFocusChange: (v) => setState(() => focus = v),
        canRequestFocus: false,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: widget.onToggle,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 12,
                    horizontal: 6,
                  ),
                  child: Row(
                    children: [
                      if (widget.flag != null) ...[
                        Text(
                          widget.flag!,
                          style: const TextStyle(fontSize: 18),
                        ),
                        const SizedBox(width: 7),
                      ],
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
                              widget.fresh
                                  ? countryLoad(widget.nodes)
                                  : 'CPU unavailable',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Palette.secondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.onToggle != null)
                        Icon(
                          widget.expanded
                              ? Icons.expand_less
                              : Icons.expand_more,
                          size: 17,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (show)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: OutlinedButton(
                  key: ValueKey('country-${widget.name}'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(78, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    foregroundColor: Palette.accent,
                  ),
                  onPressed: widget.onConnect,
                  child: const Text('Connect'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
