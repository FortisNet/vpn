import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';
import 'diagnostics.dart';
import 'log_preview.dart';
import 'log_search.dart';
import 'palette.dart';
import 'sheet_handle.dart';
import 'journey_strings.dart';

Future<bool> saveDiagnostics(String text) async {
  final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
  return await FilePicker.saveFile(
        fileName: 'Fortis-VPN-$stamp.txt',
        bytes: utf8.encode(text),
        mimeType: 'text/plain',
        dialogTitle: 'Save VPN logs',
      ) !=
      null;
}

enum _Filter {
  all('All'),
  errors('Failures'),
  pending('Pending'),
  slow('Slow ≥ 1 s'),
  http('HTTP'),
  native('Native VPN');

  const _Filter(this.label);
  final String label;
  bool matches(DiagnosticEvent row) => switch (this) {
    all => true,
    errors => row.failed,
    pending => row.pending,
    slow => row.slow,
    http => row.isRequest,
    native => row.native,
  };
}

class LogPage extends StatefulWidget {
  const LogPage({super.key, this.save = saveDiagnostics});
  final Future<bool> Function(String) save;

  @override
  State<LogPage> createState() => _LogPageState();
}

class _LogPageState extends State<LogPage> {
  final search = TextEditingController();
  final searchFocus = FocusNode(debugLabel: 'Log search');
  final searchQuery = ValueNotifier(LogSearch(''));
  late final changes = Listenable.merge([diagnostics, searchQuery]);

  void _filterText(String text) {
    message = null;
    searchQuery.value = LogSearch(text);
  }

  void _clearSearch() {
    search.clear();
    _filterText('');
    searchFocus.requestFocus();
  }

  _Filter filter = _Filter.all;
  bool saving = false;
  String? message;

  @override
  void dispose() {
    searchFocus.dispose();
    search.dispose();
    searchQuery.dispose();
    super.dispose();
  }

