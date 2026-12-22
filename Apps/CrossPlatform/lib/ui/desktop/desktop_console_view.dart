import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/state/workspace_controller.dart';
import '../shared/file_preview_sheet.dart';
import '../shared/terminal_surface.dart';

/// Desktop terminal view matching macOS Relay 1.8.7 `ConsoleScreen`.
class DesktopConsoleView extends StatelessWidget {
  const DesktopConsoleView({
    super.key,
    required this.controller,
    required this.console,
    required this.onToggleDualFiles,
    required this.dualFilesVisible,
  });

  final WorkspaceController controller;
  final ConsoleSession console;
  final VoidCallback onToggleDualFiles;
  final bool dualFilesVisible;

  Future<void> _uploadFile(BuildContext context) async {
    final picked = await FilePicker.platform.pickFiles();
    final path = picked?.files.single.path;
    if (path == null) return;
    try {
      final result = await controller.uploadToActiveConsole(File(path));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Uploaded: $result')));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: console,
      builder: (context, _) {
        final c = controller;
        final chrome = c.theme.chrome;
        final statusColor = console.ended
            ? Colors.grey
            : console.connected
                ? chrome.jade
                : Colors.orange;

        return Column(
          children: [
            // 44px desktop console header bar
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: chrome.surface.withValues(alpha: c.windowOpacity),
                border: Border(bottom: BorderSide(color: chrome.line)),
              ),
              child: Row(
                children: [
                  if (!c.sidebarVisible) ...[
                    IconButton(
                      tooltip: c.tr('Show Sidebar'),
                      icon: Icon(Icons.view_sidebar_outlined,
                          size: 18, color: chrome.ink),
                      onPressed: c.toggleSidebar,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            console.isLocal
                                ? '${c.tr('Local Terminal')} · ${console.displayName}'
                                : '${console.host.name} · ${console.displayName} (${console.session.kind.rawValue})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: chrome.ink,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (console.info.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              console.info,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  TextStyle(color: chrome.quiet, fontSize: 11),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (console.ended)
                    FilledButton(
                      onPressed: () => c.reconnectConsole(console),
                      child: Text(
                        console.isLocal ? c.tr('Reopen') : c.tr('Reconnect'),
                      ),
                    )
                  else ...[
                    Tooltip(
                      message: '${c.tr('View Question')} (Alt+↑)',
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: const Size(0, 28),
                        ),
                        onPressed: console.sendAltUp,
                        icon: Icon(
                          console.question
                              ? Icons.help_rounded
                              : Icons.help_outline_rounded,
                          size: 14,
                          color: console.question ? chrome.accent : chrome.quiet,
                        ),
                        label: Text(
                          console.question
                              ? c.tr('Awaiting reply')
                              : c.tr('View Question'),
                          style: TextStyle(fontSize: 12, color: chrome.ink),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: c.tr('Files'),
                      icon: Icon(
                        dualFilesVisible
                            ? Icons.folder_rounded
                            : Icons.folder_outlined,
                        size: 18,
                        color: dualFilesVisible ? chrome.accent : chrome.ink,
                      ),
                      onPressed: onToggleDualFiles,
                    ),
                    IconButton(
                      tooltip: '${c.tr('Upload')} (Ctrl+Shift+U)',
                      icon: Icon(Icons.upload_file_outlined,
                          size: 18, color: chrome.ink),
                      onPressed: console.sending ? null : () => _uploadFile(context),
                    ),
                    IconButton(
                      tooltip: c.tr('Decrease Text Size'),
                      icon: Icon(Icons.zoom_out_rounded,
                          size: 18, color: chrome.ink),
                      onPressed: () => c.zoomFont(-1),
                    ),
                    IconButton(
                      tooltip: c.tr('Increase Text Size'),
                      icon: Icon(Icons.zoom_in_rounded,
                          size: 18, color: chrome.ink),
                      onPressed: () => c.zoomFont(1),
                    ),
                  ],
                  IconButton(
                    tooltip: console.isLocal
                        ? c.tr('Close Local Terminal')
                        : c.tr('Disconnect'),
                    icon: Icon(Icons.close_rounded, size: 18, color: chrome.quiet),
                    onPressed: () => c.closeConsole(console),
                  ),
                ],
              ),
            ),

            // Rounded terminal surface panel
            Expanded(
              child: Container(
                color: chrome.surface.withValues(alpha: c.windowOpacity),
                padding: const EdgeInsets.fromLTRB(9, 8, 9, 9),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: chrome.line),
                    ),
                    child: RelayTerminalSurface(
                      controller: c,
                      console: console,
                      autofocus: true,
                      onTapFilePath: (path) {
                        if (console.isLocal) return;
                        showRemoteFilePreview(
                          context: context,
                          controller: c,
                          host: console.host,
                          remotePath: path,
                          session: console.session,
                          asBottomSheet: false,
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
