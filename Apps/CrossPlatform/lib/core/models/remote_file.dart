import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

class RemoteEntry {
  const RemoteEntry({
    required this.name,
    required this.kind,
    required this.size,
    required this.modified,
  });

  final String name;
  final String kind;
  final int size;
  final int modified;

  bool get isFolder => kind == 'folder';
  bool get isFile => kind == 'file';
  bool get isSupported => isFolder || isFile;

  factory RemoteEntry.fromJson(Map<String, dynamic> json) {
    return RemoteEntry(
      name: json['name'] as String? ?? '',
      kind: json['kind'] as String? ?? 'other',
      size: (json['size'] as num?)?.toInt() ?? 0,
      modified: (json['modified'] as num?)?.toInt() ?? 0,
    );
  }
}

class RemoteListing {
  const RemoteListing({
    required this.path,
    required this.after,
    required this.fallback,
    required this.entries,
  });

  final String path;
  final String after;
  final bool fallback;
  final List<RemoteEntry> entries;

  factory RemoteListing.fromJson(Map<String, dynamic> json) {
    final rawEntries = (json['entries'] as List<dynamic>?) ?? const [];
    return RemoteListing(
      path: json['path'] as String? ?? '/',
      after: json['after'] as String? ?? '',
      fallback: json['fallback'] as bool? ?? false,
      entries: rawEntries
          .whereType<Map<String, dynamic>>()
          .map(RemoteEntry.fromJson)
          .toList(),
    );
  }
}

enum PreviewKind {
  html('html'),
  image('image'),
  svg('svg'),
  pdf('pdf'),
  text('text'),
  quick('quick');

  const PreviewKind(this.rawValue);
  final String rawValue;

  static const int maxPreviewBytes = 32 * 1024 * 1024;
  static const int maxTextPreviewBytes = 2 * 1024 * 1024;
  static const int maxImagePixels = 64000000;

  /// Matches macOS Relay 1.8.7 `RemotePreview.maxImagePixels` (64M pixels) without overflow.
  static bool isAllowedImageDimensions(int width, int height) {
    if (width <= 0 || height <= 0) return false;
    return width <= (maxImagePixels ~/ height);
  }

  /// Extracts `(width, height)` from common image headers (PNG, GIF, BMP, JPEG, WebP)
  /// before decoding full pixel buffers, defending against pixel-bomb images.
  static (int, int)? readImageDimensions(Uint8List bytes) {
    // PNG: 8-byte signature + IHDR length(4) + 'IHDR'(4) + width(4 BE) + height(4 BE)
    if (bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[12] == 0x49 &&
        bytes[13] == 0x48 &&
        bytes[14] == 0x44 &&
        bytes[15] == 0x52) {
      final w = (bytes[16] << 24) |
          (bytes[17] << 16) |
          (bytes[18] << 8) |
          bytes[19];
      final h = (bytes[20] << 24) |
          (bytes[21] << 16) |
          (bytes[22] << 8) |
          bytes[23];
      return (w, h);
    }
    // GIF87a / GIF89a: width(2 LE) at 6..7, height(2 LE) at 8..9
    if (bytes.length >= 10 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      final w = bytes[6] | (bytes[7] << 8);
      final h = bytes[8] | (bytes[9] << 8);
      return (w, h);
    }
    // BMP: 'BM' + DIB header
    if (bytes.length >= 26 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      final dib = bytes[14] |
          (bytes[15] << 8) |
          (bytes[16] << 16) |
          (bytes[17] << 24);
      if (dib == 12 && bytes.length >= 22) {
        final w = bytes[18] | (bytes[19] << 8);
        final h = bytes[20] | (bytes[21] << 8);
        return (w, h);
      }
      if (dib >= 40) {
        final bd = ByteData.sublistView(bytes, 18, 26);
        final w = bd.getInt32(0, Endian.little).abs();
        final h = bd.getInt32(4, Endian.little).abs();
        return (w, h);
      }
    }
    // WebP: RIFF....WEBP
    if (bytes.length >= 30 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      final chunk = ascii.decode(bytes.sublist(12, 16), allowInvalid: true);
      if (chunk == 'VP8X' && bytes.length >= 30) {
        final w = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
        final h = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
        return (w, h);
      }
      if (chunk == 'VP8L' && bytes.length >= 25) {
        final bits = bytes[21] |
            (bytes[22] << 8) |
            (bytes[23] << 16) |
            (bytes[24] << 24);
        final w = (bits & 0x3FFF) + 1;
        final h = ((bits >> 14) & 0x3FFF) + 1;
        return (w, h);
      }
      if (chunk == 'VP8 ' && bytes.length >= 30) {
        final w = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
        final h = (bytes[28] | (bytes[29] << 8)) & 0x3FFF;
        return (w, h);
      }
    }
    // JPEG: scan SOF0..SOF3, SOF5..SOF7, SOF9..SOF11, SOF13..SOF15 markers
    if (bytes.length >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      var i = 2;
      while (i + 3 < bytes.length) {
        if (bytes[i] != 0xFF) {
          i++;
          continue;
        }
        while (i < bytes.length && bytes[i] == 0xFF) {
          i++;
        }
        if (i >= bytes.length) break;
        final marker = bytes[i++];
        if (marker == 0xD8 || marker == 0xD9 || marker == 0x01) continue;
        if (i + 1 >= bytes.length) break;
        final segLen = (bytes[i] << 8) | bytes[i + 1];
        if (segLen < 2) break;
        final isSof = (marker >= 0xC0 && marker <= 0xC3) ||
            (marker >= 0xC5 && marker <= 0xC7) ||
            (marker >= 0xC9 && marker <= 0xCB) ||
            (marker >= 0xCD && marker <= 0xCF);
        if (isSof && i + 8 < bytes.length) {
          final h = (bytes[i + 3] << 8) | bytes[i + 4];
          final w = (bytes[i + 5] << 8) | bytes[i + 6];
          return (w, h);
        }
        i += segLen;
      }
    }
    return null;
  }

