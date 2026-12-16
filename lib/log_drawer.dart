import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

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
              final rows = diagnostics.newest;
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
                              final row = rows[i].split('  ');
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    row.first.substring(11, 23),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Palette.secondary,
                                    ),
                                  ),
                                  Text(
                                    row.last,
                                    style: TextStyle(
                                      color:
                                          RegExp(
                                            r'failed|error|timeout|invalid|denied|HTTP [45]',
                                            caseSensitive: false,
                                          ).hasMatch(row.last)
                                          ? Palette.muted
                                          : Palette.text,
                                    ),
                                  ),
                                ],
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
