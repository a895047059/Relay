import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:xterm/xterm.dart';

import '../models/host.dart';
import '../models/remote_file.dart';
import '../models/session.dart';

/// Zero-config interactive Demo Experience Mode so users on Android & Windows can
/// immediately explore Relay's ZMX/tmux session persistence, live status bars,
/// terminal accessory bar, path-tap preview, and file browser without needing a server.
class DemoEngine {
  static Inventory inventoryFor(RelayHost host) {
    if (host.id == 'demo-gpu-box') {
      return const Inventory(
        platform: 'linux-aarch64',
        zmx: true,
        tmux: true,
        home: '/home/researcher',
        entries: [
          RemoteSession(
            kind: SessionKind.zmx,
            name: 'train-v4',
            program: 'codex',
            connected: true,
            legacySymbols: false,
            instance: '48210-1766380100',
            taskTitle: 'Evaluate checkpoint latency',
          ),
          RemoteSession(
            kind: SessionKind.tmux,
            name: 'monitor',
            program: 'htop',
            connected: false,
            legacySymbols: false,
            instance: '48299-1766380420-\$1',
          ),
        ],
      );
    }
    return const Inventory(
      platform: 'linux-x86_64',
      zmx: true,
      tmux: true,
      home: '/home/deploy',
      entries: [
        RemoteSession(
          kind: SessionKind.zmx,
          name: 'api-release',
          program: 'codex',
          connected: true,
          legacySymbols: false,
          instance: '22104-1766379000',
          taskTitle: 'Roll out Relay 1.8.7 edge mirrors',
        ),
        RemoteSession(
          kind: SessionKind.zmx,
          name: 'db-migrate',
          program: 'zsh',
          connected: false,
          legacySymbols: false,
          instance: '22481-1766379500',
        ),
        RemoteSession(
          kind: SessionKind.tmux,
          name: 'logs',
          program: 'tail',
          connected: false,
          legacySymbols: false,
          instance: '22905-1766379880-\$0',
        ),
      ],
    );
  }

  static RemoteListing listingFor(String path) {
    final normalized = (path == '.' || path == '~' || path.isEmpty)
        ? '/home/deploy/relay-demo'
        : path;
    return RemoteListing(
      path: normalized,
      after: '',
      fallback: false,
      entries: const [
        RemoteEntry(
          name: 'reports',
          kind: 'folder',
          size: 4096,
          modified: 1766380800,
        ),
        RemoteEntry(
          name: 'README.md',
          kind: 'file',
          size: 1420,
          modified: 1766380700,
        ),
        RemoteEntry(
          name: 'deploy.log',
          kind: 'file',
          size: 864,
          modified: 1766380760,
        ),
        RemoteEntry(
          name: 'release-preview.html',
          kind: 'file',
          size: 612,
          modified: 1766380600,
        ),
        RemoteEntry(
          name: 'architecture.svg',
          kind: 'file',
          size: 488,
          modified: 1766380500,
        ),
      ],
    );
  }

