part of 'mobile_dashboard.dart';

class TabletVpn {
  const TabletVpn({
    required this.connect,
    required this.disconnect,
    required this.active,
    this.verified = false,
    required this.busy,
    this.message,
    this.gateway,
    this.switchTo,
    this.degraded = false,
    this.switching = false,
  });
  final ValueChanged<String> connect;
  final VoidCallback disconnect;
  // Active includes permission, handshake and recovery. Only a verified
  // association may select a row or a marker.
  final bool active, busy, verified;

  RegisteredNode? connected(List<RegisteredNode> servers) =>
      connectedNode(servers, gateway: gateway, verified: active && verified);

  final String? message, gateway;
  final ValueChanged<String>? switchTo;
  final bool switching, degraded;

  bool canSwitch(RegisteredNode node, List<RegisteredNode> servers) =>
      active &&
      switchTo != null &&
      !switching &&
      gateway != null &&
      node.ip != gateway &&
      servers.any((s) => s.ip == gateway && s.location == node.location);
}

class _TabletDashboard extends StatefulWidget {
  const _TabletDashboard({
    required this.vpn,
    required this.selectedCity,
    required this.onSelect,
    required this.clearSelection,
    required this.connectCountry,
    this.quick,
    required this.canCheck,
    required this.checkingSwitch,
    required this.connectNode,
    required this.connected,
    required this.device,
    required this.servers,
    required this.points,
    required this.clientIp,
    required this.note,
    required this.fresh,
    required this.expanded,
    required this.expandCountry,
    required this.refresh,
  });
  final String? selectedCity;
  final ValueChanged<VpnNode> onSelect;
  final VoidCallback clearSelection;
  final TabletVpn vpn;
  final VoidCallback? quick;
  final ValueChanged<String> connectCountry;
  final bool canCheck;
  final String? checkingSwitch;
  final ValueChanged<RegisteredNode> connectNode;
  final RegisteredNode? connected;
  final Widget device;
  final List<RegisteredNode> servers;
  final List<VpnNode> points;
  final String? clientIp, note;
  final bool fresh;
  final Set<String> expanded;
  final ValueChanged<String> expandCountry;
  final VoidCallback? refresh;

  @override
  State<_TabletDashboard> createState() => _TabletDashboardState();
}

class _TabletDashboardState extends State<_TabletDashboard> {
  final search = TextEditingController();
  final list = ScrollController();
  final _city = CityScroll();
  Set<String> get expanded => widget.expanded;
  bool device = false, revealIp = false;
  static const muted = TextStyle(color: Palette.secondary);

  @override
  void dispose() {
    list.dispose();
    search.dispose();
    super.dispose();
  }

  VpnNode? pin(RegisteredNode s) =>
      widget.points.where((p) => p.id == s.id).firstOrNull;
  String country(RegisteredNode s) => s.country;

  void focusPin(VpnNode p) {
    final server = widget.servers.where((s) => s.id == p.id).firstOrNull;
    setState(() {
      device = false;
      search.clear();
      if (server != null) expanded.add(country(server));
    });
    if (server != null) widget.onSelect(p);
    _city.reveal(p.id, list);
  }

