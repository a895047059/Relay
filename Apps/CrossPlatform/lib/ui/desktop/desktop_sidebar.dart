import 'package:flutter/material.dart';

import '../../core/models/session.dart';
import '../../core/services/local_pty_service.dart';
import '../../core/state/workspace_controller.dart';
import '../shared/running_bars.dart';

/// Exact macOS Relay 1.8.7 thin-line tree sidebar:
/// - Local terminal group pinned at top
/// - Remote hosts naturally sorted by name
/// - 1pt vertical connector line linking sessions under each server
/// - 2pt active indicator bar on selected session
/// - Single-line truncation + hover-revealed close button
class DesktopSidebar extends StatefulWidget {
  const DesktopSidebar({
    super.key,
    required this.controller,
    required this.onAddServer,
    required this.onOpenServerPicker,
    required this.onOpenSettings,
    required this.onNewLocalTerminal,
  });

  final WorkspaceController controller;
  final VoidCallback onAddServer;
  final VoidCallback onOpenServerPicker;
  final VoidCallback onOpenSettings;
  final void Function(LocalShellKind? preferred) onNewLocalTerminal;

  @override
  State<DesktopSidebar> createState() => _DesktopSidebarState();
}

class _DesktopSidebarState extends State<DesktopSidebar> {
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
    final groups = c.openServerGroups(search: _query);

    return Container(
      key: const Key('desktop_sidebar'),
      width: 256,
      decoration: BoxDecoration(
        color: chrome.sidebar.withValues(alpha: c.windowOpacity),
        border: Border(right: BorderSide(color: chrome.line, width: 1)),
      ),
      child: Column(
        children: [
          // Top toolbar
          SizedBox(
            height: 48,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  const Spacer(),
                  _toolIcon(
                    icon: Icons.view_sidebar_outlined,
                    tooltip: c.tr('Hide Sidebar'),
                    color: chrome.ink,
                    onTap: c.toggleSidebar,
                  ),
                  _toolIcon(
                    icon: Icons.add_rounded,
                    tooltip: '${c.tr('Add Server')} (Ctrl+Shift+N)',
                    color: chrome.ink,
                    onTap: widget.onAddServer,
                  ),
                ],
              ),
            ),
          ),

