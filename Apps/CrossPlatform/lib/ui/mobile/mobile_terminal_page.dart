import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../../core/state/workspace_controller.dart';
import '../shared/file_preview_sheet.dart';
import '../shared/running_bars.dart';
import '../shared/terminal_surface.dart';

/// Full-screen immersive Android mobile terminal with:
/// - Horizontally scrollable accessory bar pinned above the soft keyboard
///   (`Esc`, `Tab`, sticky `Ctrl`, `Alt`, `↑↓←→`, `Alt+↑`, `|`, `/`, `~`, `-`, `_`,
///    Paste, Album/File Upload, Reconnect)
/// - Sticky `Ctrl`/`Alt` intercepts soft-keyboard characters via `ConsoleSession.inputInterceptor`
/// - Pinch-to-zoom font size
/// - Horizontal swipe on top pill bar to switch active sessions
/// - Real remote directory browser BottomSheet + tap terminal file path preview
class MobileTerminalPage extends StatefulWidget {
  const MobileTerminalPage({
    super.key,
    required this.controller,
    required this.initialConsole,
  });

  final WorkspaceController controller;
  final ConsoleSession initialConsole;

  @override
  State<MobileTerminalPage> createState() => _MobileTerminalPageState();
}

class _MobileTerminalPageState extends State<MobileTerminalPage> {
  final FocusNode _terminalFocus = FocusNode();
  bool _ctrlSticky = false;
  bool _altSticky = false;
  ConsoleSession? _attachedConsole;

  ConsoleSession get _console =>
      widget.controller.activeConsole ?? widget.initialConsole;