  static bool isImageWithinPixelLimit(Uint8List bytes) {
    final dims = readImageDimensions(bytes);
    if (dims == null) return true;
    return isAllowedImageDimensions(dims.$1, dims.$2);
  }

  static const Set<String> _htmlExts = {'htm', 'html', 'xhtml', 'shtml'};
  static const Set<String> _imageExts = {
    'png',
    'apng',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'tif',
    'tiff',
    'heif',
    'heic',
    'avif',
    'bmp',
    'ico',
    'icns',
    'jfif',
    'jpe',
    'jp2',
    'psd',
  };
  static const Set<String> _quickExts = {
    'doc',
    'docx',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'rtf',
    'pages',
    'numbers',
    'key',
    'mp3',
    'm4a',
    'wav',
    'aac',
    'aiff',
    'mov',
    'm4v',
    'mp4',
  };
  static const Set<String> _textExts = {
    'txt',
    'md',
    'markdown',
    'json',
    'jsonl',
    'csv',
    'tsv',
    'log',
    'yaml',
    'yml',
    'xml',
    'ini',
    'toml',
    'conf',
    'sql',
    'swift',
    'js',
    'jsx',
    'ts',
    'tsx',
    'css',
    'rs',
    'go',
    'py',
    'sh',
    'java',
    'c',
    'cpp',
    'h',
    'rb',
    'php',
  };

  static String _extension(String filePath) {
    final ext = p.posix.extension(filePath);
    if (ext.isEmpty) return '';
    return ext.substring(1).toLowerCase();
  }

  /// Matches macOS Relay 1.8.7 `RemotePreview.kind(_:)`.
  static PreviewKind? fromPath(String filePath) {
    final ext = _extension(filePath);
    if (_htmlExts.contains(ext)) return PreviewKind.html;
    if (ext == 'svg') return PreviewKind.svg;
    if (_imageExts.contains(ext)) return PreviewKind.image;
    if (ext == 'pdf') return PreviewKind.pdf;
    if (_quickExts.contains(ext)) return PreviewKind.quick;
    if (_textExts.contains(ext)) return PreviewKind.text;
    return null;
  }

  /// Matches macOS Relay 1.8.7 `RemotePreview.detect(_:path:)`:
  /// Plain-text extension takes priority over content sniffing so `.txt`/`.md`/`.json`
  /// files containing `<html>` or `<svg>` still preview safely as plain text.
  static PreviewKind? detect(Uint8List prefix, String filePath) {
    if (fromPath(filePath) == PreviewKind.text) return PreviewKind.text;
    final slice = prefix.length > 4096 ? prefix.sublist(0, 4096) : prefix;
    final decoded = utf8.decode(slice, allowMalformed: true).toLowerCase();
    final start = decoded.replaceFirst(RegExp(r'^[\s\uFEFF]+'), '');
    if (start.startsWith('%pdf-')) return PreviewKind.pdf;
    if (start.startsWith('<svg') ||
        (start.startsWith('<?xml') && start.contains('<svg'))) {
      return PreviewKind.svg;
    }
    const htmlPrefixes = [
      '<!doctype html',
      '<html',
      '<head',
      '<body',
      '<meta ',
      '<title>',
    ];
    if (htmlPrefixes.any(start.startsWith) ||
        (start.startsWith('<!--') && start.contains('<html'))) {
      return PreviewKind.html;
    }
    if (_isImageMagic(slice)) return PreviewKind.image;
    return fromPath(filePath);
  }

