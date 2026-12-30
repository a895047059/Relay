import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

import '../models/host.dart';
import '../models/remote_file.dart';
import '../models/session.dart';
import '../protocol/session_recovery.dart';
import '../protocol/ssh_commands.dart';
import '../services/credential_store.dart';
import '../services/demo_engine.dart';
import '../services/host_store.dart';
import '../services/local_pty_service.dart';
import '../services/localization.dart';
import '../services/ssh_engine.dart';
import '../services/theme_registry.dart';

enum TerminalLettering {
  fine('Fine', FontWeight.w300),
  crisp('Crisp', FontWeight.w500),
  soft('Soft', FontWeight.w400);

  const TerminalLettering(this.labelKey, this.weight);
  final String labelKey;
  final FontWeight weight;
}

class OpenServerGroup {
  const OpenServerGroup({
    required this.host,
    required this.sessions,
    required this.isLocal,
  });

  static const int collapseLimit = 5;

  final RelayHost host;
  final List<ConsoleSession> sessions;
  final bool isLocal;

  String get id => host.id;

  List<ConsoleSession> visible({required bool expanded}) {
    if (expanded || sessions.length <= collapseLimit) return sessions;
    return sessions.sublist(0, collapseLimit);
  }

  bool hasUnreadAfter(int count) {
    if (count >= sessions.length) return false;
    return sessions.skip(count).any((c) => c.activity == SessionActivity.unread);
  }
}

class ConsoleSession extends ChangeNotifier {
  ConsoleSession({
    required this.id,
    required this.host,
    required this.session,
    required this.isLocal,
    required this.lastOpened,
    this.localShellKind,
    this.resuming = false,
  })  : terminal = Terminal(maxLines: 8000),
        lastAction = DateTime.now();

  final String id;
  final RelayHost host;
  RemoteSession session;
  final bool isLocal;
  final LocalShellKind? localShellKind;
  final Terminal terminal;

  int lastOpened;
  DateTime lastAction;
  bool resuming;

  bool started = false;
  bool connected = false;
  bool ended = false;
  bool disconnected = false;
  bool needsNegotiation = false;
  bool retryPending = false;
  int reconnectAttempts = 0;
  bool authBlocked = false;
  bool question = false;
  bool sending = false;
  String info = '';
  String subtitle = '';
  String? pendingMismatchNonce;
  bool mismatchDetected = false;
  SessionActivity activity = SessionActivity.idle;

  @visibleForTesting
  bool Function()? transportAliveOverride;

  bool get isTransportAlive {
    if (transportAliveOverride != null) return transportAliveOverride!();
    if (isLocal) return _localHandle != null;
    if (host.isDemo) return _demoHandle != null;
    return _sshHandle?.isAlive ?? false;
  }

  /// Optional input interceptor (used by mobile sticky Ctrl/Alt modifier bar
  /// to transform soft-keyboard characters emitted via `terminal.onOutput`).
  String Function(String data)? inputInterceptor;

  /// Transforms terminal input when sticky Ctrl or Alt modifiers are active.
  static String applyStickyModifiers(
    String data, {
    required bool ctrl,
    required bool alt,
  }) {
    if (data.isEmpty) return data;
    if (ctrl && data.length == 1) {
      final upper = data.toUpperCase().codeUnitAt(0);
      if (upper >= 64 && upper <= 95) {
        final ctrlChar = String.fromCharCode(upper - 64);
        return alt ? '\x1b$ctrlChar' : ctrlChar;
      }
    }
    if (alt) {
      return '\x1b$data';
    }
    return data;
  }

  void handleTerminalOutput(String data) {
    final transformed = inputInterceptor != null ? inputInterceptor!(data) : data;
    sendText(transformed);
  }

  SshInteractiveHandle? _sshHandle;
  LocalPtyHandle? _localHandle;
  DemoShellHandle? _demoHandle;
  StreamSubscription<Uint8List>? _outSub;
  StreamSubscription<Uint8List>? _errSub;
  Timer? _finishDebounce;
  final List<String> _recentLines = [];

  String get displayName {
    if (isLocal) {
      return session.taskTitle ?? session.name;
    }
    return session.displayName;
  }

  String get tailText => _recentLines.join('\n');

  void recordLine(String chunk) {
    final cleaned = chunk.replaceAll(RegExp(r'\x1b\[[0-9;?]*[A-Za-z]'), '');
    for (final line in cleaned.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      _recentLines.add(trimmed);
      if (_recentLines.length > 24) {
        _recentLines.removeAt(0);
      }
    }
  }

  void updateActivityFromText(String text, {required bool isViewed}) {
    final running = SessionActivity.isRunningInText(text);
    question = text.toLowerCase().contains('awaiting reply') ||
        text.contains('待回复');
    if (running) {
      _finishDebounce?.cancel();
      _finishDebounce = null;
      if (activity != SessionActivity.running) {
        activity = SessionActivity.running;
        notifyListeners();
      }
    } else if (activity == SessionActivity.running && _finishDebounce == null) {
      _finishDebounce = Timer(const Duration(milliseconds: 850), () {
        _finishDebounce = null;
        if (ended) return;
        final next = activity.finished(viewed: isViewed);
        if (next != activity) {
          activity = next;
          notifyListeners();
        }
      });
    }
  }

