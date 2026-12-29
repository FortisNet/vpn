import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'account_plan.dart';
import 'free_window.dart';
import 'palette.dart';
import 'journey_strings.dart';

/// Owned by the common account shell on phones, tablets and desktop.
/// Only this label repaints once per second. Plan reads happen at a boundary.
class FreeTimer extends StatefulWidget {
  const FreeTimer({
    super.key,
    required this.plan,
    required this.visible,
    required this.refresh,
    this.plans,
    this.serverNow,
    this.compact = false,
  });
  final AccountPlan plan;
  final bool visible;
  final bool compact;
  final VoidCallback refresh;
  final VoidCallback? plans;
  // Tests advance the UI and the server clock together without sleeping.
  final DateTime Function()? serverNow;
  @override
  State<FreeTimer> createState() => _FreeTimerState();
}

class _FreeTimerState extends State<FreeTimer> {
  Timer? tick;
  int backoff = 1;
  Duration get remaining =>
      widget.plan.window!.deadline?.difference(
        widget.serverNow?.call() ?? widget.plan.estimatedNow(DateTime.now()),
      ) ??
      Duration.zero;

  int get seconds =>
      (remaining.inMicroseconds / Duration.microsecondsPerSecond).ceil();

  void schedule() {
    tick?.cancel();
    if (!widget.visible || widget.plan.window!.deadline == null) return;
    // Align each repaint to the next server-second boundary. Starting
    // halfway through a second must not leave the display one tick late.
    final left = remaining.inMicroseconds;
    final delay = left <= 0
        ? Duration(seconds: backoff)
        : Duration(
            microseconds: 1 + (left - 1) % Duration.microsecondsPerSecond,
          );
    // An offer has an absolute expiry label, so it needs only one wake-up.
    final wait = widget.plan.window!.state == 'ready' && left > 0
        ? Duration(microseconds: left)
        : delay;
    tick = Timer(wait, () {
      if (!mounted) return;
      if (seconds <= 0) {
        widget.refresh();
        backoff = (backoff * 2).clamp(1, 60);
      }
      setState(() {});
      schedule();
    });
  }

  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(FreeTimer old) {
    super.didUpdateWidget(old);
    if (widget.plan != old.plan || widget.visible != old.visible) {
      backoff = 1;
      schedule();
    }
  }

  @override
  void dispose() {
    tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final window = widget.plan.window!;
    final left = seconds;
    if (widget.compact) {
      if (window.state == 'ready') return const SizedBox.shrink();
      final now =
          widget.serverNow?.call() ?? widget.plan.estimatedNow(DateTime.now());
      return _WindowStrip(window: window, left: left, now: now);
    }
    final text = strings.windowText(window, left);
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          liveRegion: true,
          label: strings.windowText(window, left, announce: true),
          child: ExcludeSemantics(
            child: Text(text, textAlign: TextAlign.center),
          ),
        ),
        if (widget.plans != null)
          TextButton(
            onPressed: widget.plans,
            child: Text(strings.polish ? 'Zobacz plany' : 'View plans'),
          ),
      ],
    );
  }
}

/// Deadlines come from the account snapshot. Local time is only for display.
/// A zero countdown asks the account service for the next state.
class _WindowStrip extends StatelessWidget {
  const _WindowStrip({
    required this.window,
    required this.left,
    required this.now,
  });
  final FreeWindow window;
  final int left;
  final DateTime now;

  String deadline(BuildContext context) {
    final end = window.deadline!.toLocal();
    final locale = MaterialLocalizations.of(context);
    final clock = locale.formatTimeOfDay(
      TimeOfDay.fromDateTime(end),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return DateUtils.isSameDay(now.toLocal(), end)
        ? clock
        : '${locale.formatMediumDate(end)} · $clock';
  }

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final pl = strings.polish;
    final active = window.state == 'active';
    final fraction = (left / (60 * window.minutes)).clamp(0.0, 1.0);
    final clock = freeClock(left);
    final at = deadline(context);
    final amount = strings.duration(freeDuration(window.minutes));
    final percent = (fraction * 100).ceil();
    final main = left <= 0
        ? strings.windowText(window, left)
        : active
        ? (pl ? 'Pozostało $clock · $percent%' : '$clock left · $percent%')
        : window.registrationWait
        ? (pl ? 'Dostęp za $clock' : 'Free access in $clock')
        : (pl ? 'Kolejne $amount za $clock' : 'Next free $amount in $clock');
    final detail = active
        ? (pl ? 'Koniec o $at' : 'Ends at $at')
        : (pl ? 'Dostęp od $at' : 'Available at $at');
    final color = active && left <= 120 ? Colors.amber : Palette.accent;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      color: Palette.sidebar,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (window.registrationWait && left > 0)
            Text(
              strings.windowText(window, left, announce: true),
              style: const TextStyle(fontSize: 12),
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 10,
            runSpacing: 2,
            children: [
              Text(
                main,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              if (left > 0)
                Text(
                  detail,
                  style: const TextStyle(
                    color: Palette.secondary,
                    fontSize: 13,
                  ),
                ),
            ],
          ),
          if (active && left > 0) ...[
            const SizedBox(height: 6),
            ExcludeSemantics(
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
                color: color,
                backgroundColor: Palette.line,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
