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
  String tryFree(String period) => polish
      ? 'Wypróbuj za darmo przez ${duration(period)}'
      : 'Try $period free';
  String duration(String period) => polish
      ? period
            .replaceAll(' days', ' dni')
            .replaceAll(' day', ' dzień')
            .replaceAll(' hours', ' godz.')
            .replaceAll(' hour', ' godz.')
      : period;
  String trialDetails(String period) => polish
      ? 'Bez karty i logowania. Okres próbny (${duration(period)}) zacznie się po potwierdzeniu połączenia. Do sprawdzenia uprawnień używamy klucza publicznego urządzenia, wyniku kontroli integralności i adresu IP. Zezwól na konfigurację VPN.'
      : 'No card or sign-in. Free access lasts $period from your first verified connection. We use your device public key, integrity check and IP to verify eligibility. Allow VPN setup when prompted.';
  String get automatic => polish ? 'Szybkie połączenie' : 'Quick Connect';
  String localize(String value) => !polish
      ? value
      : value.startsWith('Protected · Verified exit · ')
      ? value.replaceFirst(
          'Protected · Verified exit · ',
          'Połączenie chronione · Potwierdzony adres IP · ',
        )
      : const {
              'Unexpected exit IP · Check connection':
                  'Nieoczekiwany adres IP · Sprawdź połączenie',
              'You are not protected': 'Brak ochrony',
              'Protected': 'Połączenie chronione',
              'Disconnected': 'Rozłączono',
              'Checking protection…': 'Sprawdzanie ochrony…',
              'Authenticating gateway…': 'Uwierzytelnianie bramy…',
              'Waiting for Android permission':
                  'Oczekiwanie na uprawnienia Androida',
              'VPN permission denied': 'Odmowa dostępu do VPN',
              'Protection interrupted · Reconnect':
                  'Ochrona przerwana · Połącz ponownie',
              'Use automatic selection': 'Wybierz automatycznie',
              'Saved': 'Zapisano',
              'No servers available. Check your connection and tap Refresh.': 'Brak dostępnych serwerów. Sprawdź połączenie i wybierz Odśwież.',
              'Refresh': 'Odśwież',
              'Checking…': 'Sprawdzanie…',
              'Recover access': 'Odzyskaj dostęp',
              'Check payment': 'Sprawdź płatność',
              'Check access': 'Sprawdź dostęp',
              'Renew subscription': 'Odnów subskrypcję',
              'Preparing secure connection…': 'Przygotowywanie połączenia…',
              'Retry connection': 'Ponów połączenie',
              'View plans': 'Zobacz plany',
              'Use voucher': 'Użyj kodu',
              'Subscriptions': 'Subskrypcje',
              'No Payments': 'Brak płatności',
              'No Devices': 'Brak urządzeń',
              'Payments': 'Płatności',
              'Devices': 'Urządzenia',
              'Settings': 'Ustawienia',
              'My Account': 'Moje konto',
              'Quick Connect': 'Szybkie połączenie',
              'Connect': 'Połącz',
              'Disconnect': 'Rozłącz',
              'VPN connected': 'Połączono z VPN',
              'VPN disconnected': 'VPN rozłączony',
              'Checking exit IP…': 'Sprawdzanie adresu IP…',
              'Exit IP unverified': 'Nie potwierdzono adresu IP',
              'Connecting…': 'Łączenie…',
              'Disconnecting…': 'Rozłączanie…',
              'Reconnecting…': 'Ponowne łączenie…',
              'Please wait…': 'Poczekaj…',
              'Checking VPN…': 'Sprawdzanie VPN…',
              'VPN status unavailable': 'Status VPN niedostępny',
              'Hide globe': 'Ukryj globus',
              'Show globe': 'Pokaż globus',
            }[value] ??
            value;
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
