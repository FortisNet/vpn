import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'Service/directory.dart';
import 'Service/node_load.dart';
import 'account.dart';
import 'journey_strings.dart';
import 'connection_progress.dart';
import 'palette.dart';
import 'traffic_chart.dart';

export 'connection_progress.dart' show ConnectionStep;

/// Connected readings include the Apple packet provider. Use the app process
/// alone when idle, keeping those samples out of VPN traffic history.
class AppStatsFooter extends StatelessWidget {
  const AppStatsFooter(
    this.history, {
    super.key,
    this.step,
    this.target,
    this.gateway,
    this.usage,
    this.node,
    this.measuredAt,
    this.readHealth,
    this.hideIp = false,
  });
  final Future<RegisteredNode?> Function(RegisteredNode)? readHealth;
  final ConnectionStep? step;
  final String? target;
  final SessionUsage? usage;
  final String? gateway;
  final RegisteredNode? node;
  final DateTime? measuredAt;
  final bool hideIp;
  final TrafficHistory? history;

  @override
  Widget build(BuildContext context) {
    final active = history;
    final setup = AccountGate.preparingConnection(context);
    final phase = step ?? (setup == null ? null : ConnectionStep.preparing);
    final address = step == null ? setup?.ip : target;
    final peer = node?.ip == gateway ? node : null;
    final timer = AccountGate.mobileTimer(context);
    final details = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (phase != null)
          ConnectionProgress(
            phase,
            target: hideIp || (active != null && address == gateway)
                ? null
                : address,
          ),
        if (active != null)
          _GatewayPanel(key: ValueKey(gateway), footer: this, peer: peer),
        ?timer,
        DecoratedBox(
          decoration: const BoxDecoration(
            color: Palette.sidebar,
            border: Border(top: BorderSide(color: Palette.line)),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 30,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: active == null
                          ? const _IdleStats()
                          : _Readings(active.appCpu, active.appMemory),
                    ),
                  ),
                ),
                if (AccountGate.present(context)) const _AccountStatusButton(),
              ],
            ),
          ),
        ),
      ],
    );
    // Keep the timer and readings visible if the connected chart must scroll.
    // Even at 3x text reserve most of that space for the main controls.
    return LayoutBuilder(
      builder: (context, box) {
        if (!box.hasBoundedHeight) return details;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: box.maxHeight * .42),
          child: SingleChildScrollView(
            primary: false,
            reverse: timer != null,
            child: details,
          ),
        );
      },
    );
  }
}

class _AccountStatusButton extends StatelessWidget {
  const _AccountStatusButton();

  @override
  Widget build(BuildContext context) {
    final signed = AccountGate.personalAccount(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * .45,
      ),
      child: TextButton.icon(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 5),
        ),
        onPressed: () => AccountGate.accountStatus(context),
        icon: Icon(
          signed == true ? Icons.account_circle : Icons.person_outline,
          size: 16,
        ),
        label: Text(
          JourneyStrings.of(context).localize(switch (signed) {
            true => 'Signed in',
            false => 'Not signed in',
            null => 'Account',
          }),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12),
        ),
      ),
    );
  }
}

class _GatewayPanel extends StatefulWidget {
  const _GatewayPanel({super.key, required this.footer, required this.peer});
  final AppStatsFooter footer;
  final RegisteredNode? peer;

  @override
  State<_GatewayPanel> createState() => _GatewayPanelState();
}