  void acknowledge() {
    lastAction = DateTime.now();
    if (activity == SessionActivity.unread) {
      activity = activity.acknowledged;
      notifyListeners();
    }
  }

  void sendText(String text) {
    lastAction = DateTime.now();
    if (_demoHandle != null) {
      _demoHandle!.handleInput(text);
      return;
    }
    if (_localHandle != null) {
      _localHandle!.writeText(text);
      return;
    }
    if (_sshHandle != null) {
      _sshHandle!.writeText(text);
    }
  }

  void sendAltUp() {
    // Sends standard xterm Alt+Up escape sequence matching macOS Relay `View Question`.
    sendText('\x1b[1;3A');
  }

  void resize(int cols, int rows) {
    _sshHandle?.resize(cols, rows);
    _localHandle?.resize(cols, rows);
  }

  void attachSsh(SshInteractiveHandle handle) {
    _sshHandle = handle;
    connected = true;
    ended = false;
    disconnected = false;
    needsNegotiation = false;
    notifyListeners();
  }

  void attachLocal(LocalPtyHandle handle) {
    _localHandle = handle;
    connected = true;
    ended = false;
    disconnected = false;
    notifyListeners();
  }

  void attachDemo(DemoShellHandle handle) {
    _demoHandle = handle;
    connected = true;
    ended = false;
    disconnected = false;
    notifyListeners();
  }

  void detachTransport() {
    _finishDebounce?.cancel();
    _finishDebounce = null;
    _outSub?.cancel();
    _outSub = null;
    _errSub?.cancel();
    _errSub = null;
    _sshHandle?.close();
    _sshHandle = null;
    _localHandle?.kill();
    _localHandle = null;
    _demoHandle?.close();
    _demoHandle = null;
  }

  @override
  void dispose() {
    detachTransport();
    super.dispose();
  }
}

/// Central workspace controller shared by both Android Mobile UI and Windows Desktop UI.
class WorkspaceController extends ChangeNotifier {
  WorkspaceController({
    CredentialStore? credentialStore,
    HostStore? hostStore,
    SshEngine? sshEngine,
    this.buildNumber = 30,
    this.recoveryDelays = SessionRecoveryEngine.defaultDelays,
    this.steadyProbeSeconds = SessionRecoveryEngine.defaultSteadyProbeSeconds,
    this.foregroundDebounce = SessionRecoveryEngine.defaultForegroundDebounce,
    DateTime Function()? clock,
  })  : credentials = credentialStore ?? CredentialStore(),
        hostStore = hostStore ?? HostStore(),
        _clock = clock ?? DateTime.now {
    this.sshEngine = sshEngine ?? SshEngine(credentials: credentials);
  }

  static const String localHostId = '__relay_local__';
  static const RelayHost localHost = RelayHost(
    id: localHostId,
    name: 'Local',
    group: 'Local',
  );

  final int buildNumber;
  final List<int> recoveryDelays;
  final int steadyProbeSeconds;
  final Duration foregroundDebounce;
  final DateTime Function() _clock;
  final CredentialStore credentials;
  final HostStore hostStore;
  late final SshEngine sshEngine;

  @visibleForTesting
  Future<Inventory> Function(RelayHost host)? inspectHostOverride;

  @visibleForTesting
  Future<void> Function(
    ConsoleSession console, {
    required bool create,
    bool codex,
    bool resumeStrict,
  })? connectConsoleOverride;

  SharedPreferences? _prefs;
  SessionRecoveryEngine? _recovery;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  bool initialized = false;
  bool demoMode = false;
  bool busy = false;
  String problem = '';

  List<RelayHost> hosts = [];
  RelayHost? selectedHost;
  final Map<String, Inventory> inventories = {};
  final List<ConsoleSession> consoles = [];
  ConsoleSession? activeConsole;

  // Desktop sidebar UI state
  bool sidebarVisible = true;
  final Set<String> foldedServers = {};
  final Set<String> expandedServerSessions = {};
  bool cardView = true;

  // Appearance state (synced with macOS Relay 1.8.7 3-tab Appearance Workbench)
  RelayThemeSpec theme = ThemeRegistry.fallbackPaper;
  double fontSize = 14.0;
  double lineHeight = 1.25;
  double windowOpacity = 1.0;
  TerminalLettering lettering = TerminalLettering.crisp;
  String languageCode = 'en';

  // Remote file browser state
  RemoteListing? currentListing;
  String currentFilePath = '.';
  String fileSearchQuery = '';
  bool loadingFiles = false;
  String? fileError;

  int _openCounter = 0;

  String tr(String key, [List<Object> args = const []]) =>
      RelayLocalization.instance.tr(key, args, languageCode);

  Inventory? get selectedInventory =>
      selectedHost == null ? null : inventories[selectedHost!.id];

  bool get isDark => theme.dark;