  static bool _isImageMagic(Uint8List h) {
    if (h.length >= 8 &&
        h[0] == 0x89 &&
        h[1] == 0x50 &&
        h[2] == 0x4E &&
        h[3] == 0x47 &&
        h[4] == 0x0D &&
        h[5] == 0x0A &&
        h[6] == 0x1A &&
        h[7] == 0x0A) {
      return true; // PNG
    }
    if (h.length >= 3 && h[0] == 0xFF && h[1] == 0xD8 && h[2] == 0xFF) {
      return true; // JPEG
    }
    if (h.length >= 6) {
      final s6 = ascii.decode(h.sublist(0, 6), allowInvalid: true);
      if (s6 == 'GIF87a' || s6 == 'GIF89a') return true;
    }
    if (h.length >= 12) {
      final riff = ascii.decode(h.sublist(0, 4), allowInvalid: true);
      final webp = ascii.decode(h.sublist(8, 12), allowInvalid: true);
      if (riff == 'RIFF' && webp == 'WEBP') return true;
    }
    if (h.length >= 4) {
      if ((h[0] == 0x49 && h[1] == 0x49 && h[2] == 0x2A && h[3] == 0x00) ||
          (h[0] == 0x4D && h[1] == 0x4D && h[2] == 0x00 && h[3] == 0x2A)) {
        return true; // TIFF
      }
      if (h[0] == 0x00 && h[1] == 0x00 && h[2] == 0x01 && h[3] == 0x00) {
        return true; // ICO
      }
    }
    if (h.length >= 18 &&
        h[0] == 0x42 &&
        h[1] == 0x4D &&
        h[6] == 0 &&
        h[7] == 0 &&
        h[8] == 0 &&
        h[9] == 0) {
      final dibSize =
          h[14] | (h[15] << 8) | (h[16] << 16) | (h[17] << 24);
      if (const {12, 40, 52, 56, 64, 108, 124}.contains(dibSize)) {
        return true; // BMP
      }
    }
    if (h.length >= 12) {
      final ftyp = ascii.decode(h.sublist(4, 8), allowInvalid: true);
      if (ftyp == 'ftyp') {
        final brand = ascii.decode(h.sublist(8, 12), allowInvalid: true);
        if (const {'heic', 'heix', 'hevc', 'mif1', 'msf1', 'avif', 'avis'}
            .contains(brand)) {
          return true;
        }
      }
    }
    return false;
  }
}

class RemotePreviewPayload {
  const RemotePreviewPayload({
    required this.remotePath,
    required this.kind,
    required this.bytes,
    this.text,
    this.version,
  });

  final String remotePath;
  final PreviewKind kind;
  final Uint8List bytes;
  final String? text;
  final String? version;

  String get fileName => p.posix.basename(remotePath);
}

/// Parses clickable file paths from terminal lines identically to macOS Relay 1.8.7
/// `TerminalFilePath.parse(_:explicit:)`.
class TerminalFilePath {
  static final RegExp tokens = RegExp(
    r'''(?:"([^"]+)"|'([^']+)'|`([^`]+)`|[^\s\[\]<>(){}「」【】（）。，、；：“”"'`]+)''',
  );

  static const Set<String> knownExtensions = {
    'dmg',
    'zip',
    'tar',
    'gz',
    'tgz',
    '7z',
    'rar',
    'pdf',
    'doc',
    'docx',
    'xlsx',
    'xls',
    'csv',
    'ppt',
    'pptx',
    'txt',
    'md',
    'json',
    'mp4',
    'mov',
    'mp3',
    'svg',
  };

  static const String _trailingPunctuation = '，。；、.,;！？」）】';
  static final RegExp _lineColSuffix = RegExp(r':[0-9]+(?:[:-][0-9]+)?:?$');

