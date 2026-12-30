import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  /// Sequence sent for Shift+Enter so TUI/shell inputs insert a newline instead
  /// of submitting or emitting VT100 `\x1bOM` (matches macOS Relay ESC+CR fallback).
  static const String shiftEnterSequence = '\x1b\r';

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
  FocusNode? _ownedFocusNode;
  double _baseFontSize = 14;
  bool _ctrlCCopiedThisPress = false;

  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _requestFocusIfNeeded();
  }

  @override
  void didUpdateWidget(covariant RelayTerminalSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.console.id != widget.console.id) {
      _requestFocusIfNeeded();
    }
  }

  void _requestFocusIfNeeded() {
    if (!widget.autofocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _ownedFocusNode?.dispose();
    _termController.dispose();
    super.dispose();
  }

  String? _selectedText() {
    final selection = _termController.selection;
    if (selection == null) return null;
    final text = widget.console.terminal.buffer.getText(selection);
    return text.isEmpty ? null : text;
  }

  Future<bool> _copySelectionIfPresent({bool clear = true}) async {
    final text = _selectedText();
    if (text == null) return false;
    await Clipboard.setData(ClipboardData(text: text));
    if (clear) {
      _termController.clearSelection();
    }
    return true;
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.isNotEmpty) {
      widget.console.terminal.paste(text);
      _termController.clearSelection();
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode focusNode, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent) {
      if (key == LogicalKeyboardKey.keyC ||
          key == LogicalKeyboardKey.controlLeft ||
          key == LogicalKeyboardKey.controlRight ||
          key == LogicalKeyboardKey.control) {
        _ctrlCCopiedThisPress = false;
      }
      return KeyEventResult.ignored;
    }

    final hardware = HardwareKeyboard.instance;
    final isShift = hardware.isShiftPressed;
    final isCtrl = hardware.isControlPressed;
    final isAlt = hardware.isAltPressed;
    final isMeta = hardware.isMetaPressed;

    // Shift+Enter / Shift+NumpadEnter -> newline inside input without submitting
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        isShift &&
        !isCtrl &&
        !isAlt &&
        !isMeta) {
      widget.console.handleTerminalOutput(RelayTerminalSurface.shiftEnterSequence);
      return KeyEventResult.handled;
    }

    // Ctrl+C (with active selection) or Ctrl+Shift+C -> copy selection to clipboard.
    // On KeyRepeatEvent after a copy during the same key hold, keep consuming so
    // long-pressing Ctrl+C never leaks SIGINT (\x03).
    if (key == LogicalKeyboardKey.keyC && isCtrl && !isAlt && !isMeta) {
      if (event is KeyRepeatEvent) {
        if (_ctrlCCopiedThisPress || isShift) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      final hasSelection = _selectedText() != null;
      if (hasSelection) {
        _ctrlCCopiedThisPress = true;
        _copySelectionIfPresent(clear: true);
        return KeyEventResult.handled;
      }
      _ctrlCCopiedThisPress = false;
      if (isShift) {
        return KeyEventResult.handled;
      }
    }

    // Ctrl+Shift+V -> paste clipboard on desktop terminals (ignore key repeat)
    if (key == LogicalKeyboardKey.keyV &&
        isCtrl &&
        isShift &&
        !isAlt &&
        !isMeta) {
      if (event is KeyDownEvent) {
        _pasteClipboard();
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  Future<void> _handleSecondaryTapUp(
    TapUpDetails details,
    CellOffset offset,
  ) async {
    if (await _copySelectionIfPresent(clear: true)) {
      return;
    }
    if (!mounted) return;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final c = widget.controller;
    final pos = details.globalPosition;
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(pos.dx, pos.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem<String>(
          value: 'paste',
          child: Text(c.tr('Paste and Transfer')),
        ),
      ],
    );
    if (selected == 'paste') {
      await _pasteClipboard();
    }
  }

  bool _isCellDimOrItalic(BufferLine line, int col) {
    if (col < 0 || col >= line.length) return false;
    final attrs = line.getAttributes(col);
    if ((attrs & (CellAttr.faint | CellAttr.italic)) != 0) {
      return true;
    }
    final fg = line.getForeground(col);
    final colorType = fg & CellColor.typeMask;
    final colorVal = fg & CellColor.valueMask;
    if (colorType == CellColor.palette || colorType == CellColor.named) {
      if (colorVal == 8 || (colorVal >= 240 && colorVal <= 247)) {
        return true;
      }
    } else if (colorType == CellColor.rgb) {
      final r = (colorVal >> 16) & 0xFF;
      final g = (colorVal >> 8) & 0xFF;
      final b = colorVal & 0xFF;
      final lo = math.min(r, math.min(g, b));
      final hi = math.max(r, math.max(g, b));
      if ((hi - lo) <= 18 && lo >= 90 && hi <= 170) {
        return true;
      }
    }
    return false;
  }

  void _handleTapUp(TapUpDetails details, CellOffset offset) {
    widget.console.acknowledge();
    if (widget.onTapFilePath == null) return;
    if (_termController.selection != null) return;
    try {
      final buffer = widget.console.terminal.buffer;
      if (offset.y < 0 || offset.y >= buffer.lines.length) return;
      final bufferLine = buffer.lines[offset.y];
      final line = bufferLine.getText();
      final prevStart = math.max(0, offset.y - 24);
      final previousRows = <String>[
        for (var y = prevStart; y < offset.y; y++) buffer.lines[y].getText(),
      ];
      final isDimOrItalic = _isCellDimOrItalic(bufferLine, offset.x);
      final detected = TerminalFilePath.resolveInRow(
        line,
        offset.x,
        previousRows: previousRows,
        isDimOrItalic: isDimOrItalic,
      );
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
      focusNode: _focusNode,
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
      onKeyEvent: _handleKeyEvent,
      onTapUp: _handleTapUp,
      onSecondaryTapUp: _handleSecondaryTapUp,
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