  Future<void> initialize({bool enableDemoIfEmpty = false}) async {
    if (initialized) return;
    await Future.wait([
      ThemeRegistry.instance.loadFromAssets(),
      RelayLocalization.instance.loadFromAssets(),
    ]);

    try {
      _prefs = await SharedPreferences.getInstance();
      credentials.attachPrefs(_prefs!);
      hostStore.attachPrefs(_prefs!);
    } catch (_) {}

    // Load preferences (default language English per AGENTS.md)
    languageCode = _prefs?.getString('relay.interfaceLanguage') ?? 'en';
    RelayLocalization.instance.setLanguage(languageCode);

    final savedTheme = _prefs?.getString('relay.terminalTheme');
    theme = ThemeRegistry.instance.byIdOrName(savedTheme);
    fontSize = (_prefs?.getDouble('relay.fontSize') ?? 14.0).clamp(10.0, 26.0);
    lineHeight =
        (_prefs?.getDouble('relay.lineHeight') ?? 1.25).clamp(1.0, 1.55);
    windowOpacity =
        (_prefs?.getDouble('relay.opacity') ?? 1.0).clamp(0.70, 1.0);
    final savedLettering = _prefs?.getString('relay.lettering');
    lettering = TerminalLettering.values.firstWhere(
      (l) => l.name == savedLettering,
      orElse: () => TerminalLettering.crisp,
    );
    cardView = _prefs?.getBool('relay.cardView') ?? true;

    demoMode = hostStore.demoModeEnabled;
    hosts = hostStore.loadAllHosts(includeDemo: demoMode);
    if (hosts.isEmpty && enableDemoIfEmpty) {
      demoMode = true;
      await hostStore.setDemoModeEnabled(true);
      hosts = hostStore.loadAllHosts(includeDemo: true);
    }

    if (hosts.isNotEmpty) {
      final lastHostId = _prefs?.getString('relay.lastHost');
      selectedHost = hosts.firstWhere(
        (h) => h.id == lastHostId,
        orElse: () => hosts.first,
      );
      if (selectedHost!.isDemo) {
        inventories[selectedHost!.id] = DemoEngine.inventoryFor(selectedHost!);
      }
    }

    _initRecovery();
    _startConnectivityWatch();

    initialized = true;
    notifyListeners();
  }

  @visibleForTesting
  void ensureRecoveryInitialized() {
    if (_recovery == null) {
      _initRecovery();
    }
  }

  void _initRecovery() {
    final storage = _prefs != null
        ? SharedPrefsRecoveryStorage(_prefs!)
        : MemoryRecoveryStorage();
    _recovery = SessionRecoveryEngine(
      storage: storage,
      buildNumber: buildNumber,
      delays: recoveryDelays,
      steadyProbeSeconds: steadyProbeSeconds,
      foregroundDebounce: foregroundDebounce,
      clock: _clock,
      getHosts: () => hosts,
      getTabs: () => consoles
          .where((c) => !c.isLocal && !c.host.isDemo)
          .map(_toRecoverableState)
          .toList(),
      getActiveTabId: () => activeConsole?.id,
      inspectHost: (h) =>
          inspectHostOverride != null ? inspectHostOverride!(h) : sshEngine.probe(h),
      onResumeSession: (tab, host, matched) async {
        final console = consoles.cast<ConsoleSession?>().firstWhere(
              (c) => c?.id == tab.id,
              orElse: () => null,
            );
        if (console != null) {
          console.session = matched;
          console.retryPending = false;
          await _connectConsole(
            console,
            create: false,
            resumeStrict: matched.hasInstanceId,
          );
        }
      },
      onNeedsNegotiation: (tab) {
        final console = consoles.cast<ConsoleSession?>().firstWhere(
              (c) => c?.id == tab.id,
              orElse: () => null,
            );
        if (console != null) {
          console.needsNegotiation = true;
          console.disconnected = false;
          console.retryPending = false;
          console.info = tr(
            'The original session ended or was replaced. Check the server.',
          );
          console.notifyListeners();
          notifyListeners();
        }
      },
      onTabUpdated: (tab) {
        final console = consoles.cast<ConsoleSession?>().firstWhere(
              (c) => c?.id == tab.id,
              orElse: () => null,
            );
        if (console != null) {
          console.ended = tab.ended;
          console.disconnected = tab.disconnected;
          console.needsNegotiation = tab.needsNegotiation;
          console.retryPending = tab.retryPending;
          console.reconnectAttempts = tab.reconnectAttempts;
          console.info = tab.info;
          if (SessionRecoveryEngine.isAuthOrHostKeyFailure(tab.info)) {
            console.authBlocked = true;
          }
          console.notifyListeners();
          notifyListeners();
        }
      },
    );

    final restored = _recovery!.restoreSnapshot();
    for (final tab in restored) {
      final resolved = tab.resolve(hosts);
      if (resolved == null) continue;
      final (host, session) = resolved;
      final console = ConsoleSession(
        id: 'restored-${host.id}-${session.id}-${++_openCounter}',
        host: host,
        session: session,
        isLocal: false,
        lastOpened: tab.lastOpened,
        resuming: true,
      );
      console.lastAction =
          DateTime.fromMillisecondsSinceEpoch(tab.lastActionMs);
      consoles.add(console);
      if (tab.active && activeConsole == null) {
        activeConsole = console;
        selectedHost = host;
      }
      unawaited(_connectConsole(console, create: false, resumeStrict: true));
    }
    _restoreLocalTabs();
  }

  static const String _localTabsStorageKey = 'openLocalSessions.v1';

