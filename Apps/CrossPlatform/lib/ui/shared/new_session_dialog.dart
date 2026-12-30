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
  late String _suggestedName;
  bool _codex = false;

  Set<String> _existingNames() {
    final used = <String>{};
    final inv = widget.controller.inventories[widget.host.id];
    if (inv != null) {
      for (final e in inv.entries) {
        used.add(e.name);
      }
    }
    for (final c in widget.controller.consoles) {
      if (!c.isLocal && c.host.sameDestination(widget.host)) {
        used.add(c.session.name);
      }
    }
    return used;
  }

  void _regenerateName({bool overwrite = true}) {
    final next = RemoteSession.randomName(excluding: _existingNames());
    _suggestedName = next;
    if (overwrite || _nameCtrl.text.trim().isEmpty) {
      _nameCtrl.text = next;
    }
  }

  @override
  void initState() {
    super.initState();
    final inv = widget.controller.inventories[widget.host.id];
    _kind = (inv?.zmx ?? true) ? SessionKind.zmx : SessionKind.tmux;
    _suggestedName = RemoteSession.randomName(excluding: _existingNames());
    _nameCtrl.text = _suggestedName;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _submit(bool canSubmit, String effectiveName) {
    if (!canSubmit) return;
    final c = widget.controller;
    Navigator.of(context).pop();
    if (_kind == SessionKind.plain) {
      c.openDirectSsh(widget.host);
    } else {
      c.openSession(
        widget.host,
        RemoteSession(kind: _kind, name: effectiveName),
        create: true,
        codex: _codex,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chrome = c.theme.chrome;
    final rawName = _nameCtrl.text.trim();
    final effectiveName = rawName.isEmpty ? _suggestedName : rawName;
    final isValid = _kind == SessionKind.plain ||
        RemoteSession.validNameFor(effectiveName, _kind);
    final isDuplicate = _kind != SessionKind.plain &&
        (c.inventories[widget.host.id]?.entries.any(
              (e) => e.kind == _kind && e.name == effectiveName,
            ) ??
            false);
    final canSubmit = _kind == SessionKind.plain || (isValid && !isDuplicate);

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
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _submit(canSubmit, effectiveName),
                decoration: InputDecoration(
                  labelText: c.tr('Session Name'),
                  hintText: _suggestedName,
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    tooltip: c.tr('Refresh'),
                    onPressed: () => setState(() => _regenerateName(overwrite: true)),
                  ),
                  errorText: isDuplicate
                      ? c.tr('A session with this name already exists. Open it from the list.')
                      : (rawName.isNotEmpty && !isValid)
                          ? (_kind == SessionKind.tmux && rawName.contains('.')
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
          onPressed: canSubmit ? () => _submit(canSubmit, effectiveName) : null,
          child: Text(c.tr('Open')),
        ),
      ],
    );
  }
}
