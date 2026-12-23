/// Membership is display metadata. Directory queries still use the individual
/// country code. Source: https://european-union.europa.eu/principles-countries-history/eu-countries_en
enum CountryRegion {
  europeanUnion('EU', 'European Union', '🇪🇺', {
    'AT': 'Austria',
    'BE': 'Belgium',
    'BG': 'Bulgaria',
    'HR': 'Croatia',
    'CY': 'Cyprus',
    'CZ': 'Czechia',
    'DK': 'Denmark',
    'EE': 'Estonia',
    'FI': 'Finland',
    'FR': 'France',
    'DE': 'Germany',
    'GR': 'Greece',
    'HU': 'Hungary',
    'IE': 'Ireland',
    'IT': 'Italy',
    'LV': 'Latvia',
    'LT': 'Lithuania',
    'LU': 'Luxembourg',
    'MT': 'Malta',
    'NL': 'Netherlands',
    'PL': 'Poland',
    'PT': 'Portugal',
    'RO': 'Romania',
    'SK': 'Slovakia',
    'SI': 'Slovenia',
    'ES': 'Spain',
    'SE': 'Sweden',
  });

  const CountryRegion(this.code, this.label, this.flag, this.members);
  final String code, label, flag;
  final Map<String, String> members;

  static final _index =
      <String, ({String code, String name, CountryRegion region})>{
        for (final region in values)
          for (final member in region.members.entries)
            for (final key in [member.key, member.value.toUpperCase()])
              key: (code: member.key, name: member.value, region: region),
      };

  static ({String code, String name, CountryRegion region})? lookup(
    String country,
  ) {
    final key = country.trim().toUpperCase();
    return _index[key == 'CZECH REPUBLIC' ? 'CZ' : key];
  }
}
