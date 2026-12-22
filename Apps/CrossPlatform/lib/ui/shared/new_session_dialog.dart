import 'package:flutter/material.dart';

import '../../core/models/host.dart';
import '../../core/models/session.dart';
import '../../core/state/workspace_controller.dart';

Future<void> showNewSessionDialog({
  required BuildContext context,
  required WorkspaceController controller,
  required RelayHost host,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _NewSessionDialog(controller: controller, host: host),
  );
}

class _NewSessionDialog extends StatefulWidget {
  const _NewSessionDialog({required this.controller, required this.host});

  final WorkspaceController controller;
  final RelayHost host;

  @override
  State<_NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<_NewSessionDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  late SessionKind _kind;
  bool _codex = false;

  @override
  void initState() {
    super.initState();
    final inv = widget.controller.inventories[widget.host.id];
    _kind = (inv?.zmx ?? true) ? SessionKind.zmx : SessionKind.tmux;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chrome = c.theme.chrome;
    final name = _nameCtrl.text.trim();
    final isValid = _kind == SessionKind.plain ||
        RemoteSession.validNameFor(name, _kind);

    return AlertDialog(
      backgroundColor: chrome.card,
      title: Text(
        c.tr('New Session'),
        style: TextStyle(color: chrome.ink, fontSize: 17, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.host.name,
              style: TextStyle(color: chrome.quiet, fontSize: 12),
            ),
            const SizedBox(height: 12),
            SegmentedButton<SessionKind>(
              segments: const [
                ButtonSegment(value: SessionKind.zmx, label: Text('ZMX')),
                ButtonSegment(value: SessionKind.tmux, label: Text('tmux')),
                ButtonSegment(value: SessionKind.plain, label: Text('SSH')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            if (_kind != SessionKind.plain) ...[
              const SizedBox(height: 14),
              TextField(
                controller: _nameCtrl,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: c.tr('Session Name'),
                  hintText: _kind == SessionKind.zmx ? 'work.1' : 'work-1',
                  errorText: (name.isNotEmpty && !isValid)
                      ? (_kind == SessionKind.tmux && name.contains('.')
                          ? 'tmux session names cannot contain "."'
                          : 'Use letters, digits, "-", "_", or "." (no leading ".")')
                      : null,
                ),
              ),
              if (_kind == SessionKind.zmx) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Start Codex'),
                  value: _codex,
                  onChanged: (v) => setState(() => _codex = v),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(c.tr('Cancel')),
        ),
        FilledButton(
          onPressed: (_kind == SessionKind.plain || (name.isNotEmpty && isValid))
              ? () {
                  Navigator.of(context).pop();
                  if (_kind == SessionKind.plain) {
                    c.openDirectSsh(widget.host);
                  } else {
                    c.openSession(
                      widget.host,
                      RemoteSession(kind: _kind, name: name),
                      create: true,
                      codex: _codex,
                    );
                  }
                }
              : null,
          child: Text(c.tr('Open')),
        ),
      ],
    );
  }
}
