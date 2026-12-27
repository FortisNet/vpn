/// One server snapshot. A countdown reaching zero never authorizes a start.
class FreeWindow {
  const FreeWindow._(
    this.state,
    this.minutes,
    this.everyMinutes,
    this.endsAt,
    this.nextAt,
    this.standardMinutes,
    this.rewardUntil,
    this.registrationWait,
  );
  final String state;
  final bool registrationWait;
  final int? standardMinutes;
  final int minutes, everyMinutes;
  final DateTime? endsAt, nextAt, rewardUntil;
  // Only an unstarted offer expires with the reward. After Connect the
  // account window has its own fixed deadline, even on the final day.
  DateTime? get deadline => state == 'active'
      ? endsAt
      : state == 'waiting'
      ? nextAt
      : rewardUntil;

  static FreeWindow? parse(Object? value) {
    if (value is! Map) return null;
    final state = value['state'],
        minutes = value['minutes'],
        every = value['everyMinutes'];
    if (state is! String ||
        !{'ready', 'waiting', 'active'}.contains(state) ||
        minutes is! int ||
        minutes < 5 ||
        minutes > 1440 ||
        every is! int ||
        every <= minutes ||
        every > 43200) {
      return null;
    }
    DateTime? read(String field) {
      final raw = value[field];
      return raw is String ? DateTime.tryParse(raw) : null;
    }

    final end = read('endsAt'), next = read('nextAt');
    if (state != 'ready' && next == null) return null;
    if (state == 'active' && (end == null || !next!.isAfter(end))) return null;
    final recurring = value['introductory'] == true
        ? value['standardMinutes']
        : null;
    if (recurring != null &&
        (recurring is! int ||
            recurring < 5 ||
            recurring > 1440 ||
            recurring >= every)) {
      return null;
    }
    final reward = read('rewardUntil');
    if (value['rewardUntil'] != null && (reward == null || !reward.isUtc)) {
      return null;
    }
    return FreeWindow._(
      state,
      minutes,
      every,
      end,
      next,
      recurring as int?,
      state == 'active' ? null : reward,
      state == 'waiting' && value['registrationWait'] == true,
    );
  }
}

String freeDuration(int minutes) => minutes % 60 == 0
    ? (minutes == 60 ? '1 hour' : '${minutes ~/ 60} hours')
    : '$minutes min';

String freeClock(int seconds) {
  String two(int n) => n.toString().padLeft(2, '0');
  final short = '${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
  return seconds < 3600 ? short : '${seconds ~/ 3600}:$short';
}
