import 'dart:io';

import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import '../../core/models/remote_file.dart';
import '../../core/state/workspace_controller.dart';

class RelayTerminalSurface extends StatefulWidget {
  const RelayTerminalSurface({
    super.key,
    required this.controller,
    required this.console,
    this.focusNode,
    this.autofocus = true,
    this.onTapFilePath,
    this.enablePinchZoom = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
  });

  final WorkspaceController controller;
  final ConsoleSession console;
  final FocusNode? focusNode;
  final bool autofocus;
  final void Function(String path)? onTapFilePath;
  final bool enablePinchZoom;
  final EdgeInsets padding;

  @override
  State<RelayTerminalSurface> createState() => _RelayTerminalSurfaceState();
}

class _RelayTerminalSurfaceState extends State<RelayTerminalSurface> {
  final TerminalController _termController = TerminalController();
  double _baseFontSize = 14;

  @override
  void dispose() {
    _termController.dispose();
    super.dispose();
  }

  void _handleTapUp(TapUpDetails details, CellOffset offset) {
    widget.console.acknowledge();
    if (widget.onTapFilePath == null) return;
    try {
      final buffer = widget.console.terminal.buffer;
      if (offset.y < 0 || offset.y >= buffer.lines.length) return;
      final line = buffer.lines[offset.y].getText();
      final detected = TerminalFilePath.resolveInRow(line, offset.x);
      if (detected != null) {
        widget.onTapFilePath!(detected);
      }
    } catch (_) {}
  }

  String _monospaceFamily() {
    if (Platform.isWindows) return 'Cascadia Mono';
    if (Platform.isMacOS) return 'SF Mono';
    return 'monospace';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final xtermTheme = c.theme.toXtermTheme();

    Widget view = TerminalView(
      widget.console.terminal,
      controller: _termController,
      theme: xtermTheme,
      backgroundOpacity: c.windowOpacity,
      padding: widget.padding,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      deleteDetection: Platform.isAndroid || Platform.isIOS,
      keyboardAppearance: c.theme.dark ? Brightness.dark : Brightness.light,
      textStyle: TerminalStyle(
        fontSize: c.fontSize,
        height: c.lineHeight,
        fontFamily: _monospaceFamily(),
        fontFamilyFallback: const [
          'Consolas',
          'JetBrains Mono',
          'Menlo',
          'Roboto Mono',
          'monospace',
        ],
      ),
      onTapUp: _handleTapUp,
    );

    if (widget.enablePinchZoom) {
      view = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onScaleStart: (_) => _baseFontSize = c.fontSize,
        onScaleUpdate: (details) {
          if ((details.scale - 1.0).abs() > 0.08) {
            c.setFontSize(_baseFontSize * details.scale);
          }
        },
        child: view,
      );
    }

    return ColoredBox(
      color: c.theme.background.withValues(alpha: c.windowOpacity),
      child: view,
    );
  }
}
