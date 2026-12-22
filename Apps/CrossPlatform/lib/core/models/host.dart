import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

enum LoginMethod {
  automatic('automatic'),
  password('password'),
  key('key');

  const LoginMethod(this.rawValue);
  final String rawValue;

  static LoginMethod fromRaw(String? raw) {
    return LoginMethod.values.firstWhere(
      (m) => m.rawValue == raw,
      orElse: () => LoginMethod.automatic,
    );
  }
}

class RelayHost {
  const RelayHost({
    required this.id,
    required this.name,
    required this.group,
    this.address = '',
    this.user = '',
    this.port = '',
    this.custom = false,
    this.login,
    this.identity,
    this.secretId,
    this.overrides,
    this.isDemo = false,
  });

  final String id;
  final String name;
  final String group;
  final String address;
  final String user;
  final String port;
  final bool custom;
  final LoginMethod? login;
  final String? identity;
  final String? secretId;
  final bool? overrides;
  final bool isDemo;

  LoginMethod get effectiveLogin => login ?? LoginMethod.automatic;

  String get effectiveHost => address.isEmpty ? id : address;

  int get effectivePort {
    final parsed = int.tryParse(port);
    if (parsed != null && parsed >= 1 && parsed <= 65535) {
      return parsed;
    }
    return 22;
  }

  String get endpoint {
    final userPart = user.isEmpty ? '' : '$user@';
    final hostPart = address.isEmpty ? id : address;
    final portPart = (port.isEmpty || port == '22') ? '' : ':$port';
    return '$userPart$hostPart$portPart';
  }

  bool get valid {
    final addressOk = isSafe(address) || (!custom && address.isEmpty);
    final userOk = user.isEmpty || isSafe(user);
    final parsedPort = int.tryParse(port) ?? 0;
    final portOk = port.isEmpty || (parsedPort >= 1 && parsedPort <= 65535);
    return addressOk && userOk && portOk;
  }

  static final RegExp _safePattern = RegExp(r'^[\p{L}\p{N}.\-_:]+$', unicode: true);

  /// Matches macOS Relay 1.8.7 `Host.safe(_:)`:
  /// Non-empty, not `.` or `..`, no leading `-`, UTF-8 <= 255 bytes,
  /// only Unicode alphanumerics plus `.`, `-`, `_`, `:`.
  static bool isSafe(String value) {
    if (value.isEmpty || value == '.' || value == '..' || value.startsWith('-')) {
      return false;
    }
    if (utf8.encode(value).length > 255) {
      return false;
    }
    return _safePattern.hasMatch(value);
  }

  bool sameDestination(RelayHost other) {
    return id == other.id &&
        address == other.address &&
        user == other.user &&
        port == other.port;
  }

  /// SHA-256 destination fingerprint matching `UpdateSessions.Tab.fingerprint(_:)`.
  String destinationFingerprint() {
    final fields = [id, address, user, port, custom ? 'custom' : 'imported'];
    final digest = sha256.convert(utf8.encode(fields.join('\x00')));
    return base64Encode(digest.bytes);
  }

  bool matches(String search) {
    if (search.isEmpty) return true;
    final q = search.toLowerCase();
    return id.toLowerCase().contains(q) ||
        name.toLowerCase().contains(q) ||
        address.toLowerCase().contains(q) ||
        user.toLowerCase().contains(q) ||
        group.toLowerCase().contains(q) ||
        port.toLowerCase().contains(q);
  }

  /// Natural name comparison matching `Host.orderedByName` (`localizedStandardCompare`).
  static int compareByName(RelayHost a, RelayHost b) {
    final cmp = _naturalCompare(a.name.toLowerCase(), b.name.toLowerCase());
    return cmp != 0 ? cmp : a.id.compareTo(b.id);
  }

  static final RegExp _chunkPattern = RegExp(r'(\d+|\D+)');

  static int _naturalCompare(String a, String b) {
    final ma = _chunkPattern.allMatches(a).map((m) => m.group(0)!).toList();
    final mb = _chunkPattern.allMatches(b).map((m) => m.group(0)!).toList();
    final len = ma.length < mb.length ? ma.length : mb.length;
    for (var i = 0; i < len; i++) {
      final na = int.tryParse(ma[i]);
      final nb = int.tryParse(mb[i]);
      final diff = (na != null && nb != null)
          ? na.compareTo(nb)
          : ma[i].compareTo(mb[i]);
      if (diff != 0) return diff;
    }
    return ma.length.compareTo(mb.length);
  }

