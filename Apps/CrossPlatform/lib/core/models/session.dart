import 'dart:convert';

import 'host.dart';

enum SessionKind {
  zmx('ZMX'),
  tmux('tmux'),
  plain('SSH');

  const SessionKind(this.rawValue);
  final String rawValue;

  static SessionKind fromRaw(String raw) {
    return SessionKind.values.firstWhere(
      (k) => k.rawValue == raw,
      orElse: () => SessionKind.plain,
    );
  }
}

class RemoteSession {
  const RemoteSession({
    required this.kind,
    required this.name,
    this.program = '',
    this.connected = false,
    this.legacySymbols = true,
    this.instance = '',
    this.taskTitle,
  });

  final SessionKind kind;
  final String name;
  final String program;
  final bool connected;
  final bool legacySymbols;
  final String instance;
  final String? taskTitle;

  String get id => '${kind.rawValue}:$name';

  String get displayName => taskTitle ?? name;

  String get detail {
    final parts = <String>[
      if (displayName != name) name,
      if (program.isNotEmpty) program,
      kind.rawValue,
    ];
    return parts.join(' · ');
  }

  static final RegExp _zmxInstancePattern = RegExp(r'^[0-9]+-[0-9]+$');
  static final RegExp _tmuxInstancePattern = RegExp(r'^[0-9]+-[0-9]+-\$[0-9]+$');

  bool get hasInstanceId {
    if (kind == SessionKind.plain) return false;
    if (utf8.encode(instance).length > 80) return false;
    final pattern =
        kind == SessionKind.zmx ? _zmxInstancePattern : _tmuxInstancePattern;
    return pattern.hasMatch(instance);
  }

  /// Matches `RemoteSession.validName(_:)` (generic).
  static bool validName(String name) {
    return utf8.encode(name).length <= 64 &&
        RelayHost.isSafe(name) &&
        !name.contains(':') &&
        !name.startsWith('.');
  }

  /// Matches `RemoteSession.validName(_:for:)`: tmux rejects `.`, zmx allows `.`.
  static bool validNameFor(String name, SessionKind kind) {
    return validName(name) && (kind != SessionKind.tmux || !name.contains('.'));
  }

  /// Matches `RemoteSession.taskName(_:program:)`.
  static String? taskName(String title, {String program = ''}) {
    final filtered = StringBuffer();
    var count = 0;
    for (final rune in title.runes) {
      if (count >= 512) break;
      count++;
      if (!_isControlOrNewline(rune)) {
        filtered.writeCharCode(rune);
      }
    }
    var value = filtered.toString().trim();
    const agents = ['codex', 'agy', 'antigravity', 'claude'];
    final lower = value.toLowerCase();
    String? matchedSuffix;
    for (final agent in agents) {
      final s = ' | $agent';
      if (lower.endsWith(s)) {
        matchedSuffix = s;
        break;
      }
    }
    if (matchedSuffix != null) {
      value = value.substring(0, value.length - matchedSuffix.length).trim();
    } else if (!agents.contains(program.toLowerCase()) ||
        value.contains('@') ||
        value.startsWith('/') ||
        value.startsWith('~/')) {
      return null;
    }
    final normalized = value.toLowerCase();
    if (value.isEmpty ||
        agents.contains(normalized) ||
        normalized == 'openai codex') {
      return null;
    }
    return value.length > 160 ? value.substring(0, 160) : value;
  }

  static bool _isControlOrNewline(int rune) {
    return (rune >= 0x00 && rune <= 0x1F) ||
        (rune >= 0x7F && rune <= 0x9F) ||
        rune == 0x2028 ||
        rune == 0x2029;
  }

