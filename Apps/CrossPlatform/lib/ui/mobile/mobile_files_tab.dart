import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/state/workspace_controller.dart';
import '../shared/file_preview_sheet.dart';

class MobileFilesTab extends StatefulWidget {
  const MobileFilesTab({super.key, required this.controller});
  final WorkspaceController controller;

  @override
  State<MobileFilesTab> createState() => _MobileFilesTabState();
}

class _MobileFilesTabState extends State<MobileFilesTab> {
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _uploadFile() async {
    final c = widget.controller;
    final host = c.selectedHost;
    if (host == null) return;
    final picked = await FilePicker.platform.pickFiles();
    final path = picked?.files.single.path;
    if (path == null) return;
    try {
      final remote = host.isDemo
          ? '/home/deploy/.local/share/relay/uploads/${p.basename(path)}'
          : await c.sshEngine.uploadFile(host, File(path));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Uploaded: $remote')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chrome = c.theme.chrome;
    final host = c.selectedHost;
    final listing = c.currentListing;

    return Scaffold(
      backgroundColor: chrome.surface,
      appBar: AppBar(
        title: Text(c.tr('Files')),
        actions: [
          if (host != null) ...[
            IconButton(
              tooltip: c.tr('Upload'),
              icon: const Icon(Icons.upload_rounded),
              onPressed: _uploadFile,
            ),
            IconButton(
              tooltip: c.tr('Refresh'),
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => c.browseRemoteFiles(
                host: host,
                path: c.currentFilePath,
                filter: _searchCtrl.text.trim(),
              ),
            ),
          ],
        ],
      ),
      body: host == null
          ? Center(
              child: Text(
                c.tr('Select Server'),
                style: TextStyle(color: chrome.quiet),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: Row(
                    children: [
                      if (listing != null && listing.path != '/')
                        IconButton(
                          tooltip: 'Up',
                          icon: Icon(Icons.arrow_upward_rounded,
                              size: 18, color: chrome.ink),
                          onPressed: () => c.browseRemoteFiles(
                            host: host,
                            path: p.posix.dirname(listing.path),
                          ),
                        ),
                      Expanded(
                        child: Text(
                          listing?.path ?? c.currentFilePath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: chrome.quiet,
                            fontSize: 12,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      hintText: c.tr('Search'),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onSubmitted: (q) => c.browseRemoteFiles(
                      host: host,
                      path: c.currentFilePath,
                      filter: q.trim(),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: c.loadingFiles
                      ? const Center(child: CircularProgressIndicator())
                      : c.fileError != null
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(
                                  c.fileError!,
                                  style: TextStyle(color: chrome.quiet),
                                ),
                              ),
                            )
                          : listing == null
                              ? Center(
                                  child: FilledButton(
                                    onPressed: () =>
                                        c.browseRemoteFiles(host: host),
                                    child: Text(c.tr('Open')),
                                  ),
                                )
                              : ListView.separated(
                                  itemCount: listing.entries.length,
                                  separatorBuilder: (_, _) =>
                                      Divider(height: 1, color: chrome.line),
                                  itemBuilder: (context, i) {
                                    final item = listing.entries[i];
                                    final fullPath = p.posix
                                        .join(listing.path, item.name);
                                    return ListTile(
                                      leading: Icon(
                                        item.isFolder
                                            ? Icons.folder_rounded
                                            : Icons.insert_drive_file_outlined,
                                        color: item.isFolder
                                            ? chrome.accent
                                            : chrome.quiet,
                                      ),
                                      title: Text(
                                        item.name,
                                        style: TextStyle(
                                          color: chrome.ink,
                                          fontSize: 14,
                                        ),
                                      ),
                                      subtitle: Text(
                                        item.isFolder
                                            ? 'Folder'
                                            : _formatSize(item.size),
                                        style: TextStyle(
                                          color: chrome.quiet,
                                          fontSize: 11,
                                        ),
                                      ),
                                      trailing: IconButton(
                                        tooltip: c.tr('Download'),
                                        icon: Icon(
                                          Icons.download_rounded,
                                          size: 18,
                                          color: chrome.quiet,
                                        ),
                                        onPressed: () async {
                                          try {
                                            final saved =
                                                await c.downloadRemotePath(
                                              host,
                                              fullPath,
                                            );
                                            if (!context.mounted) return;
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  'Saved: ${saved.path}',
                                                ),
                                              ),
                                            );
                                          } catch (e) {
                                            if (!context.mounted) return;
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(e.toString()),
                                              ),
                                            );
                                          }
                                        },
                                      ),
                                      onTap: () {
                                        if (item.isFolder) {
                                          c.browseRemoteFiles(
                                            host: host,
                                            path: fullPath,
                                          );
                                        } else {
                                          showRemoteFilePreview(
                                            context: context,
                                            controller: c,
                                            host: host,
                                            remotePath: fullPath,
                                            asBottomSheet: true,
                                          );
                                        }
                                      },
                                    );
                                  },
                                ),
                ),
              ],
            ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
