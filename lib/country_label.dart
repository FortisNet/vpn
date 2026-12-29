import 'server_search.dart';

import 'package:material_ui/material_ui.dart';

import 'Service/country_region.dart';

/// Keep the small regional flag next to the name, leaving space for controls.
class CountryLabel extends StatelessWidget {
  const CountryLabel(
    this.country, {
    super.key,
    required this.style,
    this.search,
  });
  final String country;
  final ServerSearch? search;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final member = CountryRegion.lookup(country);
    return Row(
      children: [
        Flexible(
          child:
              search?.label(
                member?.name ?? country,
                style: style,
                country: true,
              ) ??
              Text(
                member?.name ?? country,
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        ),
        if (member != null &&
            MediaQuery.textScalerOf(context).scale(15) < 36) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: member.region.label,
            child: Text(
              member.region.flag,
              style: const TextStyle(fontSize: 15, height: 1),
            ),
          ),
        ],
      ],
    );
  }
}
