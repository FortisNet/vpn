import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'account_plan.dart';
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
  });
  final AccountPlan plan;
  final bool visible;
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
