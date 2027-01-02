import 'free_window.dart';
import 'mobile_polish.dart';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

/// Initial catalog for the connection flow. Missing translations use English.
class JourneyStrings {
  const JourneyStrings(this.locale);
  final Locale locale;
  static const supported = [Locale('en'), Locale('pl')];
  static JourneyStrings of(BuildContext context) => JourneyStrings(
    Localizations.maybeLocaleOf(context) ?? const Locale('en'),
  );
  bool get polish => locale.languageCode == 'pl';
  String tryFree(String period, {String? city}) {
    final action = polish
        ? 'Wypróbuj za darmo przez ${duration(period)}'
        : 'Try $period free';
    return city == null ? action : '$action · $city';
  }

  String duration(String period) => polish
      ? period
            .replaceAll(' days', ' dni')
            .replaceAll(' day', ' dzień')
            .replaceAll(' hours', ' godz.')
            .replaceAll(' hour', ' godz.')
      : period;
  String trialDetails(String period) => polish
      ? 'Bez karty i logowania. Pierwszy okres dla nowych urządzeń: ${duration(period)}. Czas biegnie od przyjęcia żądania, także po rozłączeniu. Po upływie czasu ochrona VPN się kończy. Weryfikujemy klucz urządzenia, integralność i adres IP.'
      : 'No card or sign-in. Eligible new devices get $period. Time starts when your request is accepted and keeps running after disconnect. VPN protection stops when time runs out. We check your device key, integrity and IP.';
  String windowText(FreeWindow window, int left, {bool announce = false}) {
    final amount = duration(freeDuration(window.minutes));
    final interval = duration(freeDuration(window.everyMinutes));
    final until = window.rewardUntil;
    final rewardDate = until == null
        ? null
        : '${until.toUtc().toIso8601String().substring(0, 16).replaceFirst("T", " ")} UTC';
    if (window.state == 'ready') {
      if (rewardDate != null) {
        if (left <= 0) {
          return polish ? 'Sprawdzanie dostępu…' : 'Checking access…';
        }
        return polish
            ? 'Nagroda do $rewardDate · $amount co $interval. Czas biegnie także po rozłączeniu. Po upływie czasu ochrona VPN się kończy.'
            : 'Reward until $rewardDate · $amount every $interval. Time keeps running after disconnect. VPN protection stops when time runs out.';
      }
      final standard = window.standardMinutes;
      if (standard != null && standard != window.minutes) {
        final recurring = duration(freeDuration(standard));
        return polish
            ? 'Pierwszy okres: $amount, potem $recurring co $interval. Czas biegnie także po rozłączeniu. Po upływie czasu ochrona VPN się kończy.'
            : 'First $amount free, then $recurring every $interval. Time keeps running after disconnect. VPN protection stops when time runs out.';
      }
      return polish
          ? '$amount bezpłatnie co $interval. Czas biegnie także po rozłączeniu. Po upływie czasu ochrona VPN się kończy.'
          : '$amount free every $interval. Time keeps running after disconnect. VPN protection stops when time runs out.';
    }
    if (left <= 0) return polish ? 'Sprawdzanie dostępu…' : 'Checking access…';
    final clock = freeClock(left);
    if (window.state == 'waiting') {
      if (window.registrationWait) {
        final reason = polish
            ? 'Nie udało się potwierdzić, że to nowe urządzenie.'
            : 'We couldn’t verify that this device is new.';
        if (announce) return reason;
        return polish
            ? '$reason Dostęp za $clock'
            : '$reason Free access in $clock';
      }
      if (announce) {
        return polish
            ? 'Oczekiwanie na kolejny okres'
            : 'Waiting for free access';
      }
      if (rewardDate != null) {
        return polish
            ? 'Kolejne $amount za $clock · Nagroda do $rewardDate'
            : 'Next free $amount in $clock · Reward until $rewardDate';
      }
      return polish
          ? 'Przerwa. Kolejne $amount za $clock'
          : 'Next free $amount in $clock';
    }
    if (left < 60) {
      if (announce) {
        return polish
            ? 'Pozostała mniej niż minuta'
            : 'Less than a minute left';
      }
      return polish
          ? 'Pozostało $clock. Ponowne połączenie nie wydłuża czasu.'
          : '$clock left. Reconnecting won’t restart the timer.';
    }
    if (announce) {
      return left <= 120
          ? (polish
                ? 'Pozostały najwyżej dwie minuty'
                : 'Two minutes or less remaining')
          : (polish ? 'Bezpłatny czas jest aktywny' : 'Free time active');
    }
    if (left <= 120) {
      return polish
          ? 'Bezpłatny czas kończy się za $clock'
          : 'Free time ends in $clock';
    }
    return polish ? 'Pozostało $clock bezpłatnego czasu' : '$clock free left';
  }

  String get automatic => polish ? 'Szybkie połączenie' : 'Quick Connect';
  String localize(String value) => !polish
      ? value
      : value.startsWith('Slot ') && value.contains('. Share this')
      ? 'Miejsce ${value.split('.').first.substring(5)}. Udostępnij odcisk tylko operatorowi, aby unieważnić urządzenie.${value.contains('\n') ? '\n${value.split('\n').last}' : ''}'
      : value.startsWith('Protected · Verified exit · ')
      ? value.replaceFirst(
          'Protected · Verified exit · ',
          'Połączenie chronione · Potwierdzony adres IP · ',
        )
      : const {
              'Unexpected exit IP · Check connection':
                  'Nieoczekiwany adres IP · Sprawdź połączenie',
              'Free access is busy. Try again later. Your free time has not been used.': 'Wszystkie bezpłatne miejsca są zajęte. Spróbuj później. Twój czas nie został wykorzystany.',
              'Another device is using your connection slot.':
                  'Inne urządzenie korzysta z Twojego miejsca.',
              'Your next free period is not ready yet.':
                  'Kolejny bezpłatny okres nie jest jeszcze dostępny.',
              'Could not open app settings.':
                  'Nie można otworzyć ustawień aplikacji.',
              'Could not start VPN setup. Try again.':
                  'Nie można rozpocząć konfiguracji VPN. Spróbuj ponownie.',
              'Allow VPN setup before connecting. No free time was used.': 'Zezwól na konfigurację VPN przed połączeniem. Twój czas nie został wykorzystany.',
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
              'Switch': 'Przełącz',
              'Connected': 'Połączono',
              'Switching gateways…': 'Przełączanie serwera…',
              'Gateway switched': 'Przełączono serwer',
              'No available gateway. Refresh and retry.':
                  'Brak dostępnego serwera. Odśwież i spróbuj ponownie.',
              'Could not switch gateways. Check your connection and retry.': 'Nie udało się przełączyć serwera. Sprawdź połączenie i spróbuj ponownie.',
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
              ...mobilePolish,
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
  String get protectedStatus =>
      polish ? 'Połączenie chronione' : 'You are protected';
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
