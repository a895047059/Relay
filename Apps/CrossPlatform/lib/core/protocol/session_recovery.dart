import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/host.dart';
import '../models/open_session.dart';
import '../models/session.dart';
import 'ssh_commands.dart';

abstract class RecoveryStorage {
  String? getString(String key);
  Future<void> setString(String key, String value);
}

class SharedPrefsRecoveryStorage implements RecoveryStorage {
  SharedPrefsRecoveryStorage(this._prefs);
  final SharedPreferences _prefs;

  @override
  String? getString(String key) => _prefs.getString(key);

  @override
  Future<void> setString(String key, String value) async {
    await _prefs.setString(key, value);
  }
}

class MemoryRecoveryStorage implements RecoveryStorage {
  final Map<String, String> _map = {};

  @override
  String? getString(String key) => _map[key];

  @override
  Future<void> setString(String key, String value) async {
    _map[key] = value;
  }
}

class RecoverableTabState {
  RecoverableTabState({
    required this.id,
    required this.host,
    required this.session,
    this.ended = false,
    this.disconnected = false,
    this.needsNegotiation = false,
    this.retryPending = false,
    this.reconnectAttempts = 0,
    this.lastOpened = 0,
    DateTime? lastAction,
    this.tailText = '',
    this.info = '',
  }) : lastAction = lastAction ?? DateTime.now();

  final String id;
  final RelayHost host;
  RemoteSession session;
  bool ended;
  bool disconnected;
  bool needsNegotiation;
  bool retryPending;
  int reconnectAttempts;
  int lastOpened;
  DateTime lastAction;
  String tailText;
  String info;
}

class _PendingRetry {
  _PendingRetry({required this.token, required this.sleeping});
  final int token;
  Timer? timer;
  bool sleeping;
  bool cancelled = false;

  void cancel() {
    cancelled = true;
    timer?.cancel();
  }
}

/// 100% parity implementation of macOS Relay 1.8.7 `SessionRecovery.swift`:
/// - Lossy snapshot persistence (`openSessions.v2`)
/// - Auth/host-key failure guard (does not hammer server when credentials fail)
/// - Shared per-host probe with backoff `[2, 5, 15, 30, 60]`
/// - `networkReturned()` cancels sleeping backoff and triggers immediate reconnect
class SessionRecoveryEngine {
  SessionRecoveryEngine({
    required this.storage,
    required this.buildNumber,
    required this.getHosts,
    required this.getTabs,
    required this.getActiveTabId,
    required this.inspectHost,
    required this.onResumeSession,
    required this.onNeedsNegotiation,
    required this.onTabUpdated,
    this.delays = defaultDelays,
  });

  static const List<int> defaultDelays = [2, 5, 15, 30, 60];

  static const List<String> authFailurePatterns = [
    'Permission denied',
    'Host key verification',
    'IDENTIFICATION HAS CHANGED',
    'Too many authentication failures',
  ];

  final RecoveryStorage storage;
  final int buildNumber;
  final List<RelayHost> Function() getHosts;
  final List<RecoverableTabState> Function() getTabs;
  final String? Function() getActiveTabId;
  final Future<Inventory> Function(RelayHost host) inspectHost;
  final Future<void> Function(
    RecoverableTabState tab,
    RelayHost host,
    RemoteSession matchedSession,
  ) onResumeSession;
  final void Function(RecoverableTabState tab) onNeedsNegotiation;
  final void Function(RecoverableTabState tab) onTabUpdated;
  final List<int> delays;

  final Map<String, _PendingRetry> _pending = {};
  List<PersistedSessionTab> _unavailable = [];
  bool _suspended = false;
  bool _writable = true;
  int _tokenSeq = 0;

  bool get isSuspended => _suspended;
  bool get isWritable => _writable;

  static bool isAuthOrHostKeyFailure(String tailText) {
    return authFailurePatterns.any(tailText.contains);
  }

