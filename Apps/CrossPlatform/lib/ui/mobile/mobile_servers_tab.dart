import 'package:flutter/material.dart';

import '../../core/models/host.dart';
import '../../core/models/session.dart';
import '../../core/state/workspace_controller.dart';
import '../shared/host_editor_dialog.dart';
import '../shared/new_session_dialog.dart';

class MobileServersTab extends StatelessWidget {
  const MobileServersTab({
    super.key,
    required this.controller,
    required this.onOpenConsole,
    required this.onOpenRemoteSession,
  });

  final WorkspaceController controller;
  final void Function(ConsoleSession console) onOpenConsole;
  final Future<void> Function(RelayHost host, RemoteSession session)
      onOpenRemoteSession;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final chrome = c.theme.chrome;

    return Scaffold(
      backgroundColor: chrome.surface,
      appBar: AppBar(
        title: Text(c.tr('Servers')),
        actions: [
          IconButton(
            tooltip: c.tr('Add Server'),
            icon: const Icon(Icons.add_rounded),
            onPressed: () =>
                showHostEditorDialog(context: context, controller: c),
          ),
        ],
      ),
      body: c.hosts.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.dns_outlined, size: 48, color: chrome.quiet),
                    const SizedBox(height: 12),
                    Text(
                      c.tr('No servers yet'),
                      style: TextStyle(
                        color: chrome.ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () =>
                          showHostEditorDialog(context: context, controller: c),
                      icon: const Icon(Icons.add_rounded),
                      label: Text(c.tr('Add Server')),
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              itemCount: c.hosts.length,
              itemBuilder: (context, index) {
                final host = c.hosts[index];
                final inv = c.inventories[host.id];
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  color: chrome.card,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: chrome.line),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: chrome.accent.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.dns_rounded,
                                color: chrome.accent,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    host.name,
                                    style: TextStyle(
                                      color: chrome.ink,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    host.endpoint,
                                    style: TextStyle(
                                      color: chrome.quiet,
                                      fontSize: 12,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!host.isDemo)
                              PopupMenuButton<String>(
                                icon: Icon(Icons.more_vert, color: chrome.quiet),
                                onSelected: (action) {
                                  if (action == 'edit') {
                                    showHostEditorDialog(
                                      context: context,
                                      controller: c,
                                      existing: host,
                                    );
                                  } else if (action == 'delete') {
                                    c.deleteHost(host);
                                  }
                                },
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text(c.tr('Edit Server')),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      c.tr('Delete'),
                                      style: TextStyle(color: c.theme.palette[1]),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        if (inv != null) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              _chip(inv.platform, chrome.jade),
                              if (inv.zmx) _chip('ZMX', chrome.accent),
                              if (inv.tmux) _chip('tmux', chrome.accent),
                              _chip(
                                '${inv.entries.length} sessions',
                                chrome.quiet,
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => c.refreshHost(host),
                                icon: const Icon(Icons.refresh_rounded, size: 16),
                                label: Text(c.tr('Load Sessions')),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () async {
                                  final console = await c.openDirectSsh(host);
                                  if (context.mounted) onOpenConsole(console);
                                },
                                icon: const Icon(Icons.terminal_rounded, size: 16),
                                label: Text(c.tr('Connect Directly')),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.filledTonal(
                              tooltip: c.tr('New Session'),
                              onPressed: () => showNewSessionDialog(
                                context: context,
                                controller: c,
                                host: host,
                              ),
                              icon: const Icon(Icons.add_rounded),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
