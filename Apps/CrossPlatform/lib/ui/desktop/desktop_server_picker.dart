import 'package:flutter/material.dart';

import '../../core/state/workspace_controller.dart';
import '../shared/host_editor_dialog.dart';

/// Quick Server Switcher (`Ctrl+K`) matching macOS Relay 1.8.7 `ServerPicker`.
Future<void> showDesktopServerPicker({
  required BuildContext context,
  required WorkspaceController controller,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _DesktopServerPickerDialog(controller: controller),
  );
}

class _DesktopServerPickerDialog extends StatefulWidget {
  const _DesktopServerPickerDialog({required this.controller});
  final WorkspaceController controller;

  @override
  State<_DesktopServerPickerDialog> createState() =>
      _DesktopServerPickerDialogState();
}

class _DesktopServerPickerDialogState
    extends State<_DesktopServerPickerDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chrome = c.theme.chrome;
    final matches = c.hosts.where((h) => h.matches(_query)).toList();

    return Dialog(
      backgroundColor: chrome.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 520),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      onChanged: (v) => setState(() => _query = v),
                      onSubmitted: (_) {
                        if (matches.isNotEmpty) {
                          Navigator.of(context).pop();
                          c.selectHost(matches.first);
                        }
                      },
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        hintText: c.tr('Select Server'),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: c.tr('Add Server'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      showHostEditorDialog(context: context, controller: c);
                    },
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            c.tr('No matching servers'),
                            style: TextStyle(color: chrome.quiet),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton(
                            onPressed: () {
                              c.toggleDemoMode(true);
                              Navigator.of(context).pop();
                            },
                            child: const Text('Enable Demo Servers'),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      itemCount: matches.length,
                      itemBuilder: (_, idx) {
                        final h = matches[idx];
                        final selected = c.selectedHost?.id == h.id;
                        return ListTile(
                          selected: selected,
                          leading: Icon(
                            Icons.dns_rounded,
                            color: selected ? chrome.accent : chrome.quiet,
                          ),
                          title: Text(
                            h.name,
                            style: TextStyle(
                              color: chrome.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${h.endpoint} · ${h.group}',
                            style: TextStyle(
                              color: chrome.quiet,
                              fontSize: 12,
                              fontFamily: 'monospace',
                            ),
                          ),
                          onTap: () {
                            Navigator.of(context).pop();
                            c.selectHost(h);
                          },
                        );
                      },
                    ),
            ),
            Divider(height: 1, color: chrome.line),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Text(
                    'Demo Mode',
                    style: TextStyle(color: chrome.quiet, fontSize: 12),
                  ),
                  const Spacer(),
                  Switch(
                    value: c.demoMode,
                    onChanged: (v) {
                      c.toggleDemoMode(v);
                      setState(() {});
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
