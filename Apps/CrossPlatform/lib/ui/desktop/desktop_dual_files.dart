import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/models/host.dart';
import '../../core/models/session.dart';
import '../../core/state/workspace_controller.dart';
import '../shared/file_preview_sheet.dart';

/// Dual-pane Local ↔ Remote file transfer & preview panel matching macOS Relay 1.8.7 `FileWindow`.
class DesktopDualFilesPane extends StatefulWidget {
  const DesktopDualFilesPane({
    super.key,
    required this.controller,
    required this.host,
    this.session,
    required this.onClose,
  });

  final WorkspaceController controller;
  final RelayHost host;
  final RemoteSession? session;
  final VoidCallback onClose;

  @override
  State<DesktopDualFilesPane> createState() => _DesktopDualFilesPaneState();
}

class _DesktopDualFilesPaneState extends State<DesktopDualFilesPane> {
  late String _localDir;
  List<FileSystemEntity> _localEntries = [];
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _localDir = HostReader.defaultHomeDirectory();
    if (_localDir.isEmpty || !Directory(_localDir).existsSync()) {
      _localDir = Directory.current.path;
    }
    _refreshLocal();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller.browseRemoteFiles(
        host: widget.host,
        session: widget.session,
        path: '.',
      );
    });
  }

  void _refreshLocal() {
    try {
      final dir = Directory(_localDir);
      final items = dir.listSync()
        ..sort((a, b) {
          final aDir = a is Directory ? 0 : 1;
          final bDir = b is Directory ? 0 : 1;
          if (aDir != bDir) return aDir.compareTo(bDir);
          return p.basename(a.path).toLowerCase().compareTo(
                p.basename(b.path).toLowerCase(),
              );
        });
      setState(() => _localEntries = items);
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    }
  }

  Future<void> _uploadLocalFile(File file) async {
    final c = widget.controller;
    setState(() => _statusMessage = 'Uploading ${p.basename(file.path)}…');
    try {
      final remote = widget.host.isDemo
          ? '/home/deploy/.local/share/relay/uploads/${p.basename(file.path)}'
          : await c.sshEngine.uploadFile(widget.host, file);
      if (!mounted) return;
      setState(() => _statusMessage = 'Uploaded → $remote');
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = e.toString());
    }
  }

  Future<void> _downloadRemote(String remotePath) async {
    final c = widget.controller;
    setState(() => _statusMessage = 'Downloading ${p.posix.basename(remotePath)}…');
    try {
      final saved = await c.downloadRemotePath(
        widget.host,
        remotePath,
        session: widget.session,
        destination: Directory(_localDir),
      );
      _refreshLocal();
      if (!mounted) return;
      setState(() => _statusMessage = 'Saved → ${saved.path}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chrome = c.theme.chrome;
    final listing = c.currentListing;

    return Container(
      key: const Key('desktop_dual_files'),
      decoration: BoxDecoration(
        color: chrome.surface,
        border: Border(top: BorderSide(color: chrome.line)),
      ),
      child: Column(
        children: [
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            color: chrome.sidebar,
            child: Row(
              children: [
                Icon(Icons.swap_horiz_rounded, size: 16, color: chrome.accent),
                const SizedBox(width: 8),
                Text(
                  'Local ↔ ${widget.host.name}',
                  style: TextStyle(
                    color: chrome.ink,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _statusMessage!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: chrome.jade, fontSize: 11),
                    ),
                  ),
                ] else
                  const Spacer(),
                IconButton(
                  icon: Icon(Icons.close_rounded, size: 16, color: chrome.quiet),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          Expanded(
            child: Row(
              children: [
                // Left pane: Local Files
                Expanded(
                  child: Column(
                    children: [
                      _paneHeader(
                        chrome: chrome,
                        title: 'Local: $_localDir',
                        onUp: () {
                          final parent = p.dirname(_localDir);
                          if (parent != _localDir) {
                            _localDir = parent;
                            _refreshLocal();
                          }
                        },
                        onRefresh: _refreshLocal,
                      ),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _localEntries.length,
                          itemBuilder: (_, idx) {
                            final entity = _localEntries[idx];
                            final isDir = entity is Directory;
                            final name = p.basename(entity.path);
                            return ListTile(
                              dense: true,
                              leading: Icon(
                                isDir
                                    ? Icons.folder_rounded
                                    : Icons.insert_drive_file_outlined,
                                size: 16,
                                color: isDir ? chrome.accent : chrome.quiet,
                              ),
                              title: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: chrome.ink, fontSize: 12),
                              ),
                              trailing: isDir
                                  ? null
                                  : IconButton(
                                      tooltip: 'Upload to server',
                                      icon: Icon(Icons.arrow_forward_rounded,
                                          size: 15, color: chrome.accent),
                                      onPressed: () =>
                                          _uploadLocalFile(File(entity.path)),
                                    ),
                              onTap: isDir
                                  ? () {
                                      _localDir = entity.path;
                                      _refreshLocal();
                                    }
                                  : null,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                VerticalDivider(width: 1, color: chrome.line),
                // Right pane: Remote Files
                Expanded(
                  child: Column(
                    children: [
                      _paneHeader(
                        chrome: chrome,
                        title: 'Remote: ${listing?.path ?? c.currentFilePath}',
                        onUp: () {
                          final cur = listing?.path ?? '/';
                          if (cur != '/') {
                            c.browseRemoteFiles(
                              host: widget.host,
                              session: widget.session,
                              path: p.posix.dirname(cur),
                            );
                          }
                        },
                        onRefresh: () => c.browseRemoteFiles(
                          host: widget.host,
                          session: widget.session,
                          path: listing?.path ?? '.',
                        ),
                      ),
                      Expanded(
                        child: c.loadingFiles
                            ? const Center(child: CircularProgressIndicator())
                            : listing == null
                                ? Center(
                                    child: Text(
                                      c.fileError ?? c.tr('Loading…'),
                                      style: TextStyle(color: chrome.quiet),
                                    ),
                                  )
                                : ListView.builder(
                                    itemCount: listing.entries.length,
                                    itemBuilder: (_, idx) {
                                      final item = listing.entries[idx];
                                      final fullPath = p.posix
                                          .join(listing.path, item.name);
                                      return ListTile(
                                        dense: true,
                                        leading: Icon(
                                          item.isFolder
                                              ? Icons.folder_rounded
                                              : Icons.description_outlined,
                                          size: 16,
                                          color: item.isFolder
                                              ? chrome.accent
                                              : chrome.quiet,
                                        ),
                                        title: Text(
                                          item.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: chrome.ink,
                                            fontSize: 12,
                                          ),
                                        ),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (!item.isFolder)
                                              IconButton(
                                                tooltip: c.tr('Preview'),
                                                icon: Icon(
                                                  Icons.visibility_outlined,
                                                  size: 15,
                                                  color: chrome.quiet,
                                                ),
                                                onPressed: () =>
                                                    showRemoteFilePreview(
                                                  context: context,
                                                  controller: c,
                                                  host: widget.host,
                                                  remotePath: fullPath,
                                                  session: widget.session,
                                                  asBottomSheet: false,
                                                ),
                                              ),
                                            IconButton(
                                              tooltip: item.isFolder
                                                  ? 'Download ZIP'
                                                  : c.tr('Download'),
                                              icon: Icon(
                                                Icons.arrow_back_rounded,
                                                size: 15,
                                                color: chrome.jade,
                                              ),
                                              onPressed: () =>
                                                  _downloadRemote(fullPath),
                                            ),
                                          ],
                                        ),
                                        onTap: () {
                                          if (item.isFolder) {
                                            c.browseRemoteFiles(
                                              host: widget.host,
                                              session: widget.session,
                                              path: fullPath,
                                            );
                                          } else {
                                            showRemoteFilePreview(
                                              context: context,
                                              controller: c,
                                              host: widget.host,
                                              remotePath: fullPath,
                                              session: widget.session,
                                              asBottomSheet: false,
                                            );
                                          }
                                        },
                                      );
                                    },
                                  ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _paneHeader({
    required dynamic chrome,
    required String title,
    required VoidCallback onUp,
    required VoidCallback onRefresh,
  }) {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: chrome.card,
        border: Border(bottom: BorderSide(color: chrome.line)),
      ),
      child: Row(
        children: [
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            icon: Icon(Icons.arrow_upward_rounded, size: 14, color: chrome.ink),
            onPressed: onUp,
          ),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: chrome.quiet,
                fontSize: 11,
                fontFamily: 'monospace',
              ),
            ),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            icon: Icon(Icons.refresh_rounded, size: 14, color: chrome.quiet),
            onPressed: onRefresh,
          ),
        ],
      ),
    );
  }
}
