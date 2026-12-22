import 'dart:io';

import 'package:flutter/material.dart';

import 'core/state/workspace_controller.dart';
import 'ui/desktop/desktop_shell.dart';
import 'ui/mobile/mobile_shell.dart';
import 'ui/shared/tofu_dialog.dart';

class RelayApp extends StatefulWidget {
  const RelayApp({
    super.key,
    this.controller,
    this.forceDesktop,
  });

  final WorkspaceController? controller;
  final bool? forceDesktop;

  @override
  State<RelayApp> createState() => _RelayAppState();
}

class _RelayAppState extends State<RelayApp> with WidgetsBindingObserver {
  late final WorkspaceController _controller;
  late final bool _ownsController;
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? WorkspaceController();
    _wireTofuHandlers();
    if (!_controller.initialized) {
      _controller.initialize();
    }
  }

  void _wireTofuHandlers() {
    _controller.sshEngine.onVerifyUnknownHostKey = (request) async {
      final ctx = _navKey.currentContext;
      if (ctx == null) return false;
      return showTofuVerificationDialog(
        context: ctx,
        controller: _controller,
        request: request,
      );
    };
    _controller.sshEngine.onHostKeyChanged = (request) async {
      final ctx = _navKey.currentContext;
      if (ctx == null) return;
      await showHostKeyChangedDialog(
        context: ctx,
        controller: _controller,
        request: request,
      );
    };
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  bool _useDesktopLayout(BuildContext context) {
    if (widget.forceDesktop != null) return widget.forceDesktop!;
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final materialTheme = _controller.theme.toMaterialTheme();
        return MaterialApp(
          title: 'Relay',
          navigatorKey: _navKey,
          debugShowCheckedModeBanner: false,
          theme: materialTheme,
          home: Builder(
            builder: (ctx) {
              if (!_controller.initialized) {
                return Scaffold(
                  backgroundColor: _controller.theme.chrome.surface,
                  body: const Center(child: CircularProgressIndicator()),
                );
              }
              return _useDesktopLayout(ctx)
                  ? DesktopShell(controller: _controller)
                  : MobileShell(controller: _controller);
            },
          ),
        );
      },
    );
  }
}
