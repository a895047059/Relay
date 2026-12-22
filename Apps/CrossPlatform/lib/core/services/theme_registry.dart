import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:xterm/xterm.dart' as xterm;

class RelayChromeColors {
  const RelayChromeColors({
    required this.surface,
    required this.sidebar,
    required this.card,
    required this.ink,
    required this.quiet,
    required this.accent,
    required this.jade,
    required this.lineOpacity,
    required this.selectionOpacity,
  });

  final Color surface;
  final Color sidebar;
  final Color card;
  final Color ink;
  final Color quiet;
  final Color accent;
  final Color jade;
  final double lineOpacity;
  final double selectionOpacity;

  Color get line => ink.withValues(alpha: lineOpacity);
  Color get selection => accent.withValues(alpha: selectionOpacity);

  factory RelayChromeColors.fromJson(Map<String, dynamic> json) {
    return RelayChromeColors(
      surface: RelayThemeSpec.parseHex(json['surface'] as String),
      sidebar: RelayThemeSpec.parseHex(json['sidebar'] as String),
      card: RelayThemeSpec.parseHex(json['card'] as String),
      ink: RelayThemeSpec.parseHex(json['ink'] as String),
      quiet: RelayThemeSpec.parseHex(json['quiet'] as String),
      accent: RelayThemeSpec.parseHex(json['accent'] as String),
      jade: RelayThemeSpec.parseHex(json['jade'] as String),
      lineOpacity: (json['lineOpacity'] as num).toDouble(),
      selectionOpacity: (json['selectionOpacity'] as num).toDouble(),
    );
  }
}

class RelayThemeSpec {
  const RelayThemeSpec({
    required this.id,
    required this.name,
    required this.localizedKey,
    required this.dark,
    required this.background,
    required this.foreground,
    required this.cursor,
    required this.selection,
    required this.selectedText,
    required this.palette,
    required this.chrome,
  });

  final String id;
  final String name;
  final String localizedKey;
  final bool dark;
  final Color background;
  final Color foreground;
  final Color cursor;
  final Color selection;
  final Color selectedText;
  final List<Color> palette;
  final RelayChromeColors chrome;

  static Color parseHex(String hex) {
    final clean = hex.startsWith('#') ? hex.substring(1) : hex;
    final value = int.parse(clean, radix: 16);
    return Color(0xFF000000 | value);
  }

  factory RelayThemeSpec.fromJson(Map<String, dynamic> json) {
    final rawPalette = (json['palette'] as List<dynamic>).cast<String>();
    return RelayThemeSpec(
      id: json['id'] as String,
      name: json['name'] as String,
      localizedKey: json['localizedKey'] as String? ?? json['name'] as String,
      dark: json['dark'] as bool? ?? false,
      background: parseHex(json['background'] as String),
      foreground: parseHex(json['foreground'] as String),
      cursor: parseHex(json['cursor'] as String),
      selection: parseHex(json['selection'] as String),
      selectedText: parseHex(json['selectedText'] as String),
      palette: rawPalette.map(parseHex).toList(),
      chrome: RelayChromeColors.fromJson(
        json['chrome'] as Map<String, dynamic>,
      ),
    );
  }

  xterm.TerminalTheme toXtermTheme() {
    Color c(int i) => i < palette.length ? palette[i] : foreground;
    return xterm.TerminalTheme(
      cursor: cursor,
      selection: selection.withValues(alpha: dark ? 0.55 : 0.65),
      foreground: foreground,
      background: background,
      black: c(0),
      red: c(1),
      green: c(2),
      yellow: c(3),
      blue: c(4),
      magenta: c(5),
      cyan: c(6),
      white: c(7),
      brightBlack: c(8),
      brightRed: c(9),
      brightGreen: c(10),
      brightYellow: c(11),
      brightBlue: c(12),
      brightMagenta: c(13),
      brightCyan: c(14),
      brightWhite: c(15),
      searchHitBackground: c(3).withValues(alpha: 0.45),
      searchHitBackgroundCurrent: chrome.accent.withValues(alpha: 0.65),
      searchHitForeground: selectedText,
    );
  }

  ThemeData toMaterialTheme() {
    final brightness = dark ? Brightness.dark : Brightness.light;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: chrome.accent,
      onPrimary: Colors.white,
      secondary: chrome.jade,
      onSecondary: Colors.white,
      error: palette.length > 1 ? palette[1] : Colors.red,
      onError: Colors.white,
      surface: chrome.surface,
      onSurface: chrome.ink,
      surfaceContainerHighest: chrome.card,
      outline: chrome.line,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: chrome.surface,
      cardColor: chrome.card,
      dividerColor: chrome.line,
      appBarTheme: AppBarTheme(
        backgroundColor: chrome.surface,
        foregroundColor: chrome.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: chrome.card,
        surfaceTintColor: Colors.transparent,
      ),
    );
  }
}

