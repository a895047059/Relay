import 'package:flutter/material.dart';

import '../../core/models/host.dart';
import '../../core/models/session.dart';
import '../../core/state/workspace_controller.dart';
import '../shared/host_editor_dialog.dart';
import '../shared/new_session_dialog.dart';
import '../shared/running_bars.dart';

class MobileSessionsTab extends StatelessWidget {
  const MobileSessionsTab({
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
    final openGroups = c.openServerGroups();

    return Scaffold(
      backgroundColor: chrome.surface,
      appBar: AppBar(
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.asset(
                'assets/icon/relay_icon.png',
                width: 26,
                height: 26,
                errorBuilder: (_, _, _) =>
                    Icon(Icons.terminal_rounded, color: chrome.accent, size: 22),
              ),
            ),
            const SizedBox(width: 9),
            const Text('Relay', style: TextStyle(fontWeight: FontWeight.w700)),
            if (c.demoMode) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: chrome.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  'DEMO',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: chrome.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (c.selectedHost != null)
            IconButton(
              tooltip: c.tr('Refresh'),
              icon: c.busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
              onPressed: c.busy ? null : () => c.refreshHost(),
            ),
          IconButton(
            tooltip: c.tr('Add Server'),
            icon: const Icon(Icons.add_rounded),
            onPressed: () => showHostEditorDialog(context: context, controller: c),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => c.refreshHost(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            if (c.hosts.isEmpty) _buildWelcomeCard(context, c),
            if (openGroups.isNotEmpty) ...[
              _sectionTitle(c.tr('Open Sessions'), chrome),
              const SizedBox(height: 8),
              for (final group in openGroups) ...[
                _hostGroupHeader(group.host, chrome),
                const SizedBox(height: 6),
                for (final console in group.sessions)
                  _ActiveConsoleCard(
                    controller: c,
                    console: console,
                    onTap: () => onOpenConsole(console),
                    onDisconnect: () => c.closeConsole(console),
                    onReconnect: () => c.reconnectConsole(console),
                  ),
                const SizedBox(height: 12),
              ],
            ],
            for (final host in c.hosts) ...[
              _buildHostSessionsSection(context, c, host),
            ],
          ],
        ),
      ),
      floatingActionButton: c.selectedHost != null
          ? FloatingActionButton.extended(
              backgroundColor: chrome.accent,
              foregroundColor: Colors.white,
              onPressed: () => showNewSessionDialog(
                context: context,
                controller: c,
                host: c.selectedHost!,
              ),
              icon: const Icon(Icons.add_rounded),
              label: Text(c.tr('New Session')),
            )
          : null,
    );
  }