  /// Loads persisted tabs at startup. Returns tabs that match currently known hosts
  /// and retains unavailable host tabs so temporarily missing SSH config hosts aren't lost.
  List<PersistedSessionTab> restoreSnapshot() {
    final raw = storage.getString(PersistedSessionsSnapshot.storageKey);
    if (raw == null || raw.isEmpty) return const [];
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return const [];
    }
    final snapshot = PersistedSessionsSnapshot.tryFromJson(decoded);
    if (snapshot == null) return const [];
    if (snapshot.buildNumber > buildNumber) {
      _writable = false;
      return const [];
    }
    final hosts = getHosts();
    final hostIds = hosts.map((h) => h.id).toSet();
    _unavailable =
        snapshot.tabs.where((t) => !hostIds.contains(t.hostId)).toList();
    return snapshot.tabs.where((t) => hostIds.contains(t.hostId)).toList();
  }

  Future<void> save() async {
    if (!_writable || buildNumber <= 0) return;
    final hosts = getHosts();
    final knownHostIds = hosts.map((h) => h.id).toSet();
    _unavailable.removeWhere((t) => knownHostIds.contains(t.hostId));
    final activeId = getActiveTabId();

    final tabs = <PersistedSessionTab>[];
    for (final tab in getTabs()) {
      if (!tab.session.hasInstanceId) continue;
      if (tab.ended && !tab.disconnected && !tab.needsNegotiation) continue;
      final hostStillValid = hosts.any(
        (h) => h.sameDestination(tab.host) && h.custom == tab.host.custom,
      );
      if (!hostStillValid) continue;
      tabs.add(
        PersistedSessionTab(
          hostId: tab.host.id,
          destination: tab.host.destinationFingerprint(),
          kind: tab.session.kind,
          name: tab.session.name,
          instance: tab.session.instance,
          legacySymbols: tab.session.legacySymbols,
          lastOpened: tab.lastOpened,
          lastActionMs: tab.lastAction.millisecondsSinceEpoch,
          active: tab.id == activeId,
        ),
      );
    }
    final snapshot = PersistedSessionsSnapshot(
      buildNumber: buildNumber,
      tabs: [...tabs, ..._unavailable],
    );
    await storage.setString(
      PersistedSessionsSnapshot.storageKey,
      jsonEncode(snapshot.toJson()),
    );
  }

  Future<void> onTabChanged(RecoverableTabState tab) async {
    await save();
    if (!tab.disconnected) return;
    if (isAuthOrHostKeyFailure(tab.tailText)) {
      tab.reconnectAttempts = 0;
      tab.retryPending = false;
      onTabUpdated(tab);
      return;
    }
    tab.retryPending = true;
    onTabUpdated(tab);
    _schedule(tab.host.id);
  }

  void setNetworkOnline(bool online) {
    final wasOffline = _suspended;
    _suspended = !online;
    if (wasOffline && online) {
      networkReturned();
    }
  }

  /// Interrupts any sleeping backoff timer and probes immediately when network returns
  /// or app resumes from background.
  void networkReturned() {
    if (_suspended) return;
    final hostIds = <String>{};
    for (final tab in getTabs()) {
      if (tab.ended && tab.disconnected) {
        if (isAuthOrHostKeyFailure(tab.tailText)) continue;
        tab.reconnectAttempts = 0;
        tab.retryPending = true;
        onTabUpdated(tab);
        hostIds.add(tab.host.id);
      }
    }
    for (final hostId in hostIds) {
      final existing = _pending[hostId];
      if (existing != null && existing.sleeping) {
        existing.cancel();
        _pending.remove(hostId);
      }
      _schedule(hostId, immediate: true);
    }
  }

  List<RecoverableTabState> _waitingForHost(String hostId) {
    final hosts = getHosts();
    RelayHost? current;
    for (final h in hosts) {
      if (h.id == hostId) {
        current = h;
        break;
      }
    }
    final tabs = getTabs();
    if (current == null) {
      for (final tab in tabs) {
        if (tab.host.id == hostId && tab.retryPending) {
          tab.retryPending = false;
          tab.reconnectAttempts = 0;
          onTabUpdated(tab);
        }
      }
      return const [];
    }
    final eligible = <RecoverableTabState>[];
    for (final tab in tabs) {
      if (tab.host.id == hostId &&
          tab.ended &&
          tab.disconnected &&
          tab.retryPending) {
        if (current.sameDestination(tab.host) &&
            current.custom == tab.host.custom) {
          eligible.add(tab);
        } else {
          tab.retryPending = false;
          tab.reconnectAttempts = 0;
          onTabUpdated(tab);
        }
      }
    }
    return eligible;
  }

  void _schedule(String hostId, {bool immediate = false}) {
    if (_pending.containsKey(hostId) || _suspended) return;
    final waiting = _waitingForHost(hostId);
    if (waiting.isEmpty) return;
    final minAttempts = waiting
        .map((t) => t.reconnectAttempts)
        .reduce((a, b) => a < b ? a : b);
    if (minAttempts >= delays.length) {
      for (final tab in waiting) {
        tab.retryPending = false;
        onTabUpdated(tab);
      }
      return;
    }

    final token = ++_tokenSeq;
    final delaySec = immediate ? 0 : delays[minAttempts];
    final entry = _PendingRetry(token: token, sleeping: delaySec > 0);
    _pending[hostId] = entry;

    Future<void> runProbe() async {
      if (entry.cancelled || _pending[hostId]?.token != token) return;
      entry.sleeping = false;
      try {
        final batch = _waitingForHost(hostId);
        if (_suspended || batch.isEmpty) return;
        final current = getHosts().cast<RelayHost?>().firstWhere(
              (h) => h?.id == hostId,
              orElse: () => null,
            );
        if (current == null) return;
        for (final tab in batch) {
          tab.reconnectAttempts += 1;
        }
        try {
          final inventory = await inspectHost(current);
          if (entry.cancelled) return;
          final stillWaiting = _waitingForHost(hostId);
          for (final tab in stillWaiting) {
            if (!batch.contains(tab)) continue;
            RemoteSession? matched;
            for (final candidate in inventory.entries) {
              if (candidate.id == tab.session.id &&
                  candidate.instance == tab.session.instance) {
                matched = candidate;
                break;
              }
            }
            matched ??= inventory.entries.cast<RemoteSession?>().firstWhere(
                  (candidate) =>
                      candidate != null &&
                      candidate.id == tab.session.id &&
                      candidate.hasInstanceId,
                  orElse: () => null,
                );
            if (matched == null) {
              tab.needsNegotiation = true;
              tab.disconnected = false;
              tab.retryPending = false;
              tab.info =
                  'The original session ended or was replaced. Check the server.';
              onTabUpdated(tab);
              await save();
              onNeedsNegotiation(tab);
            } else {
              tab.session = tab.session.copyWith(instance: matched.instance);
              tab.retryPending = false;
              await onResumeSession(tab, current, matched);
              await save();
            }
          }
        } catch (err) {
          if (entry.cancelled) return;
          final isTemp = err is RemoteFailure && err.temporary;
          if (!isTemp) {
            for (final tab in _waitingForHost(hostId)) {
              if (!batch.contains(tab)) continue;
              tab.retryPending = false;
              tab.reconnectAttempts = 0;
              tab.info = err.toString();
              onTabUpdated(tab);
            }
          }
        }
      } finally {
        if (_pending[hostId]?.token == token) {
          _pending.remove(hostId);
          _schedule(hostId);
        }
      }
    }

    if (delaySec == 0) {
      unawaited(runProbe());
    } else {
      entry.timer = Timer(Duration(seconds: delaySec), () {
        unawaited(runProbe());
      });
    }
  }

  void dispose() {
    for (final p in _pending.values) {
      p.cancel();
    }
    _pending.clear();
  }
}