  RemoteSession copyWith({
    SessionKind? kind,
    String? name,
    String? program,
    bool? connected,
    bool? legacySymbols,
    String? instance,
    String? taskTitle,
  }) {
    return RemoteSession(
      kind: kind ?? this.kind,
      name: name ?? this.name,
      program: program ?? this.program,
      connected: connected ?? this.connected,
      legacySymbols: legacySymbols ?? this.legacySymbols,
      instance: instance ?? this.instance,
      taskTitle: taskTitle ?? this.taskTitle,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RemoteSession &&
          kind == other.kind &&
          name == other.name &&
          program == other.program &&
          connected == other.connected &&
          legacySymbols == other.legacySymbols &&
          instance == other.instance &&
          taskTitle == other.taskTitle;

  @override
  int get hashCode =>
      Object.hash(kind, name, program, connected, legacySymbols, instance, taskTitle);
}

class Inventory {
  const Inventory({
    this.platform = '',
    this.zmx = false,
    this.tmux = false,
    this.entries = const [],
    this.home = '',
  });

  final String platform;
  final bool zmx;
  final bool tmux;
  final List<RemoteSession> entries;
  final String home;

  /// Parses raw `SSH.probe` output identically to macOS Relay 1.8.7 `Inventory.init(_:)`,
  /// including CRLF stripping, `R_HAS_Z=1` check, and `RemoteSession.validName`.
  factory Inventory.parse(String raw) {
    var platform = '';
    var zmx = false;
    var tmux = false;
    var home = '';
    final entries = <RemoteSession>[];

    for (final rawLine in raw.split('\n')) {
      var line = rawLine;
      while (line.endsWith('\r')) {
        line = line.substring(0, line.length - 1);
      }
      final f = line.split('\t');
      if (f.length < 2) continue;
      switch (f[0]) {
        case 'R_PLATFORM':
          platform = f[1]
              .replaceAll('Darwin', 'macos')
              .replaceAll('Linux', 'linux')
              .replaceAll('arm64', 'aarch64');
          break;
        case 'R_HOME':
          home = f[1];
          break;
        case 'R_HAS_Z':
          zmx = f[1] == '1';
          break;
        case 'R_HAS_T':
          tmux = f[1] == '1';
          break;
        case 'R_Z':
        case 'R_T':
          if (!RemoteSession.validName(f[1])) continue;
          final isZmx = f[0] == 'R_Z';
          final program = f.length > 2 ? f[2] : '';
          final connected = f.length > 3 && f[3] != '0';
          final legacySymbols = f.length < 5 || f[4] != '2';
          final instance = f.length > 5 ? f[5] : '';
          final taskTitle = (!isZmx && f.length > 6)
              ? RemoteSession.taskName(f[6], program: program)
              : null;
          entries.add(
            RemoteSession(
              kind: isZmx ? SessionKind.zmx : SessionKind.tmux,
              name: f[1],
              program: program,
              connected: connected,
              legacySymbols: legacySymbols,
              instance: instance,
              taskTitle: taskTitle,
            ),
          );
          break;
        default:
          break;
      }
    }

    return Inventory(
      platform: platform,
      zmx: zmx,
      tmux: tmux,
      entries: entries,
      home: home,
    );
  }

  /// Preserves existing card ordering when the remote enumerates sockets differently.
  Inventory preservingOrder(Inventory? previous) {
    if (previous == null) return this;
    final currentMap = <String, RemoteSession>{};
    for (final e in entries) {
      currentMap[e.id] = e;
    }
    final priorIds = previous.entries.map((e) => e.id).toSet();
    final ordered = <RemoteSession>[
      for (final old in previous.entries)
        if (currentMap.containsKey(old.id)) currentMap[old.id]!,
      for (final item in entries)
        if (!priorIds.contains(item.id)) item,
    ];
    return Inventory(
      platform: platform,
      zmx: zmx,
      tmux: tmux,
      entries: ordered,
      home: home,
    );
  }
}

enum SessionActivity {
  idle,
  running,
  unread;

  static bool isRunningLine(String line) {
    final s = line.toLowerCase();
    return s.contains('esc to interrupt') ||
        s.contains('esc to cancel') ||
        s.contains('esc to stop') ||
        s.contains('ctrl+c to interrupt') ||
        s.contains('按 esc 中断') ||
        s.contains('按 esc 取消');
  }

  static bool isRunningInText(String text) {
    final lines = text.split(RegExp(r'\r?\n')).reversed;
    var checked = 0;
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      if (isRunningLine(line)) return true;
      checked++;
      if (checked >= 15) break;
    }
    return false;
  }

  SessionActivity finished({required bool viewed, bool exited = false}) {
    if (viewed) return SessionActivity.idle;
    return (exited || this == SessionActivity.running)
        ? SessionActivity.unread
        : this;
  }

  SessionActivity get acknowledged =>
      this == SessionActivity.unread ? SessionActivity.idle : this;
}

typedef TranslatorFn = String Function(String key, [List<Object> args]);

class SessionIdle {
  static String label(Duration elapsed, TranslatorFn tr) {
    final minutes = (elapsed.isNegative ? 0 : elapsed.inSeconds) ~/ 60;
    if (minutes == 0) return tr('Just now');
    final hours = minutes ~/ 60;
    if (hours >= 24) return tr('Idle {0}d', [hours ~/ 24]);
    if (hours > 0) {
      final rem = minutes % 60;
      return tr('Idle {0}h', [hours]) + (rem == 0 ? '' : tr(' {0}m', [rem]));
    }
    return tr('Idle {0}m', [minutes]);
  }

  static String compact(Duration elapsed, TranslatorFn tr) {
    final minutes = (elapsed.isNegative ? 0 : elapsed.inSeconds) ~/ 60;
    if (minutes == 0) return tr('now');
    final hours = minutes ~/ 60;
    if (hours >= 24) return tr('{0}d', [hours ~/ 24]);
    if (hours > 0) return tr('{0}h', [hours]);
    return tr('{0}m', [minutes]);
  }
}