  Widget _buildWelcomeCard(BuildContext context, WorkspaceController c) {
    final chrome = c.theme.chrome;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: chrome.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: chrome.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Persistent SSH on Mobile',
            style: TextStyle(
              color: chrome.ink,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            c.tr(
              'Persistent sessions stay on the server after disconnection. Use a direct connection for quick tasks.',
            ),
            style: TextStyle(color: chrome.quiet, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () =>
                      showHostEditorDialog(context: context, controller: c),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(c.tr('Add Server')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => c.toggleDemoMode(true),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Try Demo'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHostSessionsSection(
    BuildContext context,
    WorkspaceController c,
    RelayHost host,
  ) {
    final chrome = c.theme.chrome;
    final inv = c.inventories[host.id];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.dns_rounded, size: 15, color: chrome.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                host.name,
                style: TextStyle(
                  color: chrome.ink,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
            TextButton(
              onPressed: () => c.refreshHost(host),
              child: Text(
                inv == null ? c.tr('Load Sessions') : c.tr('Refresh'),
                style: TextStyle(fontSize: 12, color: chrome.accent),
              ),
            ),
          ],
        ),
        if (inv == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              host.endpoint,
              style: TextStyle(
                color: chrome.quiet,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
            ),
          )
        else if (inv.entries.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              c.tr(
                'No persistent sessions yet. Create one to resume work after closing the window.',
              ),
              style: TextStyle(color: chrome.quiet, fontSize: 12),
            ),
          )
        else
          ...inv.entries.map((entry) {
            final opened = c.consoles.any(
              (s) =>
                  s.host.sameDestination(host) &&
                  s.session.id == entry.id &&
                  !s.ended,
            );
            return _RemoteSessionCard(
              controller: c,
              host: host,
              entry: entry,
              opened: opened,
              onOpen: () => onOpenRemoteSession(host, entry),
              onDelete: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(c.tr('Delete remote session?')),
                    content: Text(
                      c.tr(
                        'Delete the {1} session “{2}” on “{0}”? All tasks will stop and connections will close. Unsaved work may be lost. This cannot be undone.',
                        [host.name, entry.kind.rawValue, entry.name],
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        child: Text(c.tr('Cancel')),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.theme.palette[1],
                        ),
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text(c.tr('Delete Remote Session')),
                      ),
                    ],
                  ),
                );
                if (ok == true) {
                  final err = await c.terminateRemoteSession(host, entry);
                  if (err != null && context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(err)));
                  }
                }
              },
            );
          }),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _sectionTitle(String text, dynamic chrome) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        color: chrome.quiet,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.7,
      ),
    );
  }

  Widget _hostGroupHeader(RelayHost host, dynamic chrome) {
    return Row(
      children: [
        Icon(Icons.hub_outlined, size: 14, color: chrome.quiet),
        const SizedBox(width: 6),
        Text(
          host.name,
          style: TextStyle(
            color: chrome.quiet,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _ActiveConsoleCard extends StatelessWidget {
  const _ActiveConsoleCard({
    required this.controller,
    required this.console,
    required this.onTap,
    required this.onDisconnect,
    required this.onReconnect,
  });

  final WorkspaceController controller;
  final ConsoleSession console;
  final VoidCallback onTap;
  final VoidCallback onDisconnect;
  final VoidCallback onReconnect;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: console,
      builder: (context, _) {
        final c = controller;
        final chrome = c.theme.chrome;
        final idle = SessionIdle.compact(
          DateTime.now().difference(console.lastAction),
          c.tr,
        );
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          color: chrome.card,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: chrome.line),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: chrome.accent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Center(
                      child: console.activity == SessionActivity.running
                          ? RunningBars(color: chrome.jade, size: 16)
                          : Icon(
                              Icons.terminal_rounded,
                              color: chrome.accent,
                              size: 20,
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                console.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: chrome.ink,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            SessionActivityBadge(
                              activity: console.activity,
                              chrome: chrome,
                              question: console.question,
                              ended: console.ended,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              idle,
                              style: TextStyle(
                                color: chrome.quiet,
                                fontSize: 11,
                                fontFamily: 'monospace',
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            _kindPill(console.session.kind.rawValue, chrome),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                console.ended
                                    ? (console.retryPending
                                        ? c.tr('Waiting to reconnect')
                                        : c.tr('Disconnected'))
                                    : console.host.endpoint,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: console.ended
                                      ? Colors.orange
                                      : chrome.quiet,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (console.ended)
                    IconButton(
                      tooltip: c.tr('Reconnect'),
                      icon: Icon(Icons.refresh_rounded, color: chrome.accent),
                      onPressed: onReconnect,
                    ),
                  IconButton(
                    tooltip: c.tr('Disconnect'),
                    icon: Icon(Icons.close_rounded, color: chrome.quiet),
                    onPressed: onDisconnect,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RemoteSessionCard extends StatelessWidget {
  const _RemoteSessionCard({
    required this.controller,
    required this.host,
    required this.entry,
    required this.opened,
    required this.onOpen,
    required this.onDelete,
  });

  final WorkspaceController controller;
  final RelayHost host;
  final RemoteSession entry;
  final bool opened;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final chrome = c.theme.chrome;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      color: chrome.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: chrome.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: chrome.sidebar,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  entry.program == 'codex'
                      ? Icons.code_rounded
                      : Icons.terminal_rounded,
                  size: 19,
                  color: opened || entry.connected ? chrome.jade : chrome.quiet,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: chrome.ink,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        _kindPill(entry.kind.rawValue, chrome),
                        const SizedBox(width: 8),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: opened || entry.connected
                                ? chrome.jade
                                : chrome.quiet.withValues(alpha: 0.45),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          opened
                              ? c.tr('Open here')
                              : entry.connected
                                  ? c.tr('Attached')
                                  : c.tr('Detached'),
                          style: TextStyle(color: chrome.quiet, fontSize: 12),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_vert_rounded, color: chrome.quiet),
                onSelected: (v) {
                  if (v == 'open') onOpen();
                  if (v == 'delete') onDelete();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'open',
                    child: Text(c.tr('Open Session')),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      c.tr('Delete Remote Session…'),
                      style: TextStyle(color: c.theme.palette[1]),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _kindPill(String label, dynamic chrome) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: chrome.accent.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: chrome.accent,
        fontSize: 10,
        fontWeight: FontWeight.w700,
        fontFamily: 'monospace',
      ),
    ),
  );
}
