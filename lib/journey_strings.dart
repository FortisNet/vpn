import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

/// Initial catalog for the connection flow. Missing translations use English.
class JourneyStrings {
  const JourneyStrings(this.locale);
  final Locale locale;
  static const supported = [Locale('en'), Locale('pl')];
  static JourneyStrings of(BuildContext context) =>
      JourneyStrings(Localizations.localeOf(context));
  bool get polish => locale.languageCode == 'pl';
  String get automatic => polish ? 'Szybkie połączenie' : 'Quick Connect';
  String get disconnect => polish ? 'Rozłącz' : 'Disconnect';
  String connectTo(String city) =>
      polish ? 'Połącz z lokalizacją $city' : 'Connect to $city';
  String get unprotected => polish ? 'Brak ochrony' : 'You are not protected';
  String get protected => polish ? 'Połączenie chronione' : 'Protected';

  // Keep exact provider decimals, including long crypto amounts and trailing
  // zeroes. Never pass a receipt through a floating-point conversion.
  String amount(String raw, String currency) {
    final separator = NumberFormat.decimalPattern(locale.languageCode)
        .symbols
        .DECIMAL_SEP;
    return '${raw.replaceFirst(".", separator)} $currency';
  }
}