  static String? parse(String raw, {bool explicit = false}) {
    var path = raw;
    if (path.toLowerCase().startsWith('file://')) {
      if (path.contains('%00') || path.toLowerCase().contains('%00')) {
        return null;
      }
      Uri? uri;
      try {
        uri = Uri.parse(path);
      } catch (_) {
        return null;
      }
      if (uri.scheme.toLowerCase() != 'file') return null;
      final host = uri.host;
      if (host.isNotEmpty && host.toLowerCase() != 'localhost') return null;
      try {
        path = Uri.decodeComponent(uri.path);
      } catch (_) {
        return null;
      }
    } else {
      if (path.contains('://') || path.startsWith('//')) return null;
      if (!explicit) {
        while (path.isNotEmpty &&
            _trailingPunctuation.contains(path[path.length - 1])) {
          path = path.substring(0, path.length - 1);
        }
        path = path.replaceFirst(_lineColSuffix, '');
      }
    }

    if (path.isEmpty ||
        path == '/' ||
        utf8.encode(path).length > 8192 ||
        path.contains(':') ||
        path.startsWith('-')) {
      return null;
    }
    for (final rune in path.runes) {
      if ((rune >= 0x00 && rune <= 0x1F) || (rune >= 0x7F && rune <= 0x9F)) {
        return null;
      }
    }

    final extRaw = p.posix.extension(path);
    final ext = extRaw.isEmpty ? '' : extRaw.substring(1).toLowerCase();

    if (path.startsWith('~/') ||
        path.startsWith('/') ||
        path.startsWith('./') ||
        path.startsWith('../') ||
        (path.contains('/') && ext.isNotEmpty) ||
        knownExtensions.contains(ext) ||
        PreviewKind.fromPath(path) != null) {
      return path;
    }
    return null;
  }

  /// Resolves a file path from an optional link and terminal [row] at [offset],
  /// matching macOS Relay `TerminalFilePath.resolve(_:)`.
  static String? resolve({
    String? link,
    bool explicit = false,
    required String row,
    required int offset,
    List<String> previousRows = const [],
    bool isDimOrItalic = false,
  }) {
    if (isThinkingContext(
      row,
      previousRows: previousRows,
      isDimOrItalic: isDimOrItalic,
    )) {
      return null;
    }
    if (link != null && (explicit || link.contains('://'))) {
      return parse(link, explicit: explicit);
    }
    for (final match in tokens.allMatches(row)) {
      if (offset >= match.start && offset < match.end) {
        for (var i = 1; i <= match.groupCount; i++) {
          final group = match.group(i);
          if (group != null) {
            final parsed = parse(group);
            if (parsed != null) return parsed;
          }
        }
        final full = match.group(0);
        if (full != null) {
          final parsed = parse(full);
          if (parsed != null) return parsed;
        }
      }
    }
    return link != null ? parse(link) : null;
  }

  /// Convenience helper for tapping inside a terminal [row] without an explicit OSC 8 link.
  static String? resolveInRow(
    String row,
    int offset, {
    List<String> previousRows = const [],
    bool isDimOrItalic = false,
  }) =>
      resolve(
        row: row,
        offset: offset,
        previousRows: previousRows,
        isDimOrItalic: isDimOrItalic,
      );

  static const Set<int> _thinkingMarkerRunes = {
    0x2022, // •
    0x25E6, // ◦
    0x2023, // ‣
    0x2219, // ∙
    0x00B7, // ·
    0x25B8, // ▸
    0x25BE, // ▾
    0x25B6, // ▶
    0x25BC, // ▼
    0x25B7, // ▷
    0x25BD, // ▽
    0x002A, // *
    0x2733, // ✳
    0x273B, // ✻
    0x273D, // ✽
    0x2736, // ✶
    0x2722, // ✢
    0x25CF, // ●
    0x23FA, // ⏺
  };

  static const List<String> _directToolTreePrefixes = [
    '└ ',
    '├ ',
    '⎿ ',
    '╰ ',
  ];

  static const Set<String> _directToolTreeExact = {'├', '└', '⎿'};

  static const List<String> _toolHeaderVerbs = [
    'read ',
    'read(',
    'searched ',
    'searched(',
    'edited ',
    'edited(',
    'edit(',
    'ran ',
    'ran(',
    'used ',
    'used(',
    'write(',
    'grep(',
    'glob(',
    'bash(',
  ];

  /// Detects whether a terminal [row] sits in an LLM thinking / reasoning /
  /// tool-trace layer so file paths inside collapsed or expanded thought
  /// summaries do not trigger file previews. Matches macOS `TerminalFilePath.isThinkingContext`.
  static bool isThinkingContext(
    String row, {
    List<String> previousRows = const [],
    bool isDimOrItalic = false,
  }) {
    if (isDimOrItalic) return true;
    if (_isDirectToolTreeLine(row) || _isThinkingBlockHeader(row)) return true;
    if (_isThinkingBarLine(row)) {
      return _hasThinkingAncestor(previousRows, previousRows.length);
    }
    final rowIndent = _leadingIndent(row);
    if (rowIndent <= 0 || previousRows.isEmpty) return false;

    var consecutiveBlanks = 0;
    for (var i = previousRows.length - 1; i >= 0; i--) {
      final prev = previousRows[i];
      if (prev.trim().isEmpty) {
        consecutiveBlanks += 1;
        if (consecutiveBlanks > 2) return false;
        continue;
      }
      consecutiveBlanks = 0;
      final prevIndent = _leadingIndent(prev);
      if (prevIndent < rowIndent) {
        if (_isThinkingBlockHeader(prev) || _isDirectToolTreeLine(prev)) {
          return true;
        }
        if (_isThinkingBarLine(prev)) {
          return _hasThinkingAncestor(previousRows, i);
        }
        return false;
      }
      if (_isShellPromptLine(prev)) {
        return false;
      }
    }
    return false;
  }