class ThemeRegistry {
  ThemeRegistry._();
  static final ThemeRegistry instance = ThemeRegistry._();

  static const String assetPath = 'assets/protocol/themes.json';

  List<RelayThemeSpec> _themes = const [fallbackPaper, fallbackNight];

  List<RelayThemeSpec> get themes => _themes;
  List<RelayThemeSpec> get lightThemes =>
      _themes.where((t) => !t.dark).toList();
  List<RelayThemeSpec> get darkThemes => _themes.where((t) => t.dark).toList();

  Future<void> loadFromAssets() async {
    try {
      final raw = await rootBundle.loadString(assetPath);
      loadFromJsonString(raw);
    } catch (_) {
      // Retain built-in fallback if assets unavailable in isolated tests.
    }
  }

  void loadFromJsonString(String rawJson) {
    final data = jsonDecode(rawJson) as Map<String, dynamic>;
    final list = (data['themes'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(RelayThemeSpec.fromJson)
        .toList();
    if (list.isNotEmpty) {
      _themes = List.unmodifiable(list);
    }
  }

  RelayThemeSpec byIdOrName(String? idOrName) {
    if (idOrName == null || idOrName.isEmpty) return _themes.first;
    for (final t in _themes) {
      if (t.id == idOrName || t.name == idOrName || t.localizedKey == idOrName) {
        return t;
      }
    }
    return _themes.first;
  }

  static const RelayThemeSpec fallbackPaper = RelayThemeSpec(
    id: 'paper',
    name: '雾白',
    localizedKey: 'Mist',
    dark: false,
    background: Color(0xFFF5F6F8),
    foreground: Color(0xFF222B39),
    cursor: Color(0xFF245AC1),
    selection: Color(0xFFC8DCFF),
    selectedText: Color(0xFF122548),
    palette: [
      Color(0xFF1E293B),
      Color(0xFFB6203B),
      Color(0xFF08663F),
      Color(0xFF895000),
      Color(0xFF1852AA),
      Color(0xFF8535A5),
      Color(0xFF00646C),
      Color(0xFF4C5867),
      Color(0xFF606B7C),
      Color(0xFFC22C49),
      Color(0xFF087444),
      Color(0xFF925700),
      Color(0xFF1E59BF),
      Color(0xFF9143AF),
      Color(0xFF007078),
      Color(0xFF364456),
    ],
    chrome: RelayChromeColors(
      surface: Color(0xFFF8F9FA),
      sidebar: Color(0xFFEFF0F1),
      card: Color(0xFFFCFDFD),
      ink: Color(0xFF222B39),
      quiet: Color(0xFF646B75),
      accent: Color(0xFF1852AA),
      jade: Color(0xFF08663F),
      lineOpacity: 0.13,
      selectionOpacity: 0.085,
    ),
  );

  static const RelayThemeSpec fallbackNight = RelayThemeSpec(
    id: 'night',
    name: '深海',
    localizedKey: 'Deep Sea',
    dark: true,
    background: Color(0xFF19202E),
    foreground: Color(0xFFDDE6F4),
    cursor: Color(0xFF9ABAFF),
    selection: Color(0xFF334D76),
    selectedText: Color(0xFFFFFFFF),
    palette: [
      Color(0xFF27364B),
      Color(0xFFFF8692),
      Color(0xFF87D7AD),
      Color(0xFFF7CB88),
      Color(0xFF8BB9FF),
      Color(0xFFC7A2FB),
      Color(0xFF72D4DF),
      Color(0xFFDCE5F2),
      Color(0xFF97A6BE),
      Color(0xFFFF9DA8),
      Color(0xFF9CE7BD),
      Color(0xFFFFD59E),
      Color(0xFFA5CAFF),
      Color(0xFFD9BAFA),
      Color(0xFF86E8EF),
      Color(0xFFF0F4FB),
    ],
    chrome: RelayChromeColors(
      surface: Color(0xFF171D2A),
      sidebar: Color(0xFF131823),
      card: Color(0xFF222835),
      ink: Color(0xFFDDE6F4),
      quiet: Color(0xFF9FA7B5),
      accent: Color(0xFF8BB9FF),
      jade: Color(0xFF87D7AD),
      lineOpacity: 0.17,
      selectionOpacity: 0.16,
    ),
  );
}
