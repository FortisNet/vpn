import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'copyable_value.dart';
import 'diagnostics.dart';
import 'palette.dart';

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

class LogDrawer extends StatefulWidget {
  const LogDrawer({super.key, this.save = saveDiagnostics});
  final Future<bool> Function(String) save;
  @override
  State<LogDrawer> createState() => _LogDrawerState();
}

class _LogDrawerState extends State<LogDrawer> {
  bool saving = false;
  String? message;

  Future<void> save() async {
    setState(() {
      saving = true;
      message = null;
    });
    try {
      if (await widget.save(diagnostics.export())) message = 'Logs saved';
    } catch (_) {
      message = 'Could not save logs. Try another location.';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Drawer(
      width: 320.0.clamp(width / 2, width).toDouble(),
      backgroundColor: Palette.background,
      semanticLabel: 'VPN logs',
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ListenableBuilder(
            listenable: diagnostics,
            builder: (context, _) {
              final rows = diagnostics.events;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.receipt_long_outlined,
                        color: Palette.accent,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Logs',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close logs',
                        onPressed: () => Scaffold.of(context).closeEndDrawer(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const Text(
                    'Latest 500 events · UTC · This session only',
                    style: TextStyle(color: Palette.secondary),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: rows.isEmpty
                        ? const Center(child: Text('No events yet'))
                        : ListView.separated(
                            itemCount: rows.length,
                            separatorBuilder: (_, _) =>
                                const Divider(color: Palette.line),
                            itemBuilder: (_, i) {
                              final row = rows[i];
                              return InkWell(
                                onTap: () => showDialog<void>(
                                  context: context,
                                  builder: (_) => _Details(row),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              row.time
                                                  .toIso8601String()
                                                  .substring(11, 23),
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Palette.secondary,
                                              ),
                                            ),
                                            Text(
                                              row.summary,
                                              style: TextStyle(
                                                color: row.failed
                                                    ? Palette.muted
                                                    : Palette.text,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Icon(
                                        Icons.chevron_right,
                                        size: 18,
                                        color: Palette.secondary,
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  if (message != null) Text(message!),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      TextButton(
                        onPressed: rows.isEmpty || saving
                            ? null
                            : () {
                                message = null;
                                diagnostics.clear();
                              },
                        child: const Text('Clear'),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: rows.isEmpty || saving ? null : save,
                        icon: const Icon(Icons.save_alt),
                        label: const Text('Save logs'),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details(this.event);
  final DiagnosticEvent event;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: diagnostics,
    builder: (context, _) {
      final current = diagnostics.latest(event);
      final fields = current.details.entries;
      return AlertDialog(
        backgroundColor: Palette.surface,
        insetPadding: const EdgeInsets.all(16),
        title: Text(current.isRequest ? 'Request details' : 'Event details'),
        content: SizedBox(
          width: 430,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final field in fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          field.key,
                          style: const TextStyle(
                            color: Palette.secondary,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          field.value,
                          style: TextStyle(
                            color: field.key == 'Result' && current.failed
                                ? Palette.muted
                                : Palette.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(color: Palette.line),
                const Text(
                  'Headers, query values, credentials and body contents are excluded for privacy.',
                  style: TextStyle(fontSize: 12, color: Palette.secondary),
                ),
              ],
            ),
          ),
        ),
        actions: [
          CopyButton(
            label: 'details',
            text: fields.map((e) => '${e.key}: ${e.value}').join('\n'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}
