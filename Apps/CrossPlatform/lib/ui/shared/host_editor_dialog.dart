import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/models/host.dart';
import '../../core/state/workspace_controller.dart';

Future<void> showHostEditorDialog({
  required BuildContext context,
  required WorkspaceController controller,
  RelayHost? existing,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _HostEditorDialog(
      controller: controller,
      existing: existing,
    ),
  );
}

class _HostEditorDialog extends StatefulWidget {
  const _HostEditorDialog({
    required this.controller,
    this.existing,
  });

  final WorkspaceController controller;
  final RelayHost? existing;

  @override
  State<_HostEditorDialog> createState() => _HostEditorDialogState();
}

class _HostEditorDialogState extends State<_HostEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _pemCtrl;
  late final TextEditingController _passphraseCtrl;
  late LoginMethod _method;
  String? _error;

  @override
  void initState() {
    super.initState();
    final h = widget.existing;
    _nameCtrl = TextEditingController(text: h?.name ?? '');
    _addressCtrl = TextEditingController(text: h?.address ?? '');
    _userCtrl = TextEditingController(text: h?.user ?? '');
    _portCtrl = TextEditingController(text: h?.port.isNotEmpty == true ? h!.port : '22');
    _groupCtrl = TextEditingController(text: h?.group ?? 'SSH');
    _passwordCtrl = TextEditingController();
    _pemCtrl = TextEditingController();
    _passphraseCtrl = TextEditingController();
    _method = h?.effectiveLogin ?? LoginMethod.password;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addressCtrl.dispose();
    _userCtrl.dispose();
    _portCtrl.dispose();
    _groupCtrl.dispose();
    _passwordCtrl.dispose();
    _pemCtrl.dispose();
    _passphraseCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickKeyFile() async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    final filePath = picked?.files.single.path;
    if (filePath == null) return;
    try {
      final text = await File(filePath).readAsString();
      setState(() => _pemCtrl.text = text);
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _save() async {
    final address = _addressCtrl.text.trim();
    final user = _userCtrl.text.trim();
    final port = _portCtrl.text.trim();
    final name = _nameCtrl.text.trim().isEmpty ? address : _nameCtrl.text.trim();
    final group = _groupCtrl.text.trim().isEmpty ? 'SSH' : _groupCtrl.text.trim();
    final id = widget.existing?.id ??
        'host-${DateTime.now().millisecondsSinceEpoch}';

    final host = RelayHost(
      id: id,
      name: name,
      group: group,
      address: address,
      user: user,
      port: port,
      custom: true,
      login: _method,
      secretId: widget.existing?.secretId ?? id,
    );
    if (!host.valid || address.isEmpty) {
      setState(() {
        _error = widget.controller.tr(
          'Enter a valid server address, username, and port (1-65535).',
        );
      });
      return;
    }

    await widget.controller.saveHost(
      host,
      password: _method == LoginMethod.password ? _passwordCtrl.text : null,
      privateKeyPem: _method == LoginMethod.key ? _pemCtrl.text : null,
      passphrase: _method == LoginMethod.key ? _passphraseCtrl.text : null,
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chrome = c.theme.chrome;

    return AlertDialog(
      backgroundColor: chrome.card,
      title: Text(
        widget.existing == null ? c.tr('Add Server') : c.tr('Edit Server'),
        style: TextStyle(color: chrome.ink, fontSize: 17, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: c.tr('Name'),
                  hintText: 'prod-server-01',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _addressCtrl,
                      decoration: InputDecoration(
                        labelText: c.tr('Address'),
                        hintText: '192.168.1.10',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 1,
                    child: TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: c.tr('Port')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _userCtrl,
                      decoration: InputDecoration(
                        labelText: c.tr('Username'),
                        hintText: 'root',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _groupCtrl,
                      decoration: InputDecoration(labelText: c.tr('Group')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SegmentedButton<LoginMethod>(
                segments: [
                  ButtonSegment(
                    value: LoginMethod.automatic,
                    label: Text(c.tr('Automatic')),
                  ),
                  ButtonSegment(
                    value: LoginMethod.password,
                    label: Text(c.tr('Password')),
                  ),
                  ButtonSegment(
                    value: LoginMethod.key,
                    label: Text(c.tr('Private Key')),
                  ),
                ],
                selected: {_method},
                onSelectionChanged: (s) => setState(() => _method = s.first),
              ),
              const SizedBox(height: 12),
              if (_method == LoginMethod.password)
                TextField(
                  controller: _passwordCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: c.tr('Password'),
                    helperText: c.tr('Stored securely in system keystore'),
                  ),
                ),
              if (_method == LoginMethod.key) ...[
                Row(
                  children: [
                    Text(
                      c.tr('Private Key'),
                      style: TextStyle(color: chrome.quiet, fontSize: 12),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _pickKeyFile,
                      icon: const Icon(Icons.file_open_outlined, size: 16),
                      label: Text(c.tr('Import…')),
                    ),
                  ],
                ),
                TextField(
                  controller: _pemCtrl,
                  maxLines: 4,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                  decoration: const InputDecoration(
                    hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _passphraseCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: c.tr('Passphrase (optional)'),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(
                    color: c.theme.palette[1],
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(c.tr('Cancel')),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(c.tr('Save')),
        ),
      ],
    );
  }
}