  static RemotePreviewPayload previewFor(String remotePath) {
    if (remotePath.endsWith('.html')) {
      const html = '''<!doctype html>
<html>
<head><title>Relay 1.8.7 Release Check</title></head>
<body>
  <h1>Relay Multiplatform Release</h1>
  <p>Static preview — scripts and external resources are blocked.</p>
  <ul>
    <li>macOS 1.8.7+30 · Verified</li>
    <li>Android APK 1.8.7+30 · Signed</li>
    <li>Windows Desktop 1.8.7+30 · ConPTY Ready</li>
  </ul>
</body>
</html>''';
      return RemotePreviewPayload(
        remotePath: remotePath,
        kind: PreviewKind.html,
        bytes: Uint8List.fromList(utf8.encode(html)),
        text: html,
        version: 'demo-html-v1',
      );
    }
    if (remotePath.endsWith('.svg')) {
      const svg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 120">
  <rect width="320" height="120" rx="14" fill="#19202e"/>
  <text x="24" y="54" fill="#8bb9ff" font-family="monospace" font-size="18">Relay Core Protocol 1.8.7</text>
  <text x="24" y="84" fill="#87d7ad" font-family="monospace" font-size="13">macOS · iOS · Android · Windows</text>
</svg>''';
      return RemotePreviewPayload(
        remotePath: remotePath,
        kind: PreviewKind.svg,
        bytes: Uint8List.fromList(utf8.encode(svg)),
        text: svg,
        version: 'demo-svg-v1',
      );
    }
    if (remotePath.endsWith('.log')) {
      const log = '''[18:42:01] probing host prod-eu-01 via ZMX 1.0.2
[18:42:01] R_PLATFORM\tlinux-x86_64
[18:42:01] R_HAS_Z\t1
[18:42:01] filtered 2 ended= tombstones
[18:42:02] attached session api-release (22104-1766379000)
[18:42:05] mirror sync ok · SHA-256 verified''';
      return RemotePreviewPayload(
        remotePath: remotePath,
        kind: PreviewKind.text,
        bytes: Uint8List.fromList(utf8.encode(log)),
        text: log,
        version: 'demo-log-v1',
      );
    }
    const md = '''# Relay Demo Session

Welcome to **Relay 1.8.7** cross-platform demo mode.

- Tap any file path in the terminal (e.g. `~/relay-demo/README.md` or `~/relay-demo/deploy.log`) to open the secure preview sheet.
- Use the **accessory bar** above the mobile keyboard for `Esc`, `Tab`, sticky `Ctrl`, arrows, and `Alt+↑`.
- On Windows desktop, use `Ctrl+K` (Servers), `Ctrl+T` (New Session), `Ctrl+Shift+T` (Local PowerShell/WSL), and `Ctrl+,` (Appearance Workbench).
''';
    return RemotePreviewPayload(
      remotePath: remotePath,
      kind: PreviewKind.text,
      bytes: Uint8List.fromList(utf8.encode(md)),
      text: md,
      version: 'demo-md-v1',
    );
  }

  /// Attaches an interactive simulated shell to [terminal] for zero-config exploration.
  static DemoShellHandle attach(
    Terminal terminal,
    RelayHost host,
    RemoteSession session, {
    required void Function(String line) onOutputLine,
  }) {
    final handle = DemoShellHandle(
      terminal: terminal,
      host: host,
      session: session,
      onOutputLine: onOutputLine,
    );
    handle.start();
    return handle;
  }
}

class DemoShellHandle {
  DemoShellHandle({
    required this.terminal,
    required this.host,
    required this.session,
    required this.onOutputLine,
  });

  final Terminal terminal;
  final RelayHost host;
  final RemoteSession session;
  final void Function(String line) onOutputLine;
  final StringBuffer _lineBuffer = StringBuffer();
  Timer? _pulseTimer;
  bool _closed = false;

  String get _prompt =>
      '\x1b[32m${host.user}@${host.id}\x1b[0m:\x1b[34m~/relay-demo\x1b[0m\$ ';

  void start() {
    terminal.write(
      '\x1b[1;34mRelay 1.8.7 Demo\x1b[0m · ${session.kind.rawValue} session '
      '\x1b[1m${session.name}\x1b[0m (${session.instance})\r\n',
    );
    terminal.write(
      'Try commands: \x1b[36mls\x1b[0m, \x1b[36mcat README.md\x1b[0m, '
      '\x1b[36mzmx list\x1b[0m, \x1b[36mrun\x1b[0m, \x1b[36mhelp\x1b[0m\r\n',
    );
    terminal.write(
      'Tap a file path to preview: ~/relay-demo/README.md  ~/relay-demo/deploy.log\r\n\r\n',
    );
    terminal.write(_prompt);
    onOutputLine('ready');
  }

  void handleInput(String data) {
    if (_closed) return;
    for (var i = 0; i < data.length; i++) {
      final ch = data[i];
      if (ch == '\r' || ch == '\n') {
        terminal.write('\r\n');
        final cmd = _lineBuffer.toString().trim();
        _lineBuffer.clear();
        _execute(cmd);
      } else if (ch == '\x7f' || ch == '\b') {
        if (_lineBuffer.isNotEmpty) {
          final current = _lineBuffer.toString();
          _lineBuffer
            ..clear()
            ..write(current.substring(0, current.length - 1));
          terminal.write('\b \b');
        }
      } else if (ch == '\x03') {
        _pulseTimer?.cancel();
        _lineBuffer.clear();
        terminal.write('^C\r\n$_prompt');
        onOutputLine('cancelled');
      } else if (ch == '\x1b') {
        if (data.startsWith('\x1b[1;3A', i) || data.startsWith('\x1b\x1b[A', i)) {
          terminal.write('\r\n\x1b[33m[Alt+↑]\x1b[0m No pending agent questions.\r\n$_prompt');
          return;
        }
      } else {
        _lineBuffer.write(ch);
        terminal.write(ch);
      }
    }
  }

  void _execute(String cmd) {
    if (cmd.isEmpty) {
      terminal.write(_prompt);
      return;
    }
    switch (cmd) {
      case 'help':
        terminal.write(
          'Commands: ls | zmx list | cat README.md | run | clear | exit\r\n',
        );
        break;
      case 'ls':
        terminal.write(
          '\x1b[34mreports/\x1b[0m  README.md  deploy.log  release-preview.html  architecture.svg\r\n',
        );
        break;
      case 'zmx list':
        terminal.write(
          'name=${session.name}\tpid=22104\tclients=1\tcreated=1766379000\r\n'
          'name=db-migrate\tpid=22481\tclients=0\tcreated=1766379500\r\n',
        );
        break;
      case 'cat README.md':
        terminal.write(
          '# Relay 1.8.7 Cross-Platform Demo\r\n'
          'Path: ~/relay-demo/README.md\r\n'
          'Logs: ~/relay-demo/deploy.log\r\n',
        );
        break;
      case 'clear':
        terminal.write('\x1b[2J\x1b[H');
        break;
      case 'run':
        terminal.write('Building release bundle… (esc to interrupt)\r\n');
        onOutputLine('Building release bundle… (esc to interrupt)');
        _pulseTimer?.cancel();
        _pulseTimer = Timer(const Duration(seconds: 3), () {
          if (_closed) return;
          terminal.write('\x1b[32m✓ Done in 2.8s · artifact ~/relay-demo/deploy.log\x1b[0m\r\n$_prompt');
          onOutputLine('Done');
        });
        return;
      default:
        terminal.write('demo-sh: $cmd: simulated output ok\r\n');
    }
    terminal.write(_prompt);
    onOutputLine(cmd);
  }

  void close() {
    _closed = true;
    _pulseTimer?.cancel();
  }
}
