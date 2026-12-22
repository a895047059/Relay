import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models/host.dart';
import '../../core/models/session.dart';
import '../../core/state/workspace_controller.dart';
import '../shared/new_session_dialog.dart';

/// Server overview & session card grid matching macOS Relay 1.8.7 `Overview.swift` + `Cards.swift`
/// (with pagination clamping and Card/List toggle).
class DesktopOverview extends StatefulWidget {
  const DesktopOverview({
    super.key,
    required this.controller,
    required this.host,
    required this.onOpenFiles,
  });

  final WorkspaceController controller;
  final RelayHost host;
  final VoidCallback onOpenFiles;

  static int clampedPage(int page, int pages) =>
      math.max(0, math.min(page, math.max(1, pages) - 1));

  static int stepPage(int page, int delta, int pages) =>
      clampedPage(clampedPage(page, pages) + delta, pages);

  @override
  State<DesktopOverview> createState() => _DesktopOverviewState();
}

class _DesktopOverviewState extends State<DesktopOverview> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final host = widget.host;
    final chrome = c.theme.chrome;
    final inv = c.inventories[host.id];
    final entries = inv?.entries ?? const <RemoteSession>[];
    final pages = math.max(1, (entries.length + 11) ~/ 12);
    final currentPage = DesktopOverview.clampedPage(_page, pages);
    if (currentPage != _page) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _page = currentPage);
      });
    }
    final shown = entries.skip(currentPage * 12).take(12).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 42),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1350),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Server header
              Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: chrome.accent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Icon(Icons.dns_rounded, color: chrome.accent, size: 28),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          host.name,
                          style: TextStyle(
                            color: chrome.ink,
                            fontSize: 24,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            SelectableText(
                              host.endpoint,
                              style: TextStyle(
                                color: chrome.quiet,
                                fontSize: 12,
                                fontFamily: 'monospace',
                              ),
                            ),
                            if (inv != null && inv.platform.isNotEmpty) ...[
                              const SizedBox(width: 10),
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: chrome.jade,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                inv.platform.startsWith('macos')
                                    ? 'macOS'
                                    : inv.platform.startsWith('linux')
                                        ? 'Linux'
                                        : inv.platform,
                                style: TextStyle(color: chrome.quiet, fontSize: 12),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              // Primary actions
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (inv != null)
                    FilledButton.icon(
                      onPressed: c.busy
                          ? null
                          : () => showNewSessionDialog(
                                context: context,
                                controller: c,
                                host: host,
                              ),
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: Text(c.tr('New Session')),
                    )
                  else
                    FilledButton.icon(
                      onPressed: c.busy ? null : () => c.refreshHost(host),
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: Text(c.tr('Load Sessions')),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => c.openDirectSsh(host),
                    icon: const Icon(Icons.terminal_rounded, size: 16),
                    label: Text(c.tr('Connect Directly')),
                  ),
                  OutlinedButton.icon(
                    onPressed: widget.onOpenFiles,
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: Text(c.tr('Files')),
                  ),
                  if (inv != null)
                    IconButton(
                      tooltip: c.tr('Refresh'),
                      onPressed: c.busy ? null : () => c.refreshHost(host),
                      icon: c.busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(Icons.refresh_rounded, color: chrome.quiet),
                    ),
                ],
              ),

              // Section bar
              const SizedBox(height: 28),
              Row(
                children: [
                  Text(
                    c.tr('Remote Sessions'),
                    style: TextStyle(
                      color: chrome.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (inv != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${entries.length}',
                      style: TextStyle(color: chrome.quiet, fontSize: 13),
                    ),
                  ],
                  const Spacer(),
                  if (pages > 1) ...[
                    IconButton(
                      tooltip: c.tr('Previous Page'),
                      onPressed: currentPage == 0
                          ? null
                          : () => setState(
                                () => _page =
                                    DesktopOverview.stepPage(_page, -1, pages),
                              ),
                      icon: const Icon(Icons.chevron_left_rounded, size: 20),
                    ),
                    Text(
                      '${currentPage + 1} / $pages',
                      style: TextStyle(
                        color: chrome.quiet,
                        fontSize: 12,
                        fontFamily: 'monospace',
                      ),
                    ),
                    IconButton(
                      tooltip: c.tr('Next Page'),
                      onPressed: currentPage + 1 >= pages
                          ? null
                          : () => setState(
                                () => _page =
                                    DesktopOverview.stepPage(_page, 1, pages),
                              ),
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                    ),
                  ],
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.grid_view_rounded, size: 16),
                      ),
                      ButtonSegment(
                        value: false,
                        icon: Icon(Icons.view_list_rounded, size: 16),
                      ),
                    ],
                    selected: {c.cardView},
                    onSelectionChanged: (s) => c.setCardView(s.first),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Cards or list
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text(
                    c.busy
                        ? c.tr('Loading sessions…')
                        : c.problem.isNotEmpty
                            ? c.problem
                            : inv == null
                                ? c.tr(
                                    'Load sessions or sign in to the server directly.',
                                  )
                                : c.tr(
                                    'No persistent sessions yet. Create one to resume work after closing the window.',
                                  ),
                    style: TextStyle(color: chrome.quiet, fontSize: 13),
                  ),
                )
              else if (c.cardView)
                LayoutBuilder(
                  builder: (_, constraints) {
                    final cols = math.max(1, constraints.maxWidth ~/ 330);
                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        crossAxisSpacing: 16,
                        mainAxisSpacing: 16,
                        mainAxisExtent: 156,
                      ),
                      itemCount: shown.length,
                      itemBuilder: (_, idx) => _SessionOverviewCard(
                        controller: c,
                        host: host,
                        entry: shown[idx],
                      ),
                    );
                  },
                )
              else
                Column(
                  children: shown
                      .map(
                        (e) => Column(
                          children: [
                            _SessionOverviewListTile(
                              controller: c,
                              host: host,
                              entry: e,
                            ),
                            Divider(height: 1, color: chrome.line),
                          ],
                        ),
                      )
                      .toList(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SessionOverviewCard extends StatefulWidget {
  const _SessionOverviewCard({
    required this.controller,
    required this.host,
    required this.entry,
  });

  final WorkspaceController controller;
  final RelayHost host;
  final RemoteSession entry;

  @override
  State<_SessionOverviewCard> createState() => _SessionOverviewCardState();
}

class _SessionOverviewCardState extends State<_SessionOverviewCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chrome = c.theme.chrome;
    final entry = widget.entry;
    final opened = c.consoles.any(
      (s) =>
          s.host.sameDestination(widget.host) &&
          s.session.id == entry.id &&
          !s.ended,
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => c.openSession(widget.host, entry),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: chrome.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered
                  ? chrome.accent.withValues(alpha: 0.65)
                  : chrome.line,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.terminal_rounded, size: 15, color: chrome.quiet),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      entry.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: chrome.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_horiz_rounded,
                        size: 16, color: chrome.quiet),
                    onSelected: (v) async {
                      if (v == 'open') {
                        c.openSession(widget.host, entry);
                      } else if (v == 'delete') {
                        final err = await c.terminateRemoteSession(
                          widget.host,
                          entry,
                        );
                        if (err != null && context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(err)));
                        }
                      }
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
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.theme.background,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '\$ ${entry.kind.rawValue.toLowerCase()} attach ${entry.name}\n'
                    '${entry.instance.isNotEmpty ? "instance ${entry.instance}" : "ready"}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.theme.foreground.withValues(alpha: 0.8),
                      fontFamily: 'monospace',
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: chrome.quiet, fontSize: 11),
                    ),
                  ),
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
                    style: TextStyle(color: chrome.quiet, fontSize: 11),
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

class _SessionOverviewListTile extends StatelessWidget {
  const _SessionOverviewListTile({
    required this.controller,
    required this.host,
    required this.entry,
  });

  final WorkspaceController controller;
  final RelayHost host;
  final RemoteSession entry;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final chrome = c.theme.chrome;
    final opened = c.consoles.any(
      (s) => s.host.sameDestination(host) && s.session.id == entry.id && !s.ended,
    );
    return ListTile(
      onTap: () => c.openSession(host, entry),
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: chrome.sidebar,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(Icons.terminal_rounded, size: 17, color: chrome.ink),
      ),
      title: Text(
        entry.displayName,
        style: TextStyle(color: chrome.ink, fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        entry.detail,
        style: TextStyle(color: chrome.quiet, fontSize: 12),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            opened
                ? c.tr('Open here')
                : entry.connected
                    ? c.tr('Attached')
                    : c.tr('Detached'),
            style: TextStyle(color: chrome.quiet, fontSize: 12),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            onPressed: () => c.openSession(host, entry),
            child: Text(opened ? c.tr('Switch') : c.tr('Open')),
          ),
        ],
      ),
    );
  }
}