class _GatewayPanelState extends State<_GatewayPanel>
    with WidgetsBindingObserver {
  Timer? refresh, expiry, clientExpiry;
  int? connectedClients;
  int generation = 0;
  int? cpu;
  bool visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    didChangeAppLifecycleState(
      WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
    );
  }

  @override
  void didUpdateWidget(_GatewayPanel old) {
    super.didUpdateWidget(old);
    if (old.peer?.id != widget.peer?.id ||
        old.footer.measuredAt != widget.footer.measuredAt ||
        old.footer.readHealth != widget.footer.readHealth) {
      restart();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next =
        state == AppLifecycleState.resumed ||
        (Platform.isMacOS && state == AppLifecycleState.inactive);
    if (visible == next) return;
    visible = next;
    restart();
    if (visible) setState(() {});
  }

  void restart() {
    generation++;
    refresh?.cancel();
    expiry?.cancel();
    clientExpiry?.cancel();
    connectedClients = null;
    final peer = widget.peer;
    cpu = null;
    if (!visible || peer == null) return;
    final at = widget.footer.measuredAt;
    final age = at == null ? 30 : DateTime.now().difference(at).inSeconds;
    accept(peer, age);
    if (widget.footer.readHealth != null) {
      schedule(cpu == null ? 0 : (25 - peer.age - age).clamp(1, 15));
    }
  }

  void accept(RegisteredNode reading, int elapsed) {
    if (reading.saved || elapsed < 0) return;
    final age = reading.age + elapsed;
    clientExpiry?.cancel();
    connectedClients = age < 20 ? reading.connectedClients : null;
    if (connectedClients != null) {
      clientExpiry = Timer(
        Duration(seconds: 20 - age),
        () => setState(() => connectedClients = null),
      );
    }
    final remaining = 30 - age;
    if (remaining <= 0 || reading.cpuPercent == null) {
      return;
    }
    cpu = reading.cpuPercent;
    expiry?.cancel();
    expiry = Timer(
      Duration(seconds: remaining),
      () => setState(() => cpu = null),
    );
  }

  void schedule(int seconds) {
    final epoch = generation;
    refresh = Timer(Duration(seconds: seconds), () async {
      final peer = widget.peer!;
      RegisteredNode? result;
      try {
        result = await widget.footer.readHealth!(peer);
      } catch (_) {
        // A failed health read cannot invalidate the tunnel or extend the TTL.
      }
      if (!mounted || epoch != generation) return;
      if (result != null && result.id == peer.id && result.ip == peer.ip) {
        setState(() => accept(result!, 0));
      }
      schedule(result == null ? 15 : (25 - result.age).clamp(5, 15));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    refresh?.cancel();
    expiry?.cancel();
    clientExpiry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final peer = widget.peer;
    final footer = widget.footer;
    return TrafficChart(
      footer.history!,
      cpu,
      connectedClients: connectedClients,
      usage: footer.usage,
      location: peer == null
          ? null
          : '${countryFlag(peer.country)}  ${peer.city}, ${peer.country}',
      gateway: footer.hideIp ? null : footer.gateway,
    );
  }
}

class _Readings extends StatelessWidget {
  const _Readings(this.cpu, this.memory);
  final String cpu, memory;

  @override
  Widget build(BuildContext context) {
    Widget metric(String label, String value, double width, String help) =>
        Tooltip(
          message: help,
          child: SizedBox(
            width: width,
            child: FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Text(
                '$label  $value',
                style: const TextStyle(
                  color: Color(0xff8a949d),
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
                maxLines: 1,
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            metric(
              JourneyStrings.of(context).localize('CPU'),
              cpu,
              104,
              JourneyStrings.of(context).polish
                  ? 'Czas CPU aplikacji i tunelu podzielony przez czas między pomiarami. 100% oznacza jeden rdzeń.'
                  : 'Fortis VPN’s CPU time divided by elapsed time between readings. '
                        '100% means one full core. Using several cores can exceed 100%. '
                        'Includes the VPN tunnel while connected.',
            ),
            const SizedBox(
              height: 14,
              child: VerticalDivider(width: 26, color: Palette.line),
            ),
            metric(
              JourneyStrings.of(context).localize('Memory'),
              memory,
              148,
              JourneyStrings.of(context).polish
                  ? 'Pamięć aplikacji i tunelu w MiB. 1 MiB to 1 048 576 bajtów.'
                  : 'Memory the operating system attributes to Fortis VPN, including '
                        'the tunnel while connected. The app divides bytes by 1,048,576 '
                        'to show MiB.',
            ),
          ],
        ),
      ),
    );
  }
}

class _IdleStats extends StatefulWidget {
  const _IdleStats();
  @override
  State<_IdleStats> createState() => _IdleStatsState();
}

class _IdleStatsState extends State<_IdleStats> with WidgetsBindingObserver {
  static final channel = MethodChannel(
    'fortiswire/${Platform.operatingSystem}',
  );
  Timer? timer;
  bool sampling = false;
  // A hot-reloaded Mac runner can predate the native metrics channel.
  // Darwin clock() reports process CPU time in microseconds.
  static final macCpu = ffi.DynamicLibrary.process()
      .lookupFunction<ffi.UnsignedLong Function(), int Function()>('clock');
  final uptime = Stopwatch()..start();
  int revision = 0;
  int? lastTime, lastCpu;
  String cpu = '—', memory = '—';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    didChangeAppLifecycleState(
      WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
    );
  }

  @override
  void reassemble() {
    super.reassemble();
    sampling = false;
    timer?.cancel();
    didChangeAppLifecycleState(
      WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible =
        state == AppLifecycleState.resumed ||
        (Platform.isMacOS && state == AppLifecycleState.inactive);
    if (visible == sampling) return;
    sampling = visible;
    timer?.cancel();
    revision++;
    lastTime = lastCpu = null;
    if (visible) unawaited(sample(revision));
  }

  Future<void> sample(int epoch) async {
    List<int>? data;
    try {
      data = await channel.invokeListMethod<int>('processMetrics');
    } on MissingPluginException {
      if (!Platform.isMacOS) return;
      data = [
        uptime.elapsedMicroseconds * 1000,
        macCpu(),
        ProcessInfo.currentRss,
      ];
    } on PlatformException {
      // Unavailable counters are unknown, never zero.
    }
    if (!mounted || epoch != revision) return;
    final reading = data;
    setState(() {
      if (reading != null &&
          reading.length == 3 &&
          reading.every((v) => v >= 0)) {
        final elapsed = reading[0] - (lastTime ?? reading[0]);
        cpu = formatAppCpu(processCpuPercent(reading[1], lastCpu, elapsed));
        memory = formatAppMemory(reading[2]);
        lastTime = reading[0];
        lastCpu = reading[1];
      } else {
        lastTime = lastCpu = null;
        cpu = memory = '—';
      }
    });
    final delay = lastTime != null && cpu == '—' ? 1 : 5;
    timer = Timer(Duration(seconds: delay), () => sample(epoch));
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Readings(cpu, memory);
}
