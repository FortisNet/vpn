import 'package:material_ui/material_ui.dart';

import 'free_window.dart';
import 'journey_strings.dart';

/// The public offer is a preview. Registration can reveal different terms
/// (returning device or an account reward). Never silently accept a change.
typedef FreeTerms = ({
  int minutes,
  int? recurring,
  int? every,
  DateTime? reward,
});

FreeTerms? signupTerms(Object? free) {
  if (free is! Map) return null;
  final first = free['firstMinutes'];
  if (first is! int || first < 5 || first > 1440) return null;
  final recurring = FreeWindow.parse({...free, 'state': 'ready'});
  return (
    minutes: first,
    recurring: recurring?.minutes,
    every: recurring?.everyMinutes,
    reward: null,
  );
}

FreeTerms accountTerms(FreeWindow window) => (
  minutes: window.minutes,
  recurring: window.standardMinutes ?? window.minutes,
  every: window.everyMinutes,
  reward: window.rewardUntil,
);

Future<bool> confirmFreeTime(
  BuildContext context,
  FreeTerms terms, {
  required bool signedIn,
  bool subscriptions = false,
  required bool registration,
}) async {
  final strings = JourneyStrings.of(context);
  final pl = strings.polish;
  String amount(int value) => strings.duration(freeDuration(value));
  final duration = amount(terms.minutes);
  final account = signedIn
      ? (pl
            ? 'Brak aktywnej subskrypcji.'
            : 'You don’t have an active subscription.')
      : (pl ? 'Nie jesteś zalogowany.' : 'You’re not signed in.');
  final lines = <String>[if (!signedIn || subscriptions) account];
  if (registration) {
    lines.add(
      pl
          ? 'Nowe urządzenia, które spełniają warunki, otrzymują $duration bezpłatnie.'
          : 'Eligible new devices get $duration free.',
    );
  }
  if (terms.every case final interval?) {
    final next = amount(terms.recurring!);
    final cadence = amount(interval);
    if (terms.recurring == terms.minutes) {
      lines.add(
        pl
            ? 'Możesz korzystać z VPN przez $next co $cadence.'
            : 'You can use $next free every $cadence.',
      );
    } else {
      lines.add(
        pl
            ? 'Następnie otrzymasz $next co $cadence.'
            : 'After that, you get $next every $cadence.',
      );
    }
  }
  if (terms.reward case final until?) {
    final date = MaterialLocalizations.of(context)
        .formatMediumDate(until.toLocal());
    lines.add(
      pl ? 'Nagroda obowiązuje do $date.' : 'Reward available until $date.',
    );
  }
  return await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(
            pl ? 'Wykorzystać $duration za darmo?' : 'Use $duration free?',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(lines.join(' ')),
              const SizedBox(height: 12),
              Text(
                pl
                    ? 'Czas biegnie od przyjęcia żądania, także po rozłączeniu. Po upływie czasu VPN się wyłączy.'
                    : 'Time starts when your request is accepted and keeps running after you disconnect. VPN protection ends when time runs out.',
              ),
              if (registration) ...[
                const SizedBox(height: 12),
                Text(
                  pl
                      ? 'Sprawdzamy klucz urządzenia, jego integralność i adres IP.'
                      : 'We check your device key, integrity and IP address.',
                  style: Theme.of(dialog).textTheme.bodySmall,
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(strings.localize('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(strings.localize('Connect')),
            ),
          ],
        ),
      ) ??
      false;
}