  Future<void> save(List<DiagnosticEvent> rows) async {
    setState(() {
      saving = true;
      message = null;
    });
    try {
      if (await widget.save(Diagnostics.exportView(rows))) {
        message = 'Logs saved';
      }
    } catch (_) {
      message = 'Could not save logs. Try another location.';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> clear() async {
    final tr = JourneyStrings.of(context).localize;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('Clear all logs?')),
        content: Text(
          tr(
            'This removes the entire session history, including hidden results.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(tr('Clear')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      message = null;
      filter = _Filter.all;
      search.clear();
      searchQuery.value = LogSearch('');
    });
    diagnostics.clear();
  }

  @override
  Widget build(BuildContext context) {
    final tr = JourneyStrings.of(context).localize;
    return ListenableBuilder(
      listenable: changes,
      // Keep the editor and its input connection stable when the first
      // character reveals Clear or a live log event changes the result list.
      child: TextField(
        controller: search,
        focusNode: searchFocus,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => searchFocus.unfocus(),
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        onChanged: _filterText,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: tr('Search ID, endpoint or result'),
          border: const OutlineInputBorder(),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: search,
            builder: (_, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: tr('Clear search'),
                    icon: const Icon(Icons.close),
                    onPressed: _clearSearch,
                  ),
          ),
        ),
      ),
      builder: (context, input) {
        final operations = diagnostics.operations;
        final query = searchQuery.value;
        final matches = !query.active
            ? operations
            : operations.where(query.matches).toList();
        final rows = matches.where(filter.matches).toList();
        final gap = AppTheme.cardGap(context);
        return Scaffold(
          appBar: AppBar(
            title: Text(
              tr('Logs'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              IconButton(
                tooltip: tr('Save visible logs'),
                icon: const Icon(Icons.save_alt),
                onPressed: rows.isEmpty || saving ? null : () => save(rows),
              ),
              IconButton(
                tooltip: tr('Clear all logs'),
                icon: const Icon(Icons.delete_outline),
                onPressed: operations.isEmpty || saving ? null : clear,
              ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: CustomScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(16, gap, 16, gap),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '${tr('Live')} · ${rows.length}/${operations.length} ${tr('operations')} · UTC',
                              style: TextStyle(
                                color: Palette.accent,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              '${Diagnostics.environment} · ${tr('Latest 500 events · This session only')}',
                              style: const TextStyle(
                                color: Palette.secondary,
                                fontSize: 13,
                              ),
                            ),
                            SizedBox(height: gap),
                            input!,
                            SizedBox(height: gap),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final option in _Filter.values)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: ChoiceChip(
                                        label: Text(
                                          '${tr(option.label)} ${matches.where(option.matches).length}',
                                        ),
                                        selected: filter == option,
                                        showCheckmark: false,
                                        onSelected: (selected) => setState(() {
                                          filter = selected
                                              ? option
                                              : _Filter.all;
                                          message = null;
                                        }),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (message != null) Text(tr(message!)),
                            if (rows.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 32,
                                ),
                                child: Text(
                                  tr(
                                    operations.isEmpty
                                        ? 'No events yet'
                                        : 'No matching operations',
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        return _LogRow(
                          event: row,
                          query: query,
                          onTap: () => showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            useSafeArea: true,
                            showDragHandle: false,
                            clipBehavior: Clip.antiAlias,
                            backgroundColor: Palette.surface,
                            builder: (_) => FractionallySizedBox(
                              heightFactor: .8,
                              child: _LogSheet(rows, index, query),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({
    required this.event,
    required this.onTap,
    required this.query,
  });
  final LogSearch query;
  final DiagnosticEvent event;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final color = event.failed
        ? Palette.muted
        : event.pending
        ? Palette.accent
        : Palette.secondary;
    final subtitle = [
      event.time.toIso8601String().substring(11, 23),
      event.source,
      if (event.sent != null) '↑ ${event.sent} B',
      if (event.received != null) '↓ ${event.received} B',
      ?event.responseInfo,
    ].join(' · ');
    var description = event.description;
    if (event.isRequest && query.words.isNotEmpty) {
      final endpoint = event.details['Endpoint']!;
      if (query.contains(endpoint)) {
        description = description.replaceFirst(
          event.operation.substring(event.method!.length + 1),
          endpoint,
        );
      }
    }
    final snippet = query.contextLine(
      event,
      '${event.summary} $description $subtitle',
    );
    return Column(
      children: [
        const Divider(height: 1, color: Palette.line),
        ListTile(
          onTap: onTap,
          leading: SizedBox(
            width: 40,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  event.failed
                      ? Icons.error_outline
                      : event.pending
                      ? Icons.schedule
                      : event.isRequest
                      ? Icons.swap_vert
                      : Icons.memory,
                  color: color,
                  size: 22,
                ),
                if (event.id case final id?)
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: query.text(
                        '#$id',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Palette.secondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          title: Text.rich(
            TextSpan(
              children: [
                if (event.method case final method?)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Palette.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          child: query.text(
                            method,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Palette.accent,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                query.span(description),
              ],
            ),
            style: TextStyle(
              fontSize: 15,
              color: event.failed ? color : Palette.text,
            ),
          ),
          subtitle: query.text(
            [subtitle, ?snippet].join('\n'),
            style: const TextStyle(fontSize: 12, color: Palette.secondary),
          ),
          trailing: const Icon(Icons.chevron_right, size: 18),
        ),
      ],
    );
  }
}

// Keep the filtered order from the tap. A new operation may finish while the
// user is reading, but it must never change what Next or Back points to.
class _LogSheet extends StatefulWidget {
  const _LogSheet(this.rows, this.initial, this.query);
  final LogSearch query;
  final List<DiagnosticEvent> rows;
  final int initial;

  @override
  State<_LogSheet> createState() => _LogSheetState();
}

class _LogSheetState extends State<_LogSheet> {
  late int index = widget.initial;
  late final pages = PageController(initialPage: index);
  late final rows = List.of(widget.rows);
  final pending = <int, int>{};

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row.pending && row.id != null) pending[row.id!] = i;
    }
    if (pending.isNotEmpty) {
      _resolvePending();
      diagnostics.addListener(_resolvePending);
    }
  }

  // Retain a matching completion even if it later rolls out of the live log.
  void _resolvePending() {
    if (pending.isEmpty) return;
    var changed = false;
    for (final event in diagnostics.events) {
      if (event.pending) continue;
      final position = pending.remove(event.id);
      if (position == null) continue;
      rows[position] = event;
      changed = true;
      if (pending.isEmpty) break;
    }
    if (changed) setState(() {});
  }

  @override
  void dispose() {
    diagnostics.removeListener(_resolvePending);
    pages.dispose();
    super.dispose();
  }

  void move(int delta) => pages.animateToPage(
    index + delta,
    duration: const Duration(milliseconds: 230),
    curve: Curves.easeOutCubic,
  );

  @override
  Widget build(BuildContext context) {
    final tr = JourneyStrings.of(context).localize;
    final current = rows[index];
    return SafeArea(
      top: false,
      child: Column(
        children: [
          ColoredBox(
            color: Palette.sidebar,
            child: Column(
              key: const ValueKey('log-header'),
              children: [
                const SheetHandle(gripKey: ValueKey('log-handle')),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr(
                            current.isRequest
                                ? 'Request details'
                                : 'Event details',
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (current.id case final id?)
                        widget.query.text(
                          '#$id',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: Palette.secondary,
                          ),
                        ),
                      CopyButton(
                        label: 'details',
                        text: {
                          ...current.details,
                          ...current.previews,
                        }.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(color: Palette.line, height: 1),
          Expanded(
            child: PageView.builder(
              controller: pages,
              itemCount: rows.length,
              onPageChanged: (value) => setState(() => index = value),
              itemBuilder: (_, i) =>
                  _LogCard(rows[i], widget.query, position: i),
            ),
          ),
          AnimatedBuilder(
            animation: pages,
            builder: (context, _) {
              // Follow the swipe between entries, including a cancelled drag.
              final page = pages.hasClients ? pages.page : null;
              final progress = ((page ?? index) + 1) / rows.length;
              return SizedBox(
                height: 2,
                width: double.infinity,
                child: ColoredBox(
                  color: Palette.line,
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: progress.clamp(0.0, 1.0),
                    child: const ColoredBox(
                      key: ValueKey('log-page-progress'),
                      color: Palette.accent,
                    ),
                  ),
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: index > 0 ? () => move(-1) : null,
                      child: Text(tr('Back')),
                    ),
                  ),
                ),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${index + 1} / ${rows.length}',
                      style: const TextStyle(color: Palette.secondary),
                    ),
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: index + 1 < rows.length ? () => move(1) : null,
                      child: Text(tr('Next')),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LogCard extends StatelessWidget {
  const _LogCard(this.event, this.query, {required this.position});
  final LogSearch query;
  final DiagnosticEvent event;
  final int position;

  @override
  Widget build(BuildContext context) {
    final tint = event.failed ? Palette.muted : Palette.accent;
    final fields = event.details;
    final gap = AppTheme.cardGap(context);
    final remaining = Map.of(fields)..remove('Request ID');
    // Some terms match only list metadata (for example Flutter or Pending).
    // Keep those hits visible without adding permanent fields to the sheet.
    if (query.words.isNotEmpty) {
      final extra = query.contextLine(
        event,
        [
          ...fields.values,
          ...event.previews.values,
          if (event.isRequest && (event.start != null || event.pending))
            (event.start ?? event.time).toLocal().toIso8601String().substring(
              11,
              19,
            ),
        ].join('\n'),
      );
      if (extra != null) remaining['Search match'] = extra;
    }
    if (event.isRequest) {
      remaining.removeWhere(
        (key, _) => const {
          'Method',
          'Duration',
          'Response',
          'Result',
          'Response size',
          'Endpoint',
        }.contains(key),
      );
    }
    final attributes = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final field in remaining.entries)
          Padding(
            padding: EdgeInsets.only(top: gap),
            child: _LogField(
              query,
              field.key,
              field.value,
              color: field.key == 'Result' ? tint : Palette.text,
            ),
          ),
      ],
    );
    return SingleChildScrollView(
      key: PageStorageKey(position),
      primary: false,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (event.isRequest) ...[
            _RequestSummary(event, fields, query),
            for (final field in event.previews.entries)
              Padding(
                padding: EdgeInsets.only(top: gap),
                child: LogPreview(
                  query: query,
                  position: position,
                  label: field.key,
                  value: field.value,
                ),
              ),
            Padding(
              padding: EdgeInsets.only(top: gap),
              child: LogSection(
                position: position,
                label: 'More',
                initiallyExpanded: remaining.values.any(query.contains),
                child: attributes,
              ),
            ),
          ] else ...[
            _DetailBox(
              child: query.text(
                event.description,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: tint,
                ),
              ),
            ),
            attributes,
          ],
        ],
      ),
    );
  }
}

class _RequestSummary extends StatelessWidget {
  const _RequestSummary(this.event, this.fields, this.query);
  final LogSearch query;
  final DiagnosticEvent event;
  final Map<String, String> fields;

  @override
  Widget build(BuildContext context) {
    // A start event already has its own timestamp. Never substitute a delayed
    // native delivery timestamp when the start is unavailable.
    final start = event.pending ? event.time : event.start;
    final clock = start?.toLocal().toIso8601String().substring(11, 19);
    final gap = AppTheme.cardGap(context);
    final tint = event.failed ? Palette.muted : Palette.accent;

    Widget row(List<String> names) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final name in names) ...[
            if (name != names.first) SizedBox(width: gap),
            Expanded(
              child: _DetailBox(
                child: _LogField(
                  query,
                  name,
                  (name == 'Request time' ? clock : fields[name]) ?? '—',
                  color: switch (name) {
                    'Method' => Palette.accent,
                    'Response' || 'Result' => tint,
                    _ => Palette.text,
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DetailBox(child: _LogField(query, 'Endpoint', fields['Endpoint']!)),
        SizedBox(height: gap),
        row(const ['Method', 'Duration', 'Request time']),
        SizedBox(height: gap),
        row(const ['Response', 'Result', 'Response size']),
      ],
    );
  }
}

class _DetailBox extends StatelessWidget {
  const _DetailBox({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Palette.sidebar,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(padding: const EdgeInsets.all(10), child: child),
  );
}

class _LogField extends StatelessWidget {
  const _LogField(
    this.query,
    this.label,
    this.value, {
    this.color = Palette.text,
  });
  final LogSearch query;
  final String label, value;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        style: const TextStyle(color: Palette.secondary, fontSize: 12),
      ),
      const SizedBox(height: 4),
      query.text(
        value,
        style: TextStyle(
          color: color,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
    ],
  );
}
