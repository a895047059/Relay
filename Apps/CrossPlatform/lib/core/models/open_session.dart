import 'host.dart';
import 'session.dart';

/// Persisted snapshot of an open remote session tab, matching macOS Relay 1.8.7
/// `UpdateSessions.Tab` with lossy decoding so one corrupted entry never wipes
/// the entire workspace snapshot.
class PersistedSessionTab {
  const PersistedSessionTab({
    required this.hostId,
    required this.destination,
    required this.kind,
    required this.name,
    required this.instance,
    this.legacySymbols = true,
    this.lastOpened = 0,
    required this.lastActionMs,
    this.active = false,
  });

  final String hostId;
  final String destination;
  final SessionKind kind;
  final String name;
  final String instance;
  final bool legacySymbols;
  final int lastOpened;
  final int lastActionMs;
  final bool active;

  Map<String, dynamic> toJson() => {
        'hostID': hostId,
        'destination': destination,
        'kind': kind.rawValue,
        'name': name,
        'instance': instance,
        'legacySymbols': legacySymbols,
        'lastOpened': lastOpened,
        'lastActionMs': lastActionMs,
        'active': active,
      };

  static PersistedSessionTab? tryFromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final hostId = raw['hostID'];
    final destination = raw['destination'];
    final kindRaw = raw['kind'];
    final name = raw['name'];
    final instance = raw['instance'];
    if (hostId is! String ||
        destination is! String ||
        kindRaw is! String ||
        name is! String ||
        instance is! String) {
      return null;
    }
    final kind = SessionKind.fromRaw(kindRaw);
    return PersistedSessionTab(
      hostId: hostId,
      destination: destination,
      kind: kind,
      name: name,
      instance: instance,
      legacySymbols: raw['legacySymbols'] is bool
          ? raw['legacySymbols'] as bool
          : true,
      lastOpened:
          raw['lastOpened'] is num ? (raw['lastOpened'] as num).toInt() : 0,
      lastActionMs: raw['lastActionMs'] is num
          ? (raw['lastActionMs'] as num).toInt()
          : DateTime.now().millisecondsSinceEpoch,
      active: raw['active'] is bool ? raw['active'] as bool : false,
    );
  }

  (RelayHost, RemoteSession)? resolve(List<RelayHost> hosts) {
    if (kind == SessionKind.plain || !RemoteSession.validName(name)) {
      return null;
    }
    RelayHost? host;
    for (final h in hosts) {
      if (h.id == hostId) {
        host = h;
        break;
      }
    }
    if (host == null || destination != host.destinationFingerprint()) {
      return null;
    }
    final session = RemoteSession(
      kind: kind,
      name: name,
      legacySymbols: legacySymbols,
      instance: instance,
    );
    if (!session.hasInstanceId) return null;
    return (host, session);
  }
}

class PersistedSessionsSnapshot {
  const PersistedSessionsSnapshot({
    required this.buildNumber,
    required this.tabs,
  });

  static const String storageKey = 'openSessions.v2';

  final int buildNumber;
  final List<PersistedSessionTab> tabs;

  Map<String, dynamic> toJson() => {
        'buildNumber': buildNumber,
        'tabs': tabs.map((t) => t.toJson()).toList(),
      };

  /// Lossy decoder: skips individual corrupted tab items instead of dropping all tabs.
  static PersistedSessionsSnapshot? tryFromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final build = raw['buildNumber'];
    if (build is! num || build.toInt() <= 0) return null;
    final rawTabs = raw['tabs'];
    final tabs = <PersistedSessionTab>[];
    if (rawTabs is List) {
      for (final item in rawTabs) {
        final parsed = PersistedSessionTab.tryFromJson(item);
        if (parsed != null) tabs.add(parsed);
      }
    }
    return PersistedSessionsSnapshot(
      buildNumber: build.toInt(),
      tabs: tabs,
    );
  }
}
