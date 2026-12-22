import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models/host.dart';
import '../../core/models/remote_file.dart';
import '../../core/models/session.dart';
import '../../core/state/workspace_controller.dart';

Future<void> showRemoteFilePreview({
  required BuildContext context,
  required WorkspaceController controller,
  required RelayHost host,
  required String remotePath,
  RemoteSession? session,
  bool asBottomSheet = true,
}) async {
  final widget = _RemoteFilePreviewContent(
    controller: controller,
    host: host,
    remotePath: remotePath,
    session: session,
  );
  if (asBottomSheet) {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: controller.theme.chrome.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => FractionallySizedBox(heightFactor: 0.88, child: widget),
    );
  } else {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: controller.theme.chrome.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820, maxHeight: 680),
          child: widget,
        ),
      ),
    );
  }
}

class _RemoteFilePreviewContent extends StatefulWidget {
  const _RemoteFilePreviewContent({
    required this.controller,
    required this.host,
    required this.remotePath,
    this.session,
  });

  final WorkspaceController controller;
  final RelayHost host;
  final String remotePath;
  final RemoteSession? session;

  @override
  State<_RemoteFilePreviewContent> createState() =>
      _RemoteFilePreviewContentState();
}

class _RemoteFilePreviewContentState extends State<_RemoteFilePreviewContent> {
  RemotePreviewPayload? _payload;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  String? _savedNotice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.controller.loadRemotePreview(
        widget.host,
        widget.remotePath,
        session: widget.session,
      );
      if (!mounted) return;
      setState(() {
        _payload = result;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<File?> _saveLocal({bool shareAfter = false}) async {
    setState(() {
      _saving = true;
      _savedNotice = null;
    });
    try {
      final saved = await widget.controller.downloadRemotePath(
        widget.host,
        widget.remotePath,
        session: widget.session,
      );
      if (shareAfter) {
        await Share.shareXFiles([XFile(saved.path)]);
      }
      if (!mounted) return saved;
      setState(() {
        _saving = false;
        _savedNotice = saved.path;
      });
      return saved;
    } catch (e) {
      if (!mounted) return null;
      setState(() {
        _saving = false;
        _savedNotice = e.toString();
      });
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chrome = c.theme.chrome;
    final fileName = widget.remotePath.split('/').last;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
          child: Row(
            children: [
              Icon(Icons.description_outlined, color: chrome.accent, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: chrome.ink,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      widget.remotePath,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: chrome.quiet,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              if (_payload?.text != null)
                IconButton(
                  tooltip: c.tr('Copy'),
                  icon: Icon(Icons.copy_rounded, size: 18, color: chrome.ink),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _payload!.text!));
                    setState(() => _savedNotice = c.tr('Copied'));
                  },
                ),
              IconButton(
                tooltip: c.tr('Download'),
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(Icons.download_rounded, size: 19, color: chrome.ink),
                onPressed: _saving ? null : () => _saveLocal(),
              ),
              if (Platform.isAndroid || Platform.isIOS)
                IconButton(
                  tooltip: c.tr('Share'),
                  icon: Icon(Icons.share_rounded, size: 18, color: chrome.ink),
                  onPressed:
                      _saving ? null : () => _saveLocal(shareAfter: true),
                ),
              IconButton(
                tooltip: c.tr('Close'),
                icon: Icon(Icons.close_rounded, size: 20, color: chrome.quiet),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        if (_payload != null &&
            (_payload!.kind == PreviewKind.html ||
                _payload!.kind == PreviewKind.svg))
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            color: chrome.accent.withValues(alpha: 0.1),
            child: Row(
              children: [
                Icon(Icons.shield_outlined, size: 14, color: chrome.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    c.tr('Static preview · Scripts and external resources blocked'),
                    style: TextStyle(fontSize: 12, color: chrome.accent),
                  ),
                ),
              ],
            ),
          ),
        if (_savedNotice != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            color: chrome.jade.withValues(alpha: 0.12),
            child: Text(
              _savedNotice!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: chrome.jade),
            ),
          ),
        Divider(height: 1, color: chrome.line),
        Expanded(child: _buildBody(c)),
      ],
    );
  }

  Widget _buildBody(WorkspaceController c) {
    final chrome = c.theme.chrome;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.insert_drive_file_outlined,
                  size: 40, color: chrome.quiet),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: chrome.ink, fontSize: 14),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _saving ? null : () => _saveLocal(),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(c.tr('Download')),
              ),
            ],
          ),
        ),
      );
    }
    final payload = _payload!;
    if (payload.kind == PreviewKind.image) {
      if (!PreviewKind.isImageWithinPixelLimit(payload.bytes)) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.broken_image_outlined,
                    size: 40, color: chrome.quiet),
                const SizedBox(height: 12),
                Text(
                  'Image exceeds 64 million pixel preview limit. Download to view safely.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: chrome.ink, fontSize: 14),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _saving ? null : () => _saveLocal(),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(c.tr('Download')),
                ),
              ],
            ),
          ),
        );
      }
      return ColoredBox(
        color: c.theme.background,
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 5.0,
          child: Center(
            child: Image.memory(
              payload.bytes,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Text(
                c.tr('Cannot preview this file.'),
                style: TextStyle(color: chrome.quiet),
              ),
            ),
          ),
        ),
      );
    }
    if (payload.text != null) {
      return ColoredBox(
        color: c.theme.background,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(
            payload.text!,
            style: TextStyle(
              color: c.theme.foreground,
              fontFamily: 'monospace',
              fontSize: 13,
              height: 1.45,
            ),
          ),
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.picture_as_pdf_outlined, size: 42, color: chrome.accent),
          const SizedBox(height: 10),
          Text(
            '${payload.fileName} (${(payload.bytes.length / 1024).toStringAsFixed(1)} KB)',
            style: TextStyle(color: chrome.ink, fontSize: 14),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _saving ? null : () => _saveLocal(shareAfter: Platform.isAndroid),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(c.tr('Download')),
          ),
        ],
      ),
    );
  }
}