  Widget group(String name, List<RegisteredNode> servers) {
    final key = name;
    final open = expanded.contains(key) || search.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: open ? Palette.surface : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: Column(
          children: [
            CountryHeader(
              name: name,
              selected: widget.connected?.country == name,
              nodes: widget.servers.where((s) => s.country == name).toList(),
              expanded: open,
              fresh: widget.fresh,
              onToggle: () {
                setState(() {
                  search.clear();
                  if (open) {
                    expanded.remove(key);
                  } else {
                    expanded.add(key);
                  }
                });
                if (!open) widget.expandCountry(key);
              },
              onConnect:
                  widget.canCheck &&
                      servers.any((s) => s.canRecheck) &&
                      !widget.vpn.active &&
                      !widget.vpn.busy
                  ? () => widget.connectCountry(name)
                  : null,
            ),
            if (open) ...[
              for (final s in servers)
                serverRow(s, widget.connected?.id == s.id),
            ],
          ],
        ),
      ),
    );
  }

  Widget serverRow(RegisteredNode s, bool chosen) {
    final canStart =
        widget.canCheck &&
        s.canRecheck &&
        !widget.vpn.busy &&
        (!widget.vpn.active || widget.vpn.canSwitch(s, widget.servers));

    return Padding(
      key: _city.keyFor(s.id),
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
      child: Material(
        color: chosen ? Palette.selectedNode : Palette.sidebar,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: canStart ? () => widget.connectNode(s) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.city,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (!AccountGate.hideIp(context))
                            Text(
                              s.ip,
                              style: const TextStyle(
                                color: Palette.secondary,
                                fontSize: 11,
                              ),
                            ),
                          if (widget.fresh)
                            Text(
                              s.loadLabel,
                              style: const TextStyle(
                                color: Palette.secondary,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                      if (!widget.fresh || !s.vpnReady)
                        Text(
                          widget.fresh && !s.saved ? 'Discovery only' : 'Saved',
                          style: const TextStyle(color: Palette.muted),
                        ),
                    ],
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(88, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  onPressed: canStart ? () => widget.connectNode(s) : null,
                  child: Text(
                    widget.vpn.active
                        ? (widget.vpn.gateway == s.ip
                              ? (chosen ? 'Current' : 'Unverified')
                              : widget.checkingSwitch == s.id
                              ? 'Checking…'
                              : 'Switch')
                        : 'Connect',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = JourneyStrings.of(context);
    final period = AccountGate.freePeriod(context);
    final primary = AccountGate.primaryAction(context);
    final pins = widget.points;
    final node = widget.connected;
    final focus = node == null ? null : pin(node);
    final query = search.text.trim().toLowerCase();
    final live = byCountry(
      widget.servers.where(
        (s) =>
            '${country(s)} ${s.location} ${s.ip}'.toLowerCase().contains(query),
      ),
    );
    return Row(
      children: [
        Container(
          width: (MediaQuery.sizeOf(context).width * .32).clamp(308, 366),
          color: Palette.sidebar,
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Image.asset('assets/fortis_mark.png', height: 32),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'FortisNet VPN',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: strings.localize('Refresh directory'),
                    onPressed: widget.refresh,
                    icon: const Icon(Icons.refresh, color: Palette.accent),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final tab in [false, true])
                    Expanded(
                      child: TextButton(
                        style: TextButton.styleFrom(
                          backgroundColor: tab == device ? Palette.line : null,
                          foregroundColor: tab == device
                              ? Palette.accent
                              : Palette.secondary,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () => setState(() => device = tab),
                        child: Text(
                          strings.localize(tab ? 'Device' : 'Countries'),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (device)
                Expanded(
                  child: SingleChildScrollView(
                    child: Material(
                      color: Palette.sidebar,
                      child: widget.device,
                    ),
                  ),
                )
              else ...[
                TextField(
                  controller: search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: strings.localize('Country, city or IP'),
                    hintStyle: muted,
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: Palette.background,
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () => setState(search.clear),
                            icon: const Icon(Icons.close),
                          ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: ListView(
                    controller: list,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      const Divider(),
                      if (!AccountGate.present(context) ||
                          widget.vpn.message != 'Disconnected')
                        Row(
                          children: [
                            const Icon(
                              Icons.shield_outlined,
                              color: Palette.muted,
                              size: 19,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  strings.localize(
                                    widget.vpn.message ??
                                        'VPN status unchecked',
                                  ),
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Public IP   ${widget.clientIp == null
                                  ? '—'
                                  : revealIp
                                  ? widget.clientIp
                                  : '••• ••• ••• •••'}',
                              style: muted,
                            ),
                          ),
                          IconButton(
                            tooltip: revealIp
                                ? 'Hide public IP'
                                : 'Show public IP',
                            onPressed: widget.clientIp == null
                                ? null
                                : () => setState(() => revealIp = !revealIp),
                            icon: Icon(
                              revealIp
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                      if (AccountGate.present(context) &&
                          !widget.vpn.active &&
                          query.isEmpty) ...[
                        if (period != null)
                          Text(strings.trialDetails(period), style: muted),
                        const SizedBox(height: 8),
                        FilledButton(
                          onPressed: widget.quick,
                          child: Text(
                            primary != null
                                ? strings.localize(primary)
                                : period == null
                                ? widget.selectedCity == null
                                      ? strings.automatic
                                      : strings.connectTo(widget.selectedCity!)
                                : strings.tryFree(
                                    period,
                                    city: widget.selectedCity,
                                  ),
                          ),
                        ),
                        if (widget.selectedCity != null)
                          TextButton(
                            onPressed: widget.clearSelection,
                            child: Text(
                              strings.localize('Use automatic selection'),
                            ),
                          ),
                        const SizedBox(height: 12),
                      ],
                      if (widget.note != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(widget.note!, style: muted),
                        ),
                      if (live.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            widget.fresh
                                ? strings.polish
                                      ? 'Serwery VPN · dostępne: ${widget.servers.where((s) => s.vpnReady).length}'
                                      : 'VPN servers · ${widget.servers.where((s) => s.vpnReady).length} available'
                                : strings.localize('Saved servers'),
                            style: muted,
                          ),
                        ),
                      for (final e in live.entries) group(e.key, e.value),
                      if (live.isEmpty && widget.servers.isNotEmpty)
                        Text(
                          strings.localize('No matching locations'),
                          style: muted,
                        ),
                    ],
                  ),
                ),
              ],
              // Keep the stop control outside both scrollable tabs.
              if (widget.vpn.active)
                FilledButton(
                  onPressed: widget.vpn.busy ? null : widget.vpn.disconnect,
                  child: Text(strings.disconnect),
                ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.all(18),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Palette.map,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Palette.line),
            ),
            child: StatisticsPanel(
              gateway: AccountGate.hideIp(context) ? null : node?.ip,
              globe: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: NetworkGlobe(
                      nodes: pins,
                      selected: focus,
                      onSelect: focusPin,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (node != null)
                    Material(
                      color: Palette.surface,
                      borderRadius: BorderRadius.circular(12),
                      child: ListTile(
                        leading: Text(
                          focus?.flag ?? '🌐',
                          style: const TextStyle(fontSize: 24),
                        ),
                        title: Text(
                          node.location.split(',').first,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: AccountGate.hideIp(context)
                            ? null
                            : Text(
                                node.ip,
                                style: const TextStyle(
                                  color: Palette.secondary,
                                  fontSize: 13,
                                ),
                              ),
                        trailing: Text(
                          !widget.fresh
                              ? 'Saved'
                              : node.vpnReady
                              ? 'FortisWire'
                              : 'Discovery',
                          style: const TextStyle(color: Palette.accent),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
