import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_pty/flutter_pty.dart';

enum LocalShellKind {
  powershell('PowerShell'),
  wsl('WSL'),
  cmd('CMD'),
  posix('Shell');

  const LocalShellKind(this.label);
  final String label;
}

class LocalPtyHandle {
  LocalPtyHandle._(this._pty, this.shellKind);

  final Pty _pty;
  final LocalShellKind shellKind;

  Stream<Uint8List> get output => _pty.output;
  Future<int> get exitCode => _pty.exitCode;

  void writeText(String data) {
    _pty.write(Uint8List.fromList(utf8.encode(data)));
  }

  void resize(int cols, int rows) {
    if (cols > 0 && rows > 0) {
      _pty.resize(rows, cols);
    }
  }

  void kill() {
    try {
      _pty.kill();
    } catch (_) {}
  }
}

/// Desktop-only native PTY launcher (Windows ConPTY PowerShell/WSL/CMD, macOS/Linux zsh/bash).
/// Gracefully reports `isSupported == false` on Android without invoking FFI.
class LocalPtyService {
  static bool get isSupported =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  static List<LocalShellKind> availableShells() {
    if (!isSupported) return const [];
    if (Platform.isWindows) {
      return const [
        LocalShellKind.powershell,
        LocalShellKind.wsl,
        LocalShellKind.cmd,
      ];
    }
    return const [LocalShellKind.posix];
  }

  static LocalPtyHandle start({
    LocalShellKind? preferred,
    int cols = 100,
    int rows = 30,
    String? workingDirectory,
  }) {
    if (!isSupported) {
      throw UnsupportedError('Local PTY is only supported on desktop platforms.');
    }
    final kind = preferred ??
        (Platform.isWindows ? LocalShellKind.powershell : LocalShellKind.posix);
    final (exe, args) = _resolveExecutable(kind);
    final cwd = workingDirectory ?? _defaultHome();
    final pty = Pty.start(
      exe,
      arguments: args,
      workingDirectory: cwd.isNotEmpty && Directory(cwd).existsSync() ? cwd : null,
      columns: cols,
      rows: rows,
    );
    return LocalPtyHandle._(pty, kind);
  }

  static (String, List<String>) _resolveExecutable(LocalShellKind kind) {
    if (Platform.isWindows) {
      switch (kind) {
        case LocalShellKind.powershell:
          if (_existsInPath('pwsh.exe')) return ('pwsh.exe', const ['-NoLogo']);
          return ('powershell.exe', const ['-NoLogo']);
        case LocalShellKind.wsl:
          return ('wsl.exe', const []);
        case LocalShellKind.cmd:
          return ('cmd.exe', const []);
        case LocalShellKind.posix:
          return ('powershell.exe', const ['-NoLogo']);
      }
    }
    final shell = Platform.environment['SHELL'] ?? '/bin/zsh';
    return (shell, const ['-l']);
  }

  static bool _existsInPath(String exe) {
    final pathEnv = Platform.environment['PATH'] ?? '';
    for (final dir in pathEnv.split(Platform.isWindows ? ';' : ':')) {
      if (dir.isEmpty) continue;
      if (File('$dir${Platform.pathSeparator}$exe').existsSync()) {
        return true;
      }
    }
    return false;
  }

  static String _defaultHome() {
    if (Platform.isWindows) {
      return Platform.environment['USERPROFILE'] ?? '';
    }
    return Platform.environment['HOME'] ?? '';
  }
}
