import 'dart:convert';
import 'dart:math';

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

  static const List<String> _agentNames = [
    'openai codex',
    'claude code',
    'gemini cli',
    'antigravity',
    'codex',
    'claude',
    'gemini',
    'agy',
  ];

  static const Set<String> _agentPrograms = {
    'codex',
    'agy',
    'antigravity',
    'claude',
    'claude-code',
    'gemini',
  };

  static const Set<String> _shellNames = {
    'zsh',
    '-zsh',
    'bash',
    '-bash',
    'sh',
    '-sh',
    'fish',
    '-fish',
    'tcsh',
    'csh',
    'ksh',
    'nu',
    'pwsh',
    'powershell',
    'cmd',
    'cmd.exe',
    'ssh',
    'zmx',
    'tmux',
    'screen',
    'login',
    'sudo',
    'su',
  };

  static const Set<int> _leadingDecorators = {
    0x2726, // ✦
    0x2727, // ✧
    0x25C7, // ◇
    0x25C6, // ◆
    0x2733, // ✳
    0x2734, // ✴
    0x25CF, // ●
    0x25C9, // ◉
    0x25CB, // ○
    0x23F3, // ⏳
    0x25B8, // ▸
    0x25B6, // ▶
    0x2728, // ✨
    0xFE0E, // VS15
    0xFE0F, // VS16
  };

  static const Set<int> _trailingDanglingSeparators = {
    0x2D, // -
    0x2014, // —
    0x2013, // –
    0x7C, // |
    0xB7, // ·
    0x3A, // :
  };

  static final RegExp _userAtHostPattern =
      RegExp(r'^[^\s@]+@[^\s/:]+(?::.*)?$');

  static const List<String> _suffixSeparators = [
    ' | ',
    ' — ',
    ' – ',
    ' - ',
    ' · ',
  ];

  static const List<String> _prefixSeparators = [
    ': ',
    ' : ',
    ' — ',
    ' – ',
    ' - ',
    ' · ',
  ];

  static const List<String> _randomWords = [
    'amber', 'aspen', 'birch', 'cedar', 'cloud', 'coral', 'crest', 'drift',
    'ember', 'fern', 'flint', 'frost', 'glade', 'grove', 'haven', 'hazel',
    'ivory', 'jade', 'larch', 'maple', 'mist', 'moss', 'north', 'olive',
    'opal', 'pebble', 'pine', 'quartz', 'river', 'sage', 'slate', 'stone',
  ];

  static final Random _random = Random();

  static String _stripLeadingDecorators(String text) {
    final runes = text.runes.toList();
    var start = 0;
    while (start < runes.length) {
      final r = runes[start];
      final isBraille = r >= 0x2800 && r <= 0x28FF;
      if (isBraille || _leadingDecorators.contains(r) || r == 0x20 || r == 0x09) {
        start++;
      } else {
        break;
      }
    }
    return String.fromCharCodes(runes.sublist(start)).trim();
  }

  static String _stripTrailingDanglingSeparators(String text) {
    final runes = text.runes.toList();
    var end = runes.length;
    while (end > 0) {
      final r = runes[end - 1];
      if (_trailingDanglingSeparators.contains(r) || r == 0x20 || r == 0x09) {
        end--;
      } else {
        break;
      }
    }
    return String.fromCharCodes(runes.sublist(0, end)).trim();
  }

  static bool _isShellNoise(String value) {
    final lower = value.toLowerCase();
    if (value.isEmpty || value == '~' || value == '.' || value == '..') {
      return true;
    }
    if (value.startsWith('~/') ||
        value.startsWith('/') ||
        value.startsWith('~ ') ||
        value.startsWith('~—') ||
        value.startsWith('~-')) {
      return true;
    }
    if (value.length >= 3) {
      final c0 = value.codeUnitAt(0);
      final isLetter = (c0 >= 65 && c0 <= 90) || (c0 >= 97 && c0 <= 122);
      if (isLetter &&
          value[1] == ':' &&
          (value[2] == '\\' || value[2] == '/')) {
        return true;
      }
    }
    if (_userAtHostPattern.hasMatch(value)) return true;
    if (_shellNames.contains(lower)) return true;
    for (final sep in _suffixSeparators) {
      for (final sh in _shellNames) {
        if (lower.endsWith('$sep$sh')) return true;
      }
    }
    if (!RegExp(r'\s').hasMatch(value)) {
      for (final suffix in const [
        '.local',
        '.lan',
        '.home',
        '.internal',
        '.arpa',
      ]) {
        if (lower.endsWith(suffix)) return true;
      }
    }
    return false;
  }

  static String? _extractTitle(
    String title, {
    required String program,
    required bool allowGenericLive,
  }) {
    final filtered = StringBuffer();
    var count = 0;
    for (final rune in title.runes) {
      if (count >= 512) break;
      count++;
      if (!_isControlOrNewline(rune)) {
        filtered.writeCharCode(rune);
      }
    }
    var value = _stripLeadingDecorators(filtered.toString().trim());
    var matchedAgent = false;

    final lowerSuffix = value.toLowerCase();
    outerSuffix:
    for (final sep in _suffixSeparators) {
      for (final agent in _agentNames) {
        final tail = '$sep$agent';
        if (lowerSuffix.endsWith(tail)) {
          value = _stripLeadingDecorators(
            value.substring(0, value.length - tail.length).trim(),
          );
          matchedAgent = true;
          break outerSuffix;
        }
      }
    }
    if (!matchedAgent) {
      final lowerPrefix = value.toLowerCase();
      outerPrefix:
      for (final sep in _prefixSeparators) {
        for (final agent in _agentNames) {
          final head = '$agent$sep';
          if (lowerPrefix.startsWith(head)) {
            value = _stripLeadingDecorators(
              value.substring(head.length).trim(),
            );
            matchedAgent = true;
            break outerPrefix;
          }
        }
      }
    }

    if (!matchedAgent && !allowGenericLive) {
      if (!_agentPrograms.contains(program.toLowerCase())) {
        return null;
      }
    }
    final normalized = value.toLowerCase();
    final cleanedForAgentCheck = _stripTrailingDanglingSeparators(value).toLowerCase();
    if (_isShellNoise(value) ||
        _agentNames.contains(normalized) ||
        _agentNames.contains(cleanedForAgentCheck)) {
      return null;
    }
    final runes = value.runes.toList();
    return runes.length > 160
        ? String.fromCharCodes(runes.take(160))
        : value;
  }

  /// Matches `RemoteSession.taskName(_:program:)`.
  static String? taskName(String title, {String program = ''}) {
    return _extractTitle(title, program: program, allowGenericLive: false);
  }

  /// Matches `RemoteSession.liveTitle(_:program:)`.
  static String? liveTitle(String title, {String program = ''}) {
    return _extractTitle(title, program: program, allowGenericLive: true);
  }

  /// Matches `RemoteSession.randomName(excluding:)`.
  static String randomName({Set<String> excluding = const {}}) {
    for (var i = 0; i < 64; i++) {
      final word = _randomWords[_random.nextInt(_randomWords.length)];
      final number = 10 + _random.nextInt(90);
      final candidate = '$word-$number';
      if (!excluding.contains(candidate) &&
          validNameFor(candidate, SessionKind.tmux)) {
        return candidate;
      }
    }
    while (true) {
      final hex = _random.nextInt(0x100000000).toRadixString(16).padLeft(8, '0');
      final candidate = 's-$hex';
      if (!excluding.contains(candidate)) {
        return candidate;
      }
    }
  }

  static bool _isControlOrNewline(int rune) {
    return (rune >= 0x00 && rune <= 0x1F) ||
        (rune >= 0x7F && rune <= 0x9F) ||
        rune == 0x061C ||
        rune == 0xFEFF ||
        rune == 0x2028 ||
        rune == 0x2029 ||
        (rune >= 0x200B && rune <= 0x200F) ||
        (rune >= 0x202A && rune <= 0x202E) ||
        (rune >= 0x2066 && rune <= 0x2069);
  }

  RemoteSession copyWith({
    SessionKind? kind,
    String? name,
    String? program,
    bool? connected,
    bool? legacySymbols,
    String? instance,
    String? taskTitle,
    bool clearTaskTitle = false,
  }) {
    return RemoteSession(
      kind: kind ?? this.kind,
      name: name ?? this.name,
      program: program ?? this.program,
      connected: connected ?? this.connected,
      legacySymbols: legacySymbols ?? this.legacySymbols,
      instance: instance ?? this.instance,
      taskTitle: clearTaskTitle ? null : (taskTitle ?? this.taskTitle),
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
