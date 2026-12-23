import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/services/local_pty_service.dart';
import '../../core/state/workspace_controller.dart';
import '../shared/appearance_workbench.dart';
import '../shared/host_editor_dialog.dart';
import '../shared/new_session_dialog.dart';
import 'desktop_console_view.dart';
import 'desktop_dual_files.dart';
import 'desktop_overview.dart';
import 'desktop_server_picker.dart';
import 'desktop_sidebar.dart';

/// Windows Desktop Productivity Workspace matching macOS Relay 1.8.7 with terminal-safe shortcut map:
/// `Ctrl+Shift+K` Server Picker, `Ctrl+Shift+N` Add Server, `Ctrl+Shift+T` New Session,
/// `Ctrl+Alt+T` New Local Terminal, `Ctrl+1..9` Switch Session,
/// `Ctrl+,` Appearance Workbench, `Alt+↑` View Question, `Ctrl+Shift+U` Upload.
/// (Uses Shift/Alt modifiers so standard shell `Ctrl+K/N/T` keys are never hijacked.)
class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key, required this.controller});
  final WorkspaceController controller;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  bool _showDualFiles = false;
  String? _lastEnteredConsoleId;

  void _ensureEnteredConsoleRecovered(WorkspaceController c) {
    final active = c.activeConsole;
    if (active == null) {
      _lastEnteredConsoleId = null;
      return;
    }
    if (_lastEnteredConsoleId == active.id) return;
    _lastEnteredConsoleId = active.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.controller.activeConsole?.id == active.id) {
        widget.controller.reconnectOnEnter(active);
      }
    });
  }

  Future<void> _uploadShortcut() async {
    final c = widget.controller;
    if (c.activeConsole == null) return;
    final picked = await FilePicker.platform.pickFiles();
    final path = picked?.files.single.path;
    if (path == null) return;
    try {
      await c.uploadToActiveConsole(File(path));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final chrome = c.theme.chrome;

        final shortcuts = <ShortcutActivator, VoidCallback>{
          const SingleActivator(
            LogicalKeyboardKey.keyK,
            control: true,
            shift: true,
          ): () => showDesktopServerPicker(context: context, controller: c),
          const SingleActivator(
            LogicalKeyboardKey.keyN,
            control: true,
            shift: true,
          ): () => showHostEditorDialog(context: context, controller: c),
          const SingleActivator(
            LogicalKeyboardKey.keyT,
            control: true,
            shift: true,
          ): () {
            if (c.selectedHost != null) {
              showNewSessionDialog(
                context: context,
                controller: c,
                host: c.selectedHost!,
              );
            }
          },
          const SingleActivator(
            LogicalKeyboardKey.keyT,
            control: true,
            alt: true,
          ): () => c.openLocalTerminal(),
          const SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
              showAppearanceWorkbench(context: context, controller: c),
          const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
              c.activeConsole?.sendAltUp(),
          const SingleActivator(
            LogicalKeyboardKey.keyU,
            control: true,
            shift: true,
          ): _uploadShortcut,
          for (var i = 0; i < 9; i++)
            SingleActivator(
              LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
              control: true,
            ): () => c.activateConsoleByIndex(i),
        };

        return CallbackShortcuts(
          bindings: shortcuts,
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: chrome.surface,
              body: Row(
                children: [
                  if (c.sidebarVisible)
                    DesktopSidebar(
                      controller: c,
                      onAddServer: () =>
                          showHostEditorDialog(context: context, controller: c),
                      onOpenServerPicker: () => showDesktopServerPicker(
                        context: context,
                        controller: c,
                      ),
                      onOpenSettings: () => showAppearanceWorkbench(
                        context: context,
                        controller: c,
                      ),
                      onNewLocalTerminal: (kind) =>
                          c.openLocalTerminal(preferred: kind),
                    ),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          flex: _showDualFiles ? 3 : 1,
                          child: _buildMainPane(context, c),
                        ),
                        if (_showDualFiles && c.selectedHost != null)
                          Expanded(
                            flex: 2,
                            child: DesktopDualFilesPane(
                              controller: c,
                              host: c.activeConsole != null &&
                                      !c.activeConsole!.isLocal
                                  ? c.activeConsole!.host
                                  : c.selectedHost!,
                              session: c.activeConsole?.session,
                              onClose: () =>
                                  setState(() => _showDualFiles = false),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMainPane(BuildContext context, WorkspaceController c) {
    final chrome = c.theme.chrome;
    if (c.activeConsole != null) {
      _ensureEnteredConsoleRecovered(c);
      return DesktopConsoleView(
        controller: c,
        console: c.activeConsole!,
        dualFilesVisible: _showDualFiles,
        onToggleDualFiles: () =>
            setState(() => _showDualFiles = !_showDualFiles),
      );
    }
    _lastEnteredConsoleId = null;
    if (c.selectedHost != null) {
      return DesktopOverview(
        controller: c,
        host: c.selectedHost!,
        onOpenFiles: () => setState(() => _showDualFiles = !_showDualFiles),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Image.asset(
                  'assets/icon/relay_icon.png',
                  width: 68,
                  height: 68,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.terminal_rounded,
                    size: 56,
                    color: chrome.accent,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Relay 1.8.7',
                style: TextStyle(
                  color: chrome.ink,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                c.tr(
                  'Persistent sessions stay on the server after disconnection. Use a direct connection for quick tasks.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(color: chrome.quiet, fontSize: 13),
              ),
              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () =>
                        showHostEditorDialog(context: context, controller: c),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(c.tr('Add Server')),
                  ),
                  if (LocalPtyService.isSupported)
                    OutlinedButton.icon(
                      onPressed: () => c.openLocalTerminal(),
                      icon: const Icon(Icons.terminal_rounded, size: 17),
                      label: Text(c.tr('New Local Terminal')),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => c.toggleDemoMode(true),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Try Demo'),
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