  Future<void> _saveLocalTabs() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final items = consoles
        .where((c) => c.isLocal && !c.ended)
        .map(
          (c) => {
            'name': c.session.name,
            'shell': c.localShellKind?.name ?? LocalShellKind.posix.name,
            'active': activeConsole?.id == c.id,
          },
        )
        .toList();
    await prefs.setString(_localTabsStorageKey, jsonEncode(items));
  }

  void _restoreLocalTabs() {
    if (!LocalPtyService.isSupported) return;
    final raw = _prefs?.getString(_localTabsStorageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final shellName = entry['shell'] as String?;
        final kind = LocalShellKind.values.firstWhere(
          (k) => k.name == shellName,
          orElse: () => Platform.isWindows
              ? LocalShellKind.powershell
              : LocalShellKind.posix,
        );
        final savedName = entry['name'] as String?;
        final makeActive = entry['active'] == true && activeConsole == null;
        openLocalTerminal(
          preferred: kind,
          explicitName: (savedName != null && savedName.trim().isNotEmpty)
              ? savedName.trim()
              : null,
          activate: makeActive,
          persist: false,
        );
      }
      unawaited(_saveLocalTabs());
    } catch (_) {
      // Ignore malformed local snapshot.
    }
  }

  RecoverableTabState _toRecoverableState(ConsoleSession c) {
    return RecoverableTabState(
      id: c.id,
      host: c.host,
      session: c.session,
      ended: c.ended,
      disconnected: c.disconnected,
      needsNegotiation: c.needsNegotiation,
      retryPending: c.retryPending,
      reconnectAttempts: c.reconnectAttempts,
      lastOpened: c.lastOpened,
      lastAction: c.lastAction,
      tailText: c.tailText,
      info: c.info,
    );
  }

  void _startConnectivityWatch() {
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
        final online = results.any((r) => r != ConnectivityResult.none);
        _recovery?.setNetworkOnline(online);
      });
    } catch (_) {
      // Ignore in headless test environments.
    }
  }

  void onAppResumed() {
    var mutated = false;
    for (final c in consoles) {
      if (c.isLocal || c.host.isDemo) continue;
      if (c.authBlocked ||
          SessionRecoveryEngine.isAuthOrHostKeyFailure(c.tailText) ||
          SessionRecoveryEngine.isAuthOrHostKeyFailure(c.info)) {
        continue;
      }
      // Detect zombie sessions marked connected whose underlying SSH socket died while backgrounded.
      if (c.connected && !c.ended && !c.isTransportAlive) {
        c.detachTransport();
        c.connected = false;
        c.ended = true;
        c.disconnected = true;
        c.reconnectAttempts = 0;
        c.retryPending = c.session.kind != SessionKind.plain;
        c.info = tr('Connection dropped. Reconnecting…');
        c.notifyListeners();
        mutated = true;
      }
    }
    if (mutated) {
      notifyListeners();
    }
    _recovery?.foregroundResumed();
  }

  // --- Host Management ---

  Future<void> toggleDemoMode(bool enabled) async {
    demoMode = enabled;
    await hostStore.setDemoModeEnabled(enabled);
    hosts = hostStore.loadAllHosts(includeDemo: demoMode);
    if (demoMode) {
      for (final h in hosts.where((x) => x.isDemo)) {
        inventories[h.id] = DemoEngine.inventoryFor(h);
      }
      selectedHost ??= hosts.first;
    } else if (selectedHost?.isDemo == true) {
      selectedHost = hosts.isNotEmpty ? hosts.first : null;
    }
    notifyListeners();
  }

  Future<void> saveHost(
    RelayHost host, {
    String? password,
    String? privateKeyPem,
    String? passphrase,
  }) async {
    final secretId = host.secretId ?? host.id;
    final storedHost = host.copyWith(custom: true, secretId: secretId);
    if (password != null && password.isNotEmpty) {
      await credentials.savePassword(secretId, password);
    }
    if (privateKeyPem != null && privateKeyPem.trim().isNotEmpty) {
      await credentials.savePrivateKey(
        secretId,
        privateKeyPem,
        passphrase: passphrase,
      );
    }
    final existingIdx = hosts.indexWhere((h) => h.id == storedHost.id);
    if (existingIdx >= 0) {
      hosts[existingIdx] = storedHost;
    } else {
      hosts.add(storedHost);
    }
    hosts.sort(RelayHost.compareByName);
    await hostStore.saveCustomHosts(hosts);
    selectedHost = storedHost;
    await _prefs?.setString('relay.lastHost', storedHost.id);
    notifyListeners();
  }

  Future<void> deleteHost(RelayHost host) async {
    if (host.isDemo) return;
    hosts.removeWhere((h) => h.id == host.id);
    inventories.remove(host.id);
    await hostStore.saveCustomHosts(hosts);
    if (host.secretId != null) {
      await credentials.deleteHostSecrets(host.secretId!);
    }
    for (final c in consoles.where((c) => c.host.id == host.id).toList()) {
      closeConsole(c);
    }
    if (selectedHost?.id == host.id) {
      selectedHost = hosts.isNotEmpty ? hosts.first : null;
    }
    notifyListeners();
  }

  void selectHost(RelayHost host) {
    selectedHost = host;
    activeConsole = null;
    problem = '';
    _prefs?.setString('relay.lastHost', host.id);
    notifyListeners();
    unawaited(refreshHost(host));
  }

  Future<void> refreshHost([RelayHost? target]) async {
    final host = target ?? selectedHost;
    if (host == null) return;
    if (host.isDemo) {
      inventories[host.id] = DemoEngine.inventoryFor(host);
      problem = '';
      notifyListeners();
      return;
    }
    busy = true;
    problem = '';
    notifyListeners();
    try {
      final inv = await sshEngine.probe(host);
      inventories[host.id] = inv.preservingOrder(inventories[host.id]);
    } catch (e) {
      problem = e.toString();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  // --- Console & Session Lifecycle ---

  List<OpenServerGroup> openServerGroups({String search = ''}) {
    final q = search.trim().toLowerCase();
    final grouped = <String, List<ConsoleSession>>{};
    for (final c in consoles) {
      final key = c.isLocal ? localHostId : c.host.id;
      grouped.putIfAbsent(key, () => []).add(c);
    }
    final groups = <OpenServerGroup>[];
    grouped.forEach((id, list) {
      final isLocal = id == localHostId;
      final host = isLocal
          ? localHost
          : hosts.firstWhere(
              (h) => h.id == id,
              orElse: () => list.first.host,
            );
      final localMatch = isLocal &&
          q.isNotEmpty &&
          (tr('Local Terminal').toLowerCase().contains(q) ||
              'local powershell wsl cmd'.contains(q));
      final matched = (q.isEmpty || host.matches(q) || localMatch)
          ? list
          : list
              .where(
                (c) =>
                    c.displayName.toLowerCase().contains(q) ||
                    c.session.name.toLowerCase().contains(q),
              )
              .toList();
      if (matched.isEmpty) return;
      matched.sort((a, b) => b.lastOpened.compareTo(a.lastOpened));
      groups.add(OpenServerGroup(host: host, sessions: matched, isLocal: isLocal));
    });
    groups.sort((a, b) {
      if (a.isLocal != b.isLocal) return a.isLocal ? -1 : 1;
      return RelayHost.compareByName(a.host, b.host);
    });
    return groups;
  }

  ConsoleSession? openLocalTerminal({
    LocalShellKind? preferred,
    String? explicitName,
    bool activate = true,
    bool persist = true,
  }) {
    if (!LocalPtyService.isSupported) return null;
    final kind = preferred ??
        (Platform.isWindows ? LocalShellKind.powershell : LocalShellKind.posix);
    final usedNames = consoles.where((c) => c.isLocal).map((c) => c.session.name).toSet();
    var idx = 1;
    while (usedNames.contains('${kind.label} $idx')) {
      idx++;
    }
    final session = RemoteSession(
      kind: SessionKind.plain,
      name: explicitName ?? '${kind.label} $idx',
    );
    final console = ConsoleSession(
      id: 'local-${++_openCounter}',
      host: localHost,
      session: session,
      isLocal: true,
      localShellKind: kind,
      lastOpened: ++_openCounter,
    );
    console.terminal.onTitleChange = (title) {
      final live = RemoteSession.liveTitle(title, program: console.session.program);
      if (console.session.taskTitle != live) {
        console.session = live != null
            ? console.session.copyWith(taskTitle: live)
            : console.session.copyWith(clearTaskTitle: true);
        console.notifyListeners();
        notifyListeners();
      }
    };
    consoles.add(console);
    if (activate) {
      activeConsole = console;
    }
    notifyListeners();
    if (persist) {
      unawaited(_saveLocalTabs());
    }

    try {
      final pty = LocalPtyService.start(
        preferred: kind,
        cols: console.terminal.viewWidth,
        rows: console.terminal.viewHeight,
      );
      console.started = true;
      console.attachLocal(pty);
      console.terminal.onOutput = console.handleTerminalOutput;
      console.terminal.onResize = (w, h, pw, ph) {
        console.resize(w, h);
      };
      console._outSub = pty.output.listen((bytes) {
        final decoded = utf8.decode(bytes, allowMalformed: true);
        console.terminal.write(decoded);
        console.recordLine(decoded);
        console.updateActivityFromText(
          console.tailText,
          isViewed: activeConsole?.id == console.id,
        );
      });
      unawaited(pty.exitCode.then((code) {
        console.ended = true;
        console.connected = false;
        console.info = tr('Finished');
        console.activity = console.activity.finished(
          viewed: activeConsole?.id == console.id,
          exited: true,
        );
        console.notifyListeners();
        notifyListeners();
        unawaited(_saveLocalTabs());
      }));
    } catch (e) {
      console.ended = true;
      console.info = e.toString();
      console.notifyListeners();
      unawaited(_saveLocalTabs());
    }
    return console;
  }

  Future<ConsoleSession> openSession(
    RelayHost host,
    RemoteSession session, {
    bool create = false,
    bool codex = false,
  }) async {
    if (!create && session.kind != SessionKind.plain) {
      for (final existing in consoles) {
        if (!existing.isLocal &&
            existing.host.sameDestination(host) &&
            existing.session.id == session.id &&
            !existing.ended &&
            !existing.authBlocked) {
          activateConsole(existing);
          return existing;
        }
      }
    }
    final console = ConsoleSession(
      id: '${host.id}-${session.id}-${++_openCounter}',
      host: host,
      session: session,
      isLocal: false,
      lastOpened: ++_openCounter,
    );
    consoles.add(console);
    selectedHost = host;
    activeConsole = console;
    notifyListeners();

    await _connectConsole(console, create: create, codex: codex);
    return console;
  }

  Future<ConsoleSession> openDirectSsh(RelayHost host) {
    return openSession(
      host,
      RemoteSession(kind: SessionKind.plain, name: host.name),
      create: false,
    );
  }

  Future<void> _connectConsole(
    ConsoleSession console, {
    required bool create,
    bool codex = false,
    bool resumeStrict = false,
  }) async {
    if (connectConsoleOverride != null) {
      await connectConsoleOverride!(
        console,
        create: create,
        codex: codex,
        resumeStrict: resumeStrict,
      );
      return;
    }
    console.detachTransport();
    console.started = true;
    console.ended = false;
    console.disconnected = false;
    console.needsNegotiation = false;
    console.mismatchDetected = false;
    console.authBlocked = false;
    console.info = '';

    if (console.host.isDemo) {
      final demo = DemoEngine.attach(
        console.terminal,
        console.host,
        console.session,
        onOutputLine: (line) {
          console.recordLine(line);
          console.updateActivityFromText(
            console.tailText,
            isViewed: activeConsole?.id == console.id,
          );
        },
      );
      console.attachDemo(demo);
      console.terminal.onOutput = console.handleTerminalOutput;
      notifyListeners();
      return;
    }

    String? remoteCmd;
    if (console.session.kind != SessionKind.plain) {
      if (create) {
        remoteCmd = SSHCommands.sessionCommand(
          console.session,
          create: true,
          codex: codex,
          tr: tr,
        );
      } else if (resumeStrict && console.session.hasInstanceId) {
        final nonce =
            'RELAY_MISMATCH_${DateTime.now().microsecondsSinceEpoch}';
        console.pendingMismatchNonce = nonce;
        remoteCmd = SSHCommands.resumeCommand(
          console.session,
          mismatchNonce: nonce,
          tr: tr,
        );
      } else {
        remoteCmd = SSHCommands.connectCommand(
          console.session,
          allowRecreate: true,
          tr: tr,
        );
      }
    }

    console.terminal.onTitleChange = (title) {
      if (SSHCommands.matchesMismatchNonce(title, console.pendingMismatchNonce)) {
        console.mismatchDetected = true;
        console.needsNegotiation = true;
        console.info =
            tr('The original session ended or was replaced. Check the server.');
        console.notifyListeners();
        notifyListeners();
      } else {
        final live = RemoteSession.liveTitle(title, program: console.session.program);
        if (console.session.taskTitle != live) {
          console.session = live != null
              ? console.session.copyWith(taskTitle: live)
              : console.session.copyWith(clearTaskTitle: true);
          console.notifyListeners();
          notifyListeners();
        }
      }
    };

    try {
      final handle = await sshEngine.openInteractive(
        console.host,
        remoteCommand: remoteCmd,
        cols: console.terminal.viewWidth,
        rows: console.terminal.viewHeight,
      );
      console.attachSsh(handle);
      console.terminal.onOutput = console.handleTerminalOutput;
      console.terminal.onResize = (w, h, pw, ph) => console.resize(w, h);

      void handleChunk(Uint8List bytes) {
        final decoded = utf8.decode(bytes, allowMalformed: true);
        if (SSHCommands.matchesMismatchNonce(
          decoded,
          console.pendingMismatchNonce,
        )) {
          console.mismatchDetected = true;
          console.needsNegotiation = true;
        }
        console.terminal.write(decoded);
        console.recordLine(decoded);
        console.updateActivityFromText(
          console.tailText,
          isViewed: activeConsole?.id == console.id,
        );
      }

      console._outSub = handle.stdout.listen(handleChunk);
      console._errSub = handle.stderr.listen(handleChunk);
      unawaited(_recovery?.save());

      unawaited(handle.done.then((_) async {
        if (!identical(console._sshHandle, handle)) return;
        await handleInteractiveDone(console, exitCode: handle.exitCode);
      }));
    } catch (e) {
      console.connected = false;
      console.ended = true;
      final errText = e.toString();
      final authBlocked =
          SessionRecoveryEngine.isAuthOrHostKeyFailure(errText) ||
              SessionRecoveryEngine.isAuthOrHostKeyFailure(console.tailText);
      console.authBlocked = authBlocked;
      console.disconnected = console.session.kind != SessionKind.plain;
      console.info = errText;
      console.recordLine(errText);
      console.terminal.write('\r\n\x1b[31m$errText\x1b[0m\r\n');
      console.notifyListeners();
      notifyListeners();
      if (console.disconnected && !authBlocked) {
        await _recovery?.onTabChanged(_toRecoverableState(console));
      }
    }
  }

  @visibleForTesting
  Future<void> handleInteractiveDone(
    ConsoleSession console, {
    int? exitCode,
  }) async {
    console.connected = false;
    console.ended = true;
    final authBlocked =
        SessionRecoveryEngine.isAuthOrHostKeyFailure(console.tailText);
    if (authBlocked) {
      console.authBlocked = true;
      console.disconnected = true;
      console.retryPending = false;
      console.reconnectAttempts = 0;
    } else if (SessionRecoveryEngine.isUnexpectedDisconnect(
      kind: console.session.kind,
      needsNegotiation: console.needsNegotiation || console.mismatchDetected,
      hasInstanceId: console.session.hasInstanceId,
      exitCode: exitCode,
      tailText: console.tailText,
    )) {
      console.disconnected = true;
      await _recovery?.onTabChanged(_toRecoverableState(console));
    } else {
      console.disconnected = false;
      console.retryPending = false;
    }
    console.activity = console.activity.finished(
      viewed: activeConsole?.id == console.id,
      exited: true,
    );
    console.notifyListeners();
    notifyListeners();
  }

  Future<void> reconnectConsole(ConsoleSession console) async {
    if (console.isLocal) {
      final kind = console.localShellKind;
      closeConsole(console);
      openLocalTerminal(preferred: kind);
      return;
    }
    console.authBlocked = false;
    console.reconnectAttempts = 0;
    await _connectConsole(console, create: false, resumeStrict: false);
  }

  /// Interrupts sleeping backoff and immediately reconnects when the user enters
  /// a disconnected, waiting-to-reconnect, or zombie persistent session.
  bool reconnectOnEnter(ConsoleSession console) {
    if (console.isLocal || console.host.isDemo) return false;
    if (console.authBlocked ||
        SessionRecoveryEngine.isAuthOrHostKeyFailure(console.tailText) ||
        SessionRecoveryEngine.isAuthOrHostKeyFailure(console.info)) {
      console.authBlocked = true;
      console.retryPending = false;
      return false;
    }

    if (console.connected && !console.ended) {
      if (console.isTransportAlive) return false;
      // Zombie session detected on enter -> tear down & recover immediately.
      console.detachTransport();
      console.connected = false;
      console.ended = true;
      console.disconnected = true;
      console.info = tr('Connection dropped. Reconnecting…');
    }

    final needsReconnect = console.session.kind != SessionKind.plain &&
        !console.needsNegotiation &&
        ((console.ended && console.disconnected) || console.retryPending);
    if (!needsReconnect) return false;

    console.reconnectAttempts = 0;
    console.retryPending = true;
    console.notifyListeners();

    if (_recovery != null) {
      return _recovery!.reconnectOnEnter(console.id);
    }
    unawaited(reconnectConsole(console));
    return true;
  }

  void activateSession(ConsoleSession console) => activateConsole(console);

  void activateConsole(ConsoleSession console) {
    activeConsole = console;
    console.lastOpened = ++_openCounter;
    console.acknowledge();
    if (!console.isLocal) {
      selectedHost = console.host;
    }
    reconnectOnEnter(console);
    notifyListeners();
    unawaited(_recovery?.save());
    unawaited(_saveLocalTabs());
  }

  void activateConsoleByIndex(int index) {
    if (index < 0 || index >= consoles.length) return;
    activateConsole(consoles[index]);
  }

  void showOverview() {
    activeConsole = null;
    notifyListeners();
    unawaited(_saveLocalTabs());
  }

  void closeConsole(ConsoleSession console) {
    console.dispose();
    consoles.remove(console);
    if (activeConsole?.id == console.id) {
      activeConsole = consoles.isNotEmpty ? consoles.last : null;
    }
    notifyListeners();
    unawaited(_recovery?.save());
    unawaited(_saveLocalTabs());
  }

  Future<String?> terminateRemoteSession(
    RelayHost host,
    RemoteSession entry,
  ) async {
    if (host.isDemo) {
      final inv = inventories[host.id];
      if (inv != null) {
        inventories[host.id] = Inventory(
          platform: inv.platform,
          zmx: inv.zmx,
          tmux: inv.tmux,
          home: inv.home,
          entries: inv.entries.where((e) => e.id != entry.id).toList(),
        );
      }
      for (final c in consoles
          .where((c) => c.host.id == host.id && c.session.id == entry.id)
          .toList()) {
        closeConsole(c);
      }
      notifyListeners();
      return null;
    }
    try {
      final status = await sshEngine.terminateSession(host, entry);
      if (status == 'RELAY_SESSION_ENDED') {
        for (final c in consoles
            .where((c) => c.host.sameDestination(host) && c.session.id == entry.id)
            .toList()) {
          closeConsole(c);
        }
        await refreshHost(host);
        return null;
      }
      if (status == 'RELAY_SESSION_CHANGED') {
        return tr(
          'The original session ended or was replaced. No other session was deleted.',
        );
      }
      return tr(
        'The server did not confirm deletion of “{0}”. Check the session status.',
        [entry.name],
      );
    } catch (e) {
      return e.toString();
    }
  }

  // --- Remote Files & Upload ---

  Future<void> browseRemoteFiles({
    RelayHost? host,
    RemoteSession? session,
    String path = '.',
    String filter = '',
  }) async {
    final targetHost = host ?? activeConsole?.host ?? selectedHost;
    if (targetHost == null || targetHost.id == localHostId) return;
    final targetSession = session ??
        activeConsole?.session ??
        const RemoteSession(kind: SessionKind.plain, name: 'browse');

    loadingFiles = true;
    fileError = null;
    currentFilePath = path;
    fileSearchQuery = filter;
    notifyListeners();

    try {
      if (targetHost.isDemo) {
        final listing = DemoEngine.listingFor(path);
        final filtered = filter.isEmpty
            ? listing.entries
            : listing.entries
                .where(
                  (e) => e.name.toLowerCase().contains(filter.toLowerCase()),
                )
                .toList();
        currentListing = RemoteListing(
          path: listing.path,
          after: listing.after,
          fallback: listing.fallback,
          entries: filtered,
        );
      } else {
        currentListing = await sshEngine.listDirectory(
          targetHost,
          targetSession,
          path: path,
          filter: filter,
        );
      }
      currentFilePath = currentListing!.path;
    } catch (e) {
      fileError = e.toString();
    } finally {
      loadingFiles = false;
      notifyListeners();
    }
  }

  Future<RemotePreviewPayload> loadRemotePreview(
    RelayHost host,
    String remotePath, {
    RemoteSession? session,
  }) async {
    if (host.isDemo) {
      return DemoEngine.previewFor(remotePath);
    }
    return sshEngine.previewFile(
      host,
      session ?? const RemoteSession(kind: SessionKind.plain, name: 'preview'),
      remotePath: remotePath,
    );
  }

  Future<File> downloadRemotePath(
    RelayHost host,
    String remotePath, {
    RemoteSession? session,
    Directory? destination,
  }) async {
    final dir = destination ?? await getApplicationDocumentsDirectory();
    if (host.isDemo) {
      final payload = DemoEngine.previewFor(remotePath);
      final outFile = File('${dir.path}${Platform.pathSeparator}${payload.fileName}');
      await outFile.writeAsBytes(payload.bytes);
      return outFile;
    }
    return sshEngine.downloadPath(
      host,
      session ?? const RemoteSession(kind: SessionKind.plain, name: 'download'),
      remotePath: remotePath,
      localDirectory: dir,
    );
  }

  Future<String> uploadToActiveConsole(File file) async {
    final console = activeConsole;
    if (console == null) {
      throw const RemoteFailure('No active session.');
    }
    if (console.isLocal) {
      final quoted = SSHCommands.shellQuote(file.path);
      console.sendText('$quoted ');
      return file.path;
    }
    if (console.host.isDemo) {
      final fakePath =
          '/home/deploy/.local/share/relay/uploads/${file.uri.pathSegments.last}';
      console.sendText('$fakePath ');
      console.info = tr('Uploaded: {0}', [fakePath]);
      console.notifyListeners();
      return fakePath;
    }
    console.sending = true;
    console.notifyListeners();
    try {
      final remotePath = await sshEngine.uploadFile(console.host, file);
      console.sendText('$remotePath ');
      console.info = remotePath;
      return remotePath;
    } finally {
      console.sending = false;
      console.notifyListeners();
    }
  }

  // --- Appearance & Language ---

  Future<void> setTheme(RelayThemeSpec next) async {
    theme = next;
    await _prefs?.setString('relay.terminalTheme', next.id);
    notifyListeners();
  }

  Future<void> setLanguage(String code) async {
    languageCode = code;
    RelayLocalization.instance.setLanguage(code);
    await _prefs?.setString('relay.interfaceLanguage', code);
    notifyListeners();
  }

  Future<void> setFontSize(double size) async {
    fontSize = size.clamp(10.0, 26.0);
    await _prefs?.setDouble('relay.fontSize', fontSize);
    notifyListeners();
  }

  Future<void> zoomFont(double delta) => setFontSize(fontSize + delta);

  Future<void> setLineHeight(double value) async {
    lineHeight = value.clamp(1.0, 1.55);
    await _prefs?.setDouble('relay.lineHeight', lineHeight);
    notifyListeners();
  }

  Future<void> setWindowOpacity(double value) async {
    windowOpacity = value.clamp(0.70, 1.0);
    await _prefs?.setDouble('relay.opacity', windowOpacity);
    notifyListeners();
  }

  Future<void> setLettering(TerminalLettering next) async {
    lettering = next;
    await _prefs?.setString('relay.lettering', next.name);
    notifyListeners();
  }

  void toggleSidebar() {
    sidebarVisible = !sidebarVisible;
    notifyListeners();
  }

  void setCardView(bool cards) {
    cardView = cards;
    _prefs?.setBool('relay.cardView', cards);
    notifyListeners();
  }

  void toggleServerFolded(String serverId) {
    if (foldedServers.contains(serverId)) {
      foldedServers.remove(serverId);
    } else {
      foldedServers.add(serverId);
    }
    notifyListeners();
  }

  void toggleServerExpanded(String serverId) {
    if (expandedServerSessions.contains(serverId)) {
      expandedServerSessions.remove(serverId);
    } else {
      expandedServerSessions.add(serverId);
    }
    notifyListeners();
  }

  Future<void> removeKnownHost(String hostKey) async {
    await credentials.removeKnownHost(hostKey);
    notifyListeners();
  }

  Future<void> copyToClipboard(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    _recovery?.dispose();
    for (final c in consoles) {
      c.dispose();
    }
    super.dispose();
  }
}
