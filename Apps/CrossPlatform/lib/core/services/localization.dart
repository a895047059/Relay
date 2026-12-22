import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

class RelayLanguageInfo {
  const RelayLanguageInfo({required this.code, required this.name});
  final String code;
  final String name;
}

/// 100% parity implementation of macOS Relay 1.8.7 `Language.swift`:
/// - Loads all 10 languages and 498 entries from `assets/protocol/locales.json`
/// - Default language is English (`en`)
/// - Safe single-pass `{0}` substitution so argument values containing `{1}` or `%@`
///   are never re-interpolated, and `{nonInt}` followed by `{0}` preserves `{nonInt}`.
class RelayLocalization {
  RelayLocalization._();
  static final RelayLocalization instance = RelayLocalization._();

  static const String assetPath = 'assets/protocol/locales.json';

  static const List<RelayLanguageInfo> defaultLanguages = [
    RelayLanguageInfo(code: 'en', name: 'English'),
    RelayLanguageInfo(code: 'zh-Hans', name: '简体中文'),
    RelayLanguageInfo(code: 'zh-Hant', name: '繁體中文'),
    RelayLanguageInfo(code: 'ja', name: '日本語'),
    RelayLanguageInfo(code: 'ko', name: '한국어'),
    RelayLanguageInfo(code: 'de', name: 'Deutsch'),
    RelayLanguageInfo(code: 'fr', name: 'Français'),
    RelayLanguageInfo(code: 'es', name: 'Español'),
    RelayLanguageInfo(code: 'pt-BR', name: 'Português (Brasil)'),
    RelayLanguageInfo(code: 'ru', name: 'Русский'),
  ];

  List<RelayLanguageInfo> _languages = defaultLanguages;
  Map<String, Map<String, String>> _entries = {};
  String _currentCode = 'en';

  List<RelayLanguageInfo> get languages => _languages;
  String get currentCode => _currentCode;
  int get entryCount => _entries.length;
  Set<String> get keys => _entries.keys.toSet();

  void setLanguage(String code) {
    if (_languages.any((l) => l.code == code)) {
      _currentCode = code;
    } else {
      _currentCode = 'en';
    }
  }

  Future<void> loadFromAssets() async {
    try {
      final raw = await rootBundle.loadString(assetPath);
      loadFromJsonString(raw);
    } catch (_) {
      // Keep empty map (falls back to source English key).
    }
  }

  void loadFromJsonString(String rawJson) {
    final data = jsonDecode(rawJson) as Map<String, dynamic>;
    final rawLangs = data['languages'] as List<dynamic>?;
    if (rawLangs != null && rawLangs.isNotEmpty) {
      _languages = rawLangs
          .cast<Map<String, dynamic>>()
          .map(
            (m) => RelayLanguageInfo(
              code: m['code'] as String,
              name: m['name'] as String,
            ),
          )
          .toList(growable: false);
    }
    final rawEntries = data['entries'] as Map<String, dynamic>?;
    if (rawEntries != null) {
      final parsed = <String, Map<String, String>>{};
      rawEntries.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          parsed[key] = value.map((k, v) => MapEntry(k, v.toString()));
        }
      });
      _entries = parsed;
    }
  }

  String tr(String source, [List<Object> arguments = const [], String? languageCode]) {
    final lang = languageCode ?? _currentCode;
    final entry = _entries[source];
    final template = (lang == 'en')
        ? (entry?['en'] ?? source)
        : (entry?[lang] ?? source);
    if (arguments.isEmpty) return template;
    return formatTemplate(template, arguments);
  }

  /// Exact Dart port of Swift `RelayLanguage.text(_:_:)`:
  /// single-pass scan of `{index}` tokens in [template] only.
  static String formatTemplate(String template, List<Object> arguments) {
    if (arguments.isEmpty) return template;
    final out = StringBuffer();
    var pos = 0;
    while (pos < template.length) {
      final start = template.indexOf('{', pos);
      if (start < 0) {
        out.write(template.substring(pos));
        break;
      }
      final end = template.indexOf('}', start);
      if (end < 0) {
        out.write(template.substring(pos));
        break;
      }
      final inside = template.substring(start + 1, end);
      final idx = int.tryParse(inside);
      if (idx != null && idx >= 0 && idx < arguments.length) {
        out.write(template.substring(pos, start));
        out.write(arguments[idx].toString());
        pos = end + 1;
      } else {
        out.write(template.substring(pos, start + 1));
        pos = start + 1;
      }
    }
    return out.toString();
  }
}
