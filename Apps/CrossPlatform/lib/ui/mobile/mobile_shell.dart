import 'package:flutter/material.dart';

import '../../core/models/host.dart';
import '../../core/models/session.dart';
import '../../core/state/workspace_controller.dart';
import 'mobile_files_tab.dart';
import 'mobile_servers_tab.dart';
import 'mobile_sessions_tab.dart';
import 'mobile_settings_tab.dart';
import 'mobile_terminal_page.dart';

/// Phone-first single-handed 4-tab Android workspace shell (no desktop sidebar).
class MobileShell extends StatefulWidget {
  const MobileShell({super.key, required this.controller});
  final WorkspaceController controller;

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> {
  int _tabIndex = 0;

  void _openConsolePage(ConsoleSession console) {
    widget.controller.activateConsole(console);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MobileTerminalPage(
          controller: widget.controller,
          initialConsole: console,
        ),
      ),
    );
  }

  Future<void> _openRemoteSession(RelayHost host, RemoteSession session) async {
    final console = await widget.controller.openSession(host, session);
    if (!mounted) return;
    _openConsolePage(console);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final chrome = c.theme.chrome;
        final unreadCount = c.consoles
            .where((s) => s.activity == SessionActivity.unread)
            .length;

        final pages = [
          MobileSessionsTab(
            controller: c,
            onOpenConsole: _openConsolePage,
            onOpenRemoteSession: _openRemoteSession,
          ),
          MobileServersTab(
            controller: c,
            onOpenConsole: _openConsolePage,
            onOpenRemoteSession: _openRemoteSession,
          ),
          MobileFilesTab(controller: c),
          MobileSettingsTab(controller: c),
        ];

        return Scaffold(
          backgroundColor: chrome.surface,
          body: IndexedStack(index: _tabIndex, children: pages),
          bottomNavigationBar: NavigationBar(
            backgroundColor: chrome.sidebar,
            indicatorColor: chrome.selection,
            selectedIndex: _tabIndex,
            onDestinationSelected: (idx) {
              setState(() => _tabIndex = idx);
              if (idx == 2 && c.currentListing == null && c.selectedHost != null) {
                c.browseRemoteFiles(host: c.selectedHost);
              }
            },
            destinations: [
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: unreadCount > 0,
                  label: Text('$unreadCount'),
                  child: const Icon(Icons.terminal_rounded),
                ),
                label: c.tr('Remote Sessions'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.dns_outlined),
                selectedIcon: const Icon(Icons.dns_rounded),
                label: c.tr('Servers'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.folder_outlined),
                selectedIcon: const Icon(Icons.folder_rounded),
                label: c.tr('Files'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.settings_outlined),
                selectedIcon: const Icon(Icons.settings_rounded),
                label: c.tr('Settings'),
              ),
            ],
          ),
        );
      },
    );
  }
}