          // Search box
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: chrome.ink.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: chrome.ink.withValues(alpha: 0.08),
                  width: 0.75,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 14, color: chrome.quiet),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _query = v),
                      onSubmitted: (_) {
                        final first =
                            groups.expand((g) => g.sessions).firstOrNull;
                        if (first != null) {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                          c.activateConsole(first);
                        }
                      },
                      style: TextStyle(color: chrome.ink, fontSize: 12),
                      decoration: InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: c.tr('Search open sessions'),
                        hintStyle: TextStyle(color: chrome.quiet, fontSize: 12),
                      ),
                    ),
                  ),
                  if (_query.isNotEmpty)
                    InkWell(
                      onTap: () {
                        _searchCtrl.clear();
                        setState(() => _query = '');
                      },
                      child: Icon(Icons.cancel, size: 13, color: chrome.quiet),
                    ),
                ],
              ),
            ),
          ),

          // Tree list of open servers and sessions
          Expanded(
            child: groups.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 20,
                    ),
                    child: Column(
                      children: [
                        Text(
                          _query.isEmpty
                              ? c.tr('No open sessions')
                              : c.tr('No matching sessions'),
                          style: TextStyle(color: chrome.quiet, fontSize: 12),
                        ),
                        if (_query.isEmpty) ...[
                          const SizedBox(height: 12),
                          if (LocalPtyService.isSupported)
                            TextButton(
                              onPressed: () => widget.onNewLocalTerminal(null),
                              child: Text(
                                c.tr('New Local Terminal'),
                                style: TextStyle(
                                  color: chrome.accent,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          TextButton(
                            onPressed: widget.onOpenServerPicker,
                            child: Text(
                              c.tr('Select Server'),
                              style: TextStyle(
                                color: chrome.accent,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(9, 0, 9, 12),
                    itemCount: groups.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, idx) => _ServerTreeSection(
                      controller: c,
                      group: groups[idx],
                      searching: _query.isNotEmpty,
                      onClearSearch: () {
                        if (_query.isNotEmpty) {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        }
                      },
                    ),
                  ),
          ),

          Divider(height: 1, color: chrome.line),

          // Bottom Relay brand + quick actions bar
          SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.asset(
                      'assets/icon/relay_icon.png',
                      width: 26,
                      height: 26,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.terminal_rounded,
                        size: 22,
                        color: chrome.accent,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Relay',
                    style: TextStyle(
                      color: chrome.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  if (LocalPtyService.isSupported)
                    PopupMenuButton<LocalShellKind>(
                      tooltip: '${c.tr('New Local Terminal')} (Ctrl+Alt+T)',
                      icon: Icon(
                        Icons.terminal_rounded,
                        size: 18,
                        color: chrome.ink,
                      ),
                      onSelected: (kind) => widget.onNewLocalTerminal(kind),
                      itemBuilder: (_) => LocalPtyService.availableShells()
                          .map(
                            (k) => PopupMenuItem(
                              value: k,
                              child: Text('New ${k.label}'),
                            ),
                          )
                          .toList(),
                    ),
                  _toolIcon(
                    icon: Icons.dns_outlined,
                    tooltip: '${c.tr('Select Server')} (Ctrl+Shift+K)',
                    color: chrome.ink,
                    onTap: widget.onOpenServerPicker,
                  ),
                  _toolIcon(
                    icon: Icons.settings_outlined,
                    tooltip: '${c.tr('Settings')} (Ctrl+,)',
                    color: chrome.ink,
                    onTap: widget.onOpenSettings,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolIcon({
    required IconData icon,
    required String tooltip,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: SizedBox(
          width: 30,
          height: 30,
          child: Icon(icon, size: 17, color: color),
        ),
      ),
    );
  }
}

class _ServerTreeSection extends StatelessWidget {
  const _ServerTreeSection({
    required this.controller,
    required this.group,
    required this.searching,
    required this.onClearSearch,
  });

  final WorkspaceController controller;
  final OpenServerGroup group;
  final bool searching;
  final VoidCallback onClearSearch;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final chrome = c.theme.chrome;
    final folded = !searching && c.foldedServers.contains(group.id);
    final expanded = searching || c.expandedServerSessions.contains(group.id);
    final serverName = group.isLocal ? c.tr('Local Terminal') : group.host.name;
    final chosen = c.selectedHost?.id == group.id && c.activeConsole == null;
    final count = group.sessions.length;
    final visibleSessions = group.visible(expanded: expanded);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 28,
          decoration: BoxDecoration(
            color: chosen ? chrome.selection : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              InkWell(
                onTap: searching ? null : () => c.toggleServerFolded(group.id),
                borderRadius: BorderRadius.circular(5),
                child: SizedBox(
                  width: 18,
                  height: 28,
                  child: Icon(
                    folded
                        ? Icons.chevron_right_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 14,
                    color: chosen ? chrome.accent : chrome.quiet,
                  ),
                ),
              ),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    onClearSearch();
                    if (folded) c.toggleServerFolded(group.id);
                    if (group.isLocal && group.sessions.isNotEmpty) {
                      c.activateConsole(group.sessions.first);
                    } else {
                      c.selectHost(group.host);
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Row(
                      children: [
                        Icon(
                          group.isLocal
                              ? Icons.laptop_windows_rounded
                              : Icons.dns_outlined,
                          size: 13,
                          color: chosen
                              ? chrome.accent
                              : chrome.ink.withValues(alpha: 0.74),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            serverName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: chosen
                                  ? chrome.accent
                                  : chrome.ink.withValues(alpha: 0.85),
                            ),
                          ),
                        ),
                        if (folded && group.hasUnreadAfter(0))
                          Padding(
                            padding: const EdgeInsets.only(right: 5),
                            child: SessionActivityBadge(
                              activity: SessionActivity.unread,
                              chrome: chrome,
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: chrome.ink.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            '$count',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              color: chrome.quiet,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!folded)
          Stack(
            children: [
              // 1pt vertical connector line (macOS Relay signature)
              Positioned(
                left: 16,
                top: 3,
                bottom: 3,
                child: Container(
                  width: 1,
                  color: chrome.ink.withValues(alpha: 0.11),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 24, top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final session in visibleSessions)
                      _DesktopSessionRow(
                        controller: c,
                        console: session,
                        onClearSearch: onClearSearch,
                      ),
                    if (count > OpenServerGroup.collapseLimit && !searching)
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => c.toggleServerExpanded(group.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                expanded
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 12,
                                color: chrome.quiet,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                expanded
                                    ? c.tr('Show Less')
                                    : c.tr(
                                        'Show {0} more',
                                        [count - OpenServerGroup.collapseLimit],
                                      ),
                                style: TextStyle(
                                  fontSize: 10,
                                  color: chrome.quiet,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _DesktopSessionRow extends StatefulWidget {
  const _DesktopSessionRow({
    required this.controller,
    required this.console,
    required this.onClearSearch,
  });

  final WorkspaceController controller;
  final ConsoleSession console;
  final VoidCallback onClearSearch;

  @override
  State<_DesktopSessionRow> createState() => _DesktopSessionRowState();
}

class _DesktopSessionRowState extends State<_DesktopSessionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.console,
      builder: (context, _) {
        final c = widget.controller;
        final session = widget.console;
        final chrome = c.theme.chrome;
        final active = c.activeConsole?.id == session.id;
        final idle = SessionIdle.compact(
          DateTime.now().difference(session.lastAction),
          c.tr,
        );
        final statusText = session.ended
            ? (session.isLocal
                ? c.tr('Finished')
                : session.retryPending
                    ? c.tr('Waiting to reconnect')
                    : c.tr('Disconnected'))
            : null;

        return MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // 2pt active indicator bar aligned to the 1pt tree connector
              if (active)
                Positioned(
                  left: -8.5,
                  top: 5,
                  bottom: 5,
                  child: Container(
                    width: 2,
                    decoration: BoxDecoration(
                      color: chrome.accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              InkWell(
                borderRadius: BorderRadius.circular(7),
                onTap: () {
                  widget.onClearSearch();
                  c.activateConsole(session);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: active
                        ? chrome.selection
                        : (_hovered
                            ? chrome.ink.withValues(alpha: 0.045)
                            : Colors.transparent),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              session.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: chrome.ink,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          SessionActivityBadge(
                            activity: session.activity,
                            chrome: chrome,
                            question: session.question,
                            ended: session.ended,
                          ),
                          const SizedBox(width: 5),
                          SizedBox(
                            width: 30,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: _hovered
                                  ? InkWell(
                                      borderRadius: BorderRadius.circular(4),
                                      onTap: () => c.closeConsole(session),
                                      child: Padding(
                                        padding: const EdgeInsets.all(2),
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 13,
                                          color: chrome.quiet,
                                        ),
                                      ),
                                    )
                                  : Text(
                                      idle,
                                      maxLines: 1,
                                      overflow: TextOverflow.fade,
                                      softWrap: false,
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: chrome.quiet
                                            .withValues(alpha: 0.75),
                                        fontFamily: 'monospace',
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                      if (statusText != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            statusText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10,
                              color: chrome.quiet.withValues(alpha: 0.75),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