  @override
  void initState() {
    super.initState();
    _attachInterceptor(_console);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller.reconnectOnEnter(_console);
    });
  }

  @override
  void dispose() {
    _detachInterceptor();
    _terminalFocus.dispose();
    super.dispose();
  }

  void _attachInterceptor(ConsoleSession target) {
    if (_attachedConsole == target) return;
    _detachInterceptor();
    _attachedConsole = target;
    target.inputInterceptor = _interceptSoftKeyboardInput;
  }

  void _detachInterceptor() {
    if (_attachedConsole != null) {
      _attachedConsole!.inputInterceptor = null;
      _attachedConsole = null;
    }
  }

  String _interceptSoftKeyboardInput(String data) {
    if (!_ctrlSticky && !_altSticky) return data;
    final transformed = ConsoleSession.applyStickyModifiers(
      data,
      ctrl: _ctrlSticky,
      alt: _altSticky,
    );
    if (mounted) {
      setState(() {
        _ctrlSticky = false;
        _altSticky = false;
      });
    } else {
      _ctrlSticky = false;
      _altSticky = false;
    }
    return transformed;
  }

  void _sendWithModifiers(String raw) {
    final c = _console;
    final transformed = ConsoleSession.applyStickyModifiers(
      raw,
      ctrl: _ctrlSticky,
      alt: _altSticky,
    );
    if (_ctrlSticky || _altSticky) {
      setState(() {
        _ctrlSticky = false;
        _altSticky = false;
      });
    }
    c.sendText(transformed);
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.isNotEmpty) {
      _console.sendText(data.text!);
    }
  }

  Future<void> _uploadFromPicker({required bool fromGallery}) async {
    try {
      String? filePath;
      if (fromGallery) {
        final image =
            await ImagePicker().pickImage(source: ImageSource.gallery);
        filePath = image?.path;
      } else {
        final picked = await FilePicker.platform.pickFiles();
        filePath = picked?.files.single.path;
      }
      if (filePath == null) return;
      final remotePath =
          await widget.controller.uploadToActiveConsole(File(filePath));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Uploaded: $remotePath')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    }
  }

  void _switchSessionByDelta(int delta) {
    final list = widget.controller.consoles;
    if (list.length < 2) return;
    final currentIdx = list.indexWhere((s) => s.id == _console.id);
    if (currentIdx < 0) return;
    final nextIdx = (currentIdx + delta) % list.length;
    final next = list[nextIdx < 0 ? list.length - 1 : nextIdx];
    widget.controller.activateConsole(next);
    _attachInterceptor(next);
  }

  Future<void> _showRemoteDirectorySheet(
    BuildContext context,
    WorkspaceController c,
    ConsoleSession console,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: c.theme.chrome.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.78,
        child: _MobileRemoteDirectorySheet(
          controller: c,
          console: console,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final console = _console;
        _attachInterceptor(console);
        final chrome = c.theme.chrome;

        return Scaffold(
          backgroundColor: c.theme.background,
          resizeToAvoidBottomInset: true,
          body: SafeArea(
            child: Column(
              children: [
                // Compact top bar with horizontal swipe session switching
                GestureDetector(
                  onHorizontalDragEnd: (details) {
                    final vx = details.primaryVelocity ?? 0;
                    if (vx < -200) _switchSessionByDelta(1);
                    if (vx > 200) _switchSessionByDelta(-1);
                  },
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: chrome.sidebar,
                      border: Border(bottom: BorderSide(color: chrome.line)),
                    ),
                    child: ListenableBuilder(
                      listenable: console,
                      builder: (context, _) => Row(
                        children: [
                          IconButton(
                            icon: Icon(
                              Icons.arrow_back_ios_new_rounded,
                              size: 18,
                              color: chrome.ink,
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: console.ended
                                  ? Colors.orange
                                  : console.connected
                                      ? chrome.jade
                                      : Colors.amber,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        console.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: chrome.ink,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    SessionActivityBadge(
                                      activity: console.activity,
                                      chrome: chrome,
                                      question: console.question,
                                      ended: console.ended,
                                    ),
                                  ],
                                ),
                                Text(
                                  '${console.host.name} · ${console.session.kind.rawValue}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: chrome.quiet,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (c.consoles.length > 1)
                            IconButton(
                              tooltip: 'Next session',
                              icon: Icon(
                                Icons.swap_horiz_rounded,
                                size: 20,
                                color: chrome.ink,
                              ),
                              onPressed: () => _switchSessionByDelta(1),
                            ),
                          if (console.ended)
                            TextButton(
                              onPressed: () => c.reconnectConsole(console),
                              child: Text(c.tr('Reconnect')),
                            )
                          else
                            IconButton(
                              key: const Key('mobile_terminal_files_button'),
                              tooltip: c.tr('Files'),
                              icon: Icon(
                                Icons.folder_outlined,
                                size: 20,
                                color: chrome.ink,
                              ),
                              onPressed: () => _showRemoteDirectorySheet(
                                context,
                                c,
                                console,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Main terminal surface (pinch-zoom + tap path preview)
                Expanded(
                  child: RelayTerminalSurface(
                    controller: c,
                    console: console,
                    focusNode: _terminalFocus,
                    autofocus: true,
                    enablePinchZoom: true,
                    onTapFilePath: (path) {
                      showRemoteFilePreview(
                        context: context,
                        controller: c,
                        host: console.host,
                        remotePath: path,
                        session: console.session,
                        asBottomSheet: true,
                      );
                    },
                  ),
                ),

                // Horizontally scrollable mobile terminal accessory bar above keyboard
                _buildAccessoryBar(c, console),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAccessoryBar(WorkspaceController c, ConsoleSession console) {
    final chrome = c.theme.chrome;
    return Container(
      key: const Key('mobile_terminal_accessory_bar'),
      height: 44,
      decoration: BoxDecoration(
        color: chrome.sidebar,
        border: Border(top: BorderSide(color: chrome.line)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        child: Row(
          children: [
            _keyChip('Esc', chrome, () => console.sendText('\x1b')),
            _keyChip('Tab', chrome, () => console.sendText('\t')),
            _keyChip(
              'Ctrl',
              chrome,
              () => setState(() => _ctrlSticky = !_ctrlSticky),
              active: _ctrlSticky,
            ),
            _keyChip(
              'Alt',
              chrome,
              () => setState(() => _altSticky = !_altSticky),
              active: _altSticky,
            ),
            _keyChip('Ctrl+C', chrome, () => console.sendText('\x03')),
            _keyChip('↑', chrome, () => _sendWithModifiers('\x1b[A')),
            _keyChip('↓', chrome, () => _sendWithModifiers('\x1b[B')),
            _keyChip('←', chrome, () => _sendWithModifiers('\x1b[D')),
            _keyChip('→', chrome, () => _sendWithModifiers('\x1b[C')),
            _keyChip('Alt+↑', chrome, console.sendAltUp, accent: true),
            _keyChip('|', chrome, () => _sendWithModifiers('|')),
            _keyChip('/', chrome, () => _sendWithModifiers('/')),
            _keyChip('~', chrome, () => _sendWithModifiers('~')),
            _keyChip('-', chrome, () => _sendWithModifiers('-')),
            _keyChip('_', chrome, () => _sendWithModifiers('_')),
            _iconKeyChip(
              Icons.content_paste_rounded,
              'Paste',
              chrome,
              _pasteClipboard,
            ),
            _iconKeyChip(
              Icons.photo_library_outlined,
              'Photo',
              chrome,
              () => _uploadFromPicker(fromGallery: true),
            ),
            _iconKeyChip(
              Icons.upload_file_outlined,
              'File',
              chrome,
              () => _uploadFromPicker(fromGallery: false),
            ),
            _iconKeyChip(
              Icons.refresh_rounded,
              'Reconnect',
              chrome,
              () => c.reconnectConsole(console),
            ),
          ],
        ),
      ),
    );
  }

  Widget _keyChip(
    String label,
    dynamic chrome,
    VoidCallback onTap, {
    bool active = false,
    bool accent = false,
  }) {
    final bg = active
        ? chrome.accent
        : accent
            ? chrome.accent.withValues(alpha: 0.14)
            : chrome.card;
    final fg = active
        ? Colors.white
        : accent
            ? chrome.accent
            : chrome.ink;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: active ? chrome.accent : chrome.line,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconKeyChip(
    IconData icon,
    String tooltip,
    dynamic chrome,
    VoidCallback onTap,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: chrome.card,
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: chrome.line),
              ),
              child: Icon(icon, size: 16, color: chrome.ink),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileRemoteDirectorySheet extends StatefulWidget {
  const _MobileRemoteDirectorySheet({
    required this.controller,
    required this.console,
  });

  final WorkspaceController controller;
  final ConsoleSession console;

  @override
  State<_MobileRemoteDirectorySheet> createState() =>
      _MobileRemoteDirectorySheetState();
}

class _MobileRemoteDirectorySheetState
    extends State<_MobileRemoteDirectorySheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.controller.browseRemoteFiles(
        host: widget.console.host,
        session: widget.console.session,
        path: '.',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final chrome = c.theme.chrome;
        final listing = c.currentListing;

        return Column(
          key: const Key('mobile_remote_directory_sheet'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
              child: Row(
                children: [
                  if (listing != null && listing.path != '/')
                    IconButton(
                      tooltip: 'Up',
                      icon: Icon(Icons.arrow_upward_rounded,
                          size: 18, color: chrome.ink),
                      onPressed: () => c.browseRemoteFiles(
                        host: widget.console.host,
                        session: widget.console.session,
                        path: p.posix.dirname(listing.path),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.tr('Files'),
                          style: TextStyle(
                            color: chrome.ink,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          listing?.path ?? c.currentFilePath,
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
                  IconButton(
                    tooltip: c.tr('Refresh'),
                    icon: Icon(Icons.refresh_rounded,
                        size: 19, color: chrome.ink),
                    onPressed: () => c.browseRemoteFiles(
                      host: widget.console.host,
                      session: widget.console.session,
                      path: listing?.path ?? '.',
                    ),
                  ),
                  IconButton(
                    tooltip: c.tr('Close'),
                    icon: Icon(Icons.close_rounded,
                        size: 20, color: chrome.quiet),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: chrome.line),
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
                      : listing == null || listing.entries.isEmpty
                          ? Center(
                              child: Text(
                                'Empty directory',
                                style: TextStyle(color: chrome.quiet),
                              ),
                            )
                          : ListView.separated(
                              itemCount: listing.entries.length,
                              separatorBuilder: (_, _) =>
                                  Divider(height: 1, color: chrome.line),
                              itemBuilder: (_, idx) {
                                final item = listing.entries[idx];
                                final fullPath =
                                    p.posix.join(listing.path, item.name);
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
                                  onTap: () {
                                    if (item.isFolder) {
                                      c.browseRemoteFiles(
                                        host: widget.console.host,
                                        session: widget.console.session,
                                        path: fullPath,
                                      );
                                    } else {
                                      showRemoteFilePreview(
                                        context: context,
                                        controller: c,
                                        host: widget.console.host,
                                        remotePath: fullPath,
                                        session: widget.console.session,
                                        asBottomSheet: true,
                                      );
                                    }
                                  },
                                );
                              },
                            ),
            ),
          ],
        );
      },
    );
  }
}
