import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class KnownHostRecord {
  const KnownHostRecord({
    required this.hostKey,
    required this.keyType,
    required this.fingerprintSha256,
    required this.firstSeenIso,
  });

  final String hostKey; // host:port
  final String keyType;
  final String fingerprintSha256;
  final String firstSeenIso;

  Map<String, dynamic> toJson() => {
        'hostKey': hostKey,
        'keyType': keyType,
        'fingerprintSha256': fingerprintSha256,
        'firstSeenIso': firstSeenIso,
      };

  factory KnownHostRecord.fromJson(Map<String, dynamic> json) {
    return KnownHostRecord(
      hostKey: json['hostKey'] as String? ?? '',
      keyType: json['keyType'] as String? ?? '',
      fingerprintSha256: json['fingerprintSha256'] as String? ?? '',
      firstSeenIso: json['firstSeenIso'] as String? ?? '',
    );
  }
}

/// Secure credential storage backed by Android Keystore & Windows Credential Manager
/// via `flutter_secure_storage`, with graceful in-memory fallback for widget/unit tests.
class CredentialStore {
  CredentialStore({
    FlutterSecureStorage? secureStorage,
    SharedPreferences? prefs,
    bool memoryOnly = false,
  })  : _secureStorage = memoryOnly
            ? null
            : (secureStorage ??
                const FlutterSecureStorage(
                  aOptions: AndroidOptions(encryptedSharedPreferences: true),
                )),
        _prefs = prefs;

  final FlutterSecureStorage? _secureStorage;
  SharedPreferences? _prefs;
  final Map<String, String> _memory = {};

  static const String _knownHostsKey = 'relay.known_hosts.v1';

  void attachPrefs(SharedPreferences prefs) {
    _prefs = prefs;
  }

  Future<void> _writeSecret(String key, String value) async {
    _memory[key] = value;
    final store = _secureStorage;
    if (store != null) {
      try {
        await store.write(key: key, value: value);
      } catch (_) {
        // Fallback to memory cache if OS keychain unavailable in headless env.
      }
    }
  }

  Future<String?> _readSecret(String key) async {
    if (_memory.containsKey(key)) return _memory[key];
    final store = _secureStorage;
    if (store != null) {
      try {
        final v = await store.read(key: key);
        if (v != null) _memory[key] = v;
        return v;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  Future<void> _deleteSecret(String key) async {
    _memory.remove(key);
    final store = _secureStorage;
    if (store != null) {
      try {
        await store.delete(key: key);
      } catch (_) {}
    }
  }

  Future<void> savePassword(String secretId, String password) =>
      _writeSecret('pw:$secretId', password);

  Future<String?> readPassword(String secretId) => _readSecret('pw:$secretId');

  Future<void> savePrivateKey(
    String secretId,
    String pemContent, {
    String? passphrase,
  }) async {
    await _writeSecret('key:$secretId', pemContent);
    if (passphrase != null && passphrase.isNotEmpty) {
      await _writeSecret('pass:$secretId', passphrase);
    } else {
      await _deleteSecret('pass:$secretId');
    }
  }

  Future<String?> readPrivateKey(String secretId) =>
      _readSecret('key:$secretId');

  Future<String?> readPassphrase(String secretId) =>
      _readSecret('pass:$secretId');

  Future<void> deleteHostSecrets(String secretId) async {
    await _deleteSecret('pw:$secretId');
    await _deleteSecret('key:$secretId');
    await _deleteSecret('pass:$secretId');
  }

  String knownHostKey(String host, int port) =>
      '${host.trim().toLowerCase()}:$port';

  Map<String, KnownHostRecord> loadKnownHosts() {
    final raw = _prefs?.getString(_knownHostsKey) ?? _memory[_knownHostsKey];
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map(
        (k, v) => MapEntry(
          k,
          KnownHostRecord.fromJson(v as Map<String, dynamic>),
        ),
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> saveKnownHost(KnownHostRecord record) async {
    final all = loadKnownHosts();
    all[record.hostKey] = record;
    final encoded = jsonEncode(all.map((k, v) => MapEntry(k, v.toJson())));
    _memory[_knownHostsKey] = encoded;
    await _prefs?.setString(_knownHostsKey, encoded);
  }

  Future<void> removeKnownHost(String hostKey) async {
    final all = loadKnownHosts();
    all.remove(hostKey);
    final encoded = jsonEncode(all.map((k, v) => MapEntry(k, v.toJson())));
    _memory[_knownHostsKey] = encoded;
    await _prefs?.setString(_knownHostsKey, encoded);
  }
}