  static int _leadingIndent(String row) {
    var count = 0;
    for (final rune in row.runes) {
      if (rune == 0x20) {
        count += 1;
      } else if (rune == 0x09) {
        count += 4;
      } else {
        break;
      }
    }
    return count;
  }

  static String _trimLeadingSpacesAndTabs(String row) {
    var i = 0;
    while (i < row.length && (row.codeUnitAt(i) == 0x20 || row.codeUnitAt(i) == 0x09)) {
      i++;
    }
    return row.substring(i);
  }

  static bool _isThinkingMarkerRune(int rune) {
    if (rune >= 0x2800 && rune <= 0x28FF) return true;
    return _thinkingMarkerRunes.contains(rune);
  }

  static (bool, String) _stripLeadingMarker(String trimmed) {
    if (trimmed.isEmpty) return (false, trimmed);
    final firstRune = trimmed.runes.first;
    if (!_isThinkingMarkerRune(firstRune)) return (false, trimmed);
    final firstLen = firstRune > 0xFFFF ? 2 : 1;
    final rest = _trimLeadingSpacesAndTabs(trimmed.substring(firstLen));
    return (true, rest);
  }

  static bool _isDirectToolTreeLine(String row) {
    final trimmed = _trimLeadingSpacesAndTabs(row);
    for (final prefix in _directToolTreePrefixes) {
      if (trimmed.startsWith(prefix)) return true;
    }
    return _directToolTreeExact.contains(trimmed);
  }

  static bool _isThinkingBarLine(String row) {
    final trimmed = _trimLeadingSpacesAndTabs(row);
    if (trimmed != '│' && !trimmed.startsWith('│ ')) return false;
    final rest = trimmed.substring(1);
    if (rest.contains('│') || rest.contains('├──') || rest.contains('└──')) {
      return false;
    }
    return true;
  }

  static bool _hasThinkingAncestor(List<String> previousRows, int endExclusive) {
    var consecutiveBlanks = 0;
    for (var i = endExclusive - 1; i >= 0; i--) {
      final prev = previousRows[i];
      if (prev.trim().isEmpty) {
        consecutiveBlanks += 1;
        if (consecutiveBlanks > 2) return false;
        continue;
      }
      consecutiveBlanks = 0;
      if (_isShellPromptLine(prev)) return false;
      if (_isThinkingBlockHeader(prev) || _isDirectToolTreeLine(prev)) {
        return true;
      }
      if (_isThinkingBarLine(prev) || _leadingIndent(prev) > 0) {
        continue;
      }
      return false;
    }
    return false;
  }

  static bool _isThinkingBlockHeader(String row) {
    final trimmed = _trimLeadingSpacesAndTabs(row);
    if (trimmed.isEmpty) return false;
    final (hadMarker, body) = _stripLeadingMarker(trimmed);
    final lower = body.toLowerCase();

    if (lower.startsWith('thought for ') ||
        lower == 'thought' ||
        lower.startsWith('thought (') ||
        lower.startsWith('thought:')) {
      return true;
    }
    if (lower.startsWith('thinking')) {
      final tail = lower.substring('thinking'.length);
      if (tail.isEmpty || ' .…(:-—'.contains(tail[0])) {
        return true;
      }
    }
    if (body.startsWith('已思考') ||
        body.startsWith('思考中') ||
        body.startsWith('思考过程') ||
        body.startsWith('正在思考')) {
      return true;
    }

    if (!hadMarker) return false;
    if (lower == 'explored' ||
        lower.startsWith('explored ') ||
        lower.startsWith('explored(')) {
      return true;
    }
    for (final verb in _toolHeaderVerbs) {
      if (lower.startsWith(verb)) return true;
    }
    return false;
  }

  static bool _isShellPromptLine(String row) {
    final trimmed = _trimLeadingSpacesAndTabs(row);
    return trimmed.startsWith(r'$ ') ||
        trimmed.startsWith('% ') ||
        trimmed.startsWith('❯ ');
  }
}
