import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/host.dart';

class HostStore {
  HostStore({SharedPreferences? prefs, this.loadSystemConfig = true})
      : _prefs = prefs;

  static const String _customHostsKey = 'relay.custom_hosts.v1';
  static const String _demoEnabledKey = 'relay.demo_mode.v1';

  final bool loadSystemConfig;
  SharedPreferences? _prefs;

  void attachPrefs(SharedPreferences prefs) {
    _prefs = prefs;
  }

  List<RelayHost> loadCustomHosts() {
    final raw = _prefs?.getString(_customHostsKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(RelayHost.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveCustomHosts(List<RelayHost> hosts) async {
    final customOnly = hosts.where((h) => h.custom && !h.isDemo).toList();
    await _prefs?.setString(
      _customHostsKey,
      jsonEncode(customOnly.map((h) => h.toJson()).toList()),
    );
  }

  bool get demoModeEnabled => _prefs?.getBool(_demoEnabledKey) ?? false;

  Future<void> setDemoModeEnabled(bool enabled) async {
    await _prefs?.setBool(_demoEnabledKey, enabled);
  }

  /// Imports `~/.ssh/config` automatically on desktop platforms (including Windows `%USERPROFILE%\.ssh\config`).
  List<RelayHost> loadSystemSshConfig() {
    if (!loadSystemConfig) return const [];
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      return const [];
    }
    try {
      return HostReader().load();
    } catch (_) {
      return const [];
    }
  }

  /// Merges imported SSH config hosts with custom hosts (custom overrides imported by id).
  List<RelayHost> loadAllHosts({bool includeDemo = false}) {
    final imported = loadSystemSshConfig();
    final custom = loadCustomHosts();
    final byId = <String, RelayHost>{};
    for (final h in imported) {
      byId[h.id] = h;
    }
    for (final h in custom) {
      byId[h.id] = h;
    }
    final result = byId.values.toList()..sort(RelayHost.compareByName);
    if (includeDemo) {
      for (final demo in demoHosts) {
        if (!byId.containsKey(demo.id)) {
          result.add(demo);
        }
      }
    }
    return result;
  }

  static const List<RelayHost> demoHosts = [
    RelayHost(
      id: 'demo-prod-eu',
      name: 'prod-eu-01 (Demo)',
      group: 'Demo',
      address: '10.24.0.18',
      user: 'deploy',
      port: '22',
      custom: true,
      login: LoginMethod.key,
      isDemo: true,
    ),
    RelayHost(
      id: 'demo-gpu-box',
      name: 'gpu-train-02 (Demo)',
      group: 'Demo',
      address: '10.24.0.42',
      user: 'researcher',
      port: '2222',
      custom: true,
      login: LoginMethod.key,
      isDemo: true,
    ),
  ];
}