  RelayHost copyWith({
    String? id,
    String? name,
    String? group,
    String? address,
    String? user,
    String? port,
    bool? custom,
    LoginMethod? login,
    String? identity,
    String? secretId,
    bool? overrides,
    bool? isDemo,
  }) {
    return RelayHost(
      id: id ?? this.id,
      name: name ?? this.name,
      group: group ?? this.group,
      address: address ?? this.address,
      user: user ?? this.user,
      port: port ?? this.port,
      custom: custom ?? this.custom,
      login: login ?? this.login,
      identity: identity ?? this.identity,
      secretId: secretId ?? this.secretId,
      overrides: overrides ?? this.overrides,
      isDemo: isDemo ?? this.isDemo,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'group': group,
        'address': address,
        'user': user,
        'port': port,
        'custom': custom,
        if (login != null) 'login': login!.rawValue,
        if (identity != null) 'identity': identity,
        if (secretId != null) 'secretId': secretId,
        if (overrides != null) 'overrides': overrides,
        if (isDemo) 'isDemo': true,
      };

  factory RelayHost.fromJson(Map<String, dynamic> json) {
    return RelayHost(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      group: json['group'] as String? ?? 'SSH',
      address: json['address'] as String? ?? '',
      user: json['user'] as String? ?? '',
      port: json['port'] as String? ?? '',
      custom: json['custom'] as bool? ?? false,
      login: json['login'] != null ? LoginMethod.fromRaw(json['login'] as String?) : null,
      identity: json['identity'] as String?,
      secretId: json['secretId'] as String?,
      overrides: json['overrides'] as bool?,
      isDemo: json['isDemo'] as bool? ?? false,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RelayHost &&
          id == other.id &&
          name == other.name &&
          group == other.group &&
          address == other.address &&
          user == other.user &&
          port == other.port &&
          custom == other.custom &&
          login == other.login &&
          identity == other.identity &&
          secretId == other.secretId &&
          overrides == other.overrides &&
          isDemo == other.isDemo;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        group,
        address,
        user,
        port,
        custom,
        login,
        identity,
        secretId,
        overrides,
        isDemo,
      );
}

/// Parses OpenSSH `~/.ssh/config` (and `%USERPROFILE%\.ssh\config` on Windows)
/// identically to macOS Relay 1.8.7 `HostReader`.
class HostReader {
  HostReader({Directory? folder, String? homeDirectory})
      : homeDirectory = homeDirectory ?? defaultHomeDirectory(),
        folder = folder ?? Directory(p.join(homeDirectory ?? defaultHomeDirectory(), '.ssh'));

  final String homeDirectory;
  final Directory folder;
  final Set<String> _seen = {};
  final Set<String> _names = {};

  static String defaultHomeDirectory() {
    if (Platform.isWindows) {
      return Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'] ??
          '';
    }
    return Platform.environment['HOME'] ?? '';
  }

  List<RelayHost> load() {
    _seen.clear();
    _names.clear();
    final configFile = File(p.join(folder.path, 'config'));
    return _readFile(configFile, group: 'SSH', depth: 0);
  }

  /// Parses raw SSH config text without hitting disk (useful for tests & pasted configs).
  List<RelayHost> parseText(String content, {String group = 'SSH'}) {
    _seen.clear();
    _names.clear();
    return _parseLines(content, group: group, depth: 0);
  }

  /// Tokenizes a single SSH config line identically to Swift `HostReader.tokenize(_:)`:
  /// supports single/double quotes with embedded spaces, `#` comments outside quotes,
  /// and `Key=Value` syntax.
  static List<String> tokenize(String line) {
    final tokens = <String>[];
    final current = StringBuffer();
    String? quote;
    var hasToken = false;

    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (quote != null) {
        if (ch == quote) {
          quote = null;
        } else {
          current.write(ch);
        }
        continue;
      }
      if (ch == '#') {
        break;
      }
      if (ch == '"' || ch == "'") {
        quote = ch;
        hasToken = true;
        continue;
      }
      if (_isWhitespace(ch) || (tokens.isEmpty && ch == '=')) {
        if (hasToken) {
          tokens.add(current.toString());
          current.clear();
          hasToken = false;
        }
        continue;
      }
      if (tokens.length == 1 && !hasToken && ch == '=') {
        continue;
      }
      current.write(ch);
      hasToken = true;
    }
    if (hasToken) {
      tokens.add(current.toString());
    }
    return tokens;
  }

  static bool _isWhitespace(String ch) =>
      ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n';

  String expandTilde(String rawPath) {
    if (rawPath == '~') return homeDirectory;
    if (rawPath.startsWith('~/') || rawPath.startsWith(r'~\')) {
      if (homeDirectory.isEmpty) return rawPath;
      final rest = rawPath.substring(2);
      if (homeDirectory.startsWith('/') && !homeDirectory.contains(r'\')) {
        return p.posix.join(homeDirectory, rest.replaceAll(r'\', '/'));
      }
      return p.join(homeDirectory, rest);
    }
    return rawPath;
  }

  List<File> _resolveIncludes(String token) {
    final expanded = expandTilde(token);
    final full = p.isAbsolute(expanded)
        ? expanded
        : p.join(folder.path, expanded);
    if (!full.contains('*') && !full.contains('?')) {
      final f = File(full);
      return f.existsSync() ? [f] : const [];
    }
    final dirPath = p.dirname(full);
    final pattern = p.basename(full);
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return const [];
    final regex = _globToRegExp(pattern);
    final matched = <File>[];
    try {
      for (final entity in dir.listSync(followLinks: true)) {
        if (entity is File && regex.hasMatch(p.basename(entity.path))) {
          matched.add(entity);
        }
      }
    } catch (_) {
      return const [];
    }
    matched.sort((a, b) => a.path.compareTo(b.path));
    return matched;
  }

  static RegExp _globToRegExp(String glob) {
    final sb = StringBuffer('^');
    for (var i = 0; i < glob.length; i++) {
      final ch = glob[i];
      if (ch == '*') {
        sb.write('.*');
      } else if (ch == '?') {
        sb.write('.');
      } else {
        sb.write(RegExp.escape(ch));
      }
    }
    sb.write(r'$');
    return RegExp(sb.toString());
  }

  List<RelayHost> _readFile(File file, {required String group, required int depth}) {
    if (depth >= 16 || !file.existsSync()) return const [];
    String canonical;
    try {
      canonical = file.resolveSymbolicLinksSync();
    } catch (_) {
      canonical = file.absolute.path;
    }
    if (!_seen.add(canonical)) return const [];
    String data;
    try {
      data = file.readAsStringSync();
    } catch (_) {
      return const [];
    }
    return _parseLines(data, group: group, depth: depth);
  }

  List<RelayHost> _parseLines(String data, {required String group, required int depth}) {
    final items = <RelayHost>[];
    var active = <int>[];
    var section = group;
    var desc = '';

    for (final rawLine in const LineSplitter().convert(data)) {
      final value = rawLine.trim();
      if (value.startsWith('# @group ')) {
        section = value.substring(9);
        if (section.contains('（')) {
          section = section.split('（').last.replaceAll('）', '');
        }
        desc = '';
        active = [];
        continue;
      }
      if (value.startsWith('# @desc ')) {
        desc = value.substring(8);
        continue;
      }
      final parts = tokenize(value);
      if (parts.length < 2 || parts[1].isEmpty) continue;
      final key = parts[0].toLowerCase();
      final arg = parts[1];
      switch (key) {
        case 'include':
          active = [];
          desc = '';
          for (final token in parts.skip(1)) {
            if (token.isEmpty) continue;
            for (final child in _resolveIncludes(token)) {
              final childGroup = p.basenameWithoutExtension(child.path);
              items.addAll(_readFile(child, group: childGroup, depth: depth + 1));
            }
          }
          break;
        case 'host':
          active = [];
          for (final alias in parts.skip(1)) {
            if (RelayHost.isSafe(alias) && _names.add(alias.toLowerCase())) {
              active.add(items.length);
              items.add(
                RelayHost(
                  id: alias,
                  name: desc.isEmpty ? alias : desc,
                  group: section,
                ),
              );
            }
          }
          desc = '';
          break;
        case 'match':
          active = [];
          desc = '';
          break;
        case 'hostname':
          for (final idx in active) {
            if (items[idx].address.isEmpty) {
              items[idx] = items[idx].copyWith(address: arg);
            }
          }
          break;
        case 'identityfile':
          for (final idx in active) {
            if (items[idx].identity == null) {
              items[idx] = items[idx].copyWith(identity: expandTilde(arg));
            }
          }
          break;
        case 'user':
          for (final idx in active) {
            if (items[idx].user.isEmpty) {
              items[idx] = items[idx].copyWith(user: arg);
            }
          }
          break;
        case 'port':
          for (final idx in active) {
            if (items[idx].port.isEmpty) {
              items[idx] = items[idx].copyWith(port: arg);
            }
          }
          break;
        default:
          break;
      }
    }
    return items;
  }
}
