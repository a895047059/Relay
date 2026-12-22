import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:relay_app/core/models/host.dart';
import 'package:relay_app/core/models/open_session.dart';
import 'package:relay_app/core/models/remote_file.dart';
import 'package:relay_app/core/models/session.dart';
import 'package:relay_app/core/protocol/remote_file_protocol.dart';
import 'package:relay_app/core/protocol/session_recovery.dart';
import 'package:relay_app/core/protocol/ssh_commands.dart';
import 'package:relay_app/core/services/credential_store.dart';
import 'package:relay_app/core/services/ssh_engine.dart';
import 'package:relay_app/core/state/workspace_controller.dart';
import 'package:relay_app/ui/desktop/desktop_overview.dart';

void main() {
  group('HostReader SSH config parsing', () {
    test('parses # @group, # @desc, quoted IdentityFile, and Include globs', () {
      final tmp = Directory.systemTemp.createTempSync('relay_ssh_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final confDir = Directory('${tmp.path}/conf.d')..createSync();
      File('${confDir.path}/prod.conf').writeAsStringSync('''
Host prod-a
  HostName 10.0.0.10
  User deploy
  Port 2222
  IdentityFile "~/my keys/prod_ed25519"
''');
      File('${tmp.path}/config').writeAsStringSync('''
# @group Office（北京）
# @desc Build Box
Host build-1
  HostName 192.168.1.50 # inline comment
  User lyq
  Port=2200

Include "conf.d/*.conf"

Host *
  ServerAliveInterval 15
''');

      final reader = HostReader(folder: tmp, homeDirectory: '/Users/tester');
      final hosts = reader.load();
      expect(hosts.length, 2);

      expect(hosts[0].id, 'build-1');
      expect(hosts[0].name, 'Build Box');
      expect(hosts[0].group, '北京');
      expect(hosts[0].address, '192.168.1.50');
      expect(hosts[0].port, '2200');

      expect(hosts[1].id, 'prod-a');
      expect(hosts[1].group, 'prod');
      expect(hosts[1].identity, '/Users/tester/my keys/prod_ed25519');
    });

    test('Host.compareByName uses natural sorting', () {
      const a = RelayHost(id: '2', name: 'server-2', group: 'SSH');
      const b = RelayHost(id: '10', name: 'server-10', group: 'SSH');
      expect(RelayHost.compareByName(a, b), lessThan(0));
    });
  });

  group('SessionRecoveryEngine', () {
    const host = RelayHost(
      id: 'srv-1',
      name: 'Server 1',
      group: 'SSH',
      address: '10.0.0.1',
      user: 'root',
      port: '22',
      custom: true,
    );

    test('lossy decoding skips corrupted tab without losing valid tabs', () {
      final storage = MemoryRecoveryStorage();
      final validTab = PersistedSessionTab(
        hostId: host.id,
        destination: host.destinationFingerprint(),
        kind: SessionKind.zmx,
        name: 'work',
        instance: '101-1700000000',
        lastActionMs: 1700000000000,
        active: true,
      );
      storage.setString(
        PersistedSessionsSnapshot.storageKey,
        jsonEncode({
          'buildNumber': 30,
          'tabs': [
            {'hostID': 12345, 'broken': true},
            validTab.toJson(),
          ],
        }),
      );

      final engine = SessionRecoveryEngine(
        storage: storage,
        buildNumber: 30,
        getHosts: () => const [host],
        getTabs: () => const [],
        getActiveTabId: () => null,
        inspectHost: (_) async => const Inventory(platform: 'linux-x86_64'),
        onResumeSession: (_, _, _) async {},
        onNeedsNegotiation: (_) {},
        onTabUpdated: (_) {},
      );
      final restored = engine.restoreSnapshot();
      expect(restored.length, 1);
      expect(restored.first.name, 'work');
      expect(restored.first.resolve(const [host]), isNotNull);
    });

    test('auth failure guard stops automatic retry', () async {
      final storage = MemoryRecoveryStorage();
      var probeCount = 0;
      final tab = RecoverableTabState(
        id: 't1',
        host: host,
        session: const RemoteSession(
          kind: SessionKind.zmx,
          name: 'dev',
          instance: '100-1700000001',
        ),
        ended: true,
        disconnected: true,
        tailText: 'Permission denied (publickey).',
      );
      final engine = SessionRecoveryEngine(
        storage: storage,
        buildNumber: 30,
        delays: const [0],
        getHosts: () => const [host],
        getTabs: () => [tab],
        getActiveTabId: () => 't1',
        inspectHost: (_) async {
          probeCount++;
          return const Inventory(platform: 'linux-x86_64');
        },
        onResumeSession: (_, _, _) async {},
        onNeedsNegotiation: (_) {},
        onTabUpdated: (_) {},
      );

      await engine.onTabChanged(tab);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(probeCount, 0);
      expect(tab.retryPending, isFalse);
      engine.dispose();
    });

    test('networkReturned interrupts long backoff and resumes live session immediately',
        () async {
      final storage = MemoryRecoveryStorage();
      var resumedInstance = '';
      var probeCalls = 0;
      final tab = RecoverableTabState(
        id: 't1',
        host: host,
        session: const RemoteSession(
          kind: SessionKind.zmx,
          name: 'dev',
          instance: '100-1700000001',
        ),
        ended: true,
        disconnected: true,
      );

      final engine = SessionRecoveryEngine(
        storage: storage,
        buildNumber: 30,
        delays: const [60], // 60s backoff would not fire on its own
        getHosts: () => const [host],
        getTabs: () => [tab],
        getActiveTabId: () => 't1',
        inspectHost: (_) async {
          probeCalls++;
          return const Inventory(
            platform: 'linux-x86_64',
            zmx: true,
            entries: [
              RemoteSession(
                kind: SessionKind.zmx,
                name: 'dev',
                instance: '100-1700000001',
              ),
            ],
          );
        },
        onResumeSession: (_, _, matched) async {
          resumedInstance = matched.instance;
          tab.ended = false;
          tab.disconnected = false;
        },
        onNeedsNegotiation: (_) {},
        onTabUpdated: (_) {},
      );

      await engine.onTabChanged(tab);
      expect(probeCalls, 0);
      engine.setNetworkOnline(false);
      engine.setNetworkOnline(true);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(probeCalls, 1);
      expect(resumedInstance, '100-1700000001');
      engine.dispose();
    });

    test('triggers needsNegotiation when remote session vanished', () async {
      final storage = MemoryRecoveryStorage();
      var negotiated = false;
      final tab = RecoverableTabState(
        id: 't2',
        host: host,
        session: const RemoteSession(
          kind: SessionKind.zmx,
          name: 'gone',
          instance: '100-1700000001',
        ),
        ended: true,
        disconnected: true,
      );

      final engine = SessionRecoveryEngine(
        storage: storage,
        buildNumber: 30,
        delays: const [0],
        getHosts: () => const [host],
        getTabs: () => [tab],
        getActiveTabId: () => 't2',
        inspectHost: (_) async =>
            const Inventory(platform: 'linux-x86_64', zmx: true, entries: []),
        onResumeSession: (_, _, _) async {},
        onNeedsNegotiation: (_) => negotiated = true,
        onTabUpdated: (_) {},
      );

      await engine.onTabChanged(tab);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(negotiated, isTrue);
      expect(tab.needsNegotiation, isTrue);
      engine.dispose();
    });
  });

  group('Protocol edge cases', () {
    test('nonce OSC mismatch detection & upload path validation', () {
      expect(
        SSHCommands.matchesMismatchNonce(
          '\x1b]0;RELAY_MISMATCH_42\x07',
          'RELAY_MISMATCH_42',
        ),
        isTrue,
      );
      expect(
        SSHCommands.matchesMismatchNonce('normal title', 'RELAY_MISMATCH_42'),
        isFalse,
      );

      final ok = SSHCommands.parseUploadPath(
        'R_UPLOAD_abc\t/home/dev/.local/share/relay/uploads/upload-abc.png\n',
        marker: 'R_UPLOAD_abc\t',
        expectedName: 'upload-abc.png',
      );
      expect(ok, '/home/dev/.local/share/relay/uploads/upload-abc.png');

      expect(
        () => SSHCommands.parseUploadPath(
          'R_UPLOAD_abc\t/home/dev/../evil/upload-abc.png\n',
          marker: 'R_UPLOAD_abc\t',
          expectedName: 'upload-abc.png',
        ),
        throwsA(isA<RemoteFailure>()),
      );
    });

    test('FileQuery rejects NUL bytes and builds isolated python3 -I command', () {
      final good = FileQuery(
        session: const RemoteSession(kind: SessionKind.zmx, name: 'dev'),
        path: '/tmp/report.txt',
        action: 'preview',
      );
      final cmd = good.buildCommand();
      expect(cmd, contains('exec python3 -I -c '));
      expect(good.hint, 'text');

      final bad = FileQuery(
        session: const RemoteSession(kind: SessionKind.zmx, name: 'dev'),
        path: '/tmp/a\x00b',
      );
      expect(bad.buildCommand, throwsA(isA<RemoteFailure>()));
    });

    test('DesktopOverview pagination clamping handles shrinking lists', () {
      expect(DesktopOverview.clampedPage(5, 2), 1);
      expect(DesktopOverview.clampedPage(-1, 3), 0);
      expect(DesktopOverview.stepPage(0, -1, 3), 0);
      expect(DesktopOverview.stepPage(1, 1, 3), 2);
      expect(DesktopOverview.stepPage(2, 1, 3), 2);
    });

    test('TOFU fingerprint does not double-hash dartssh2 UTF-8 SHA256 bytes', () {
      const dartssh2Fp = 'SHA256:nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8';
      final utf8Bytes = Uint8List.fromList(utf8.encode(dartssh2Fp));
      expect(SshEngine.formatSha256Fingerprint(utf8Bytes), equals(dartssh2Fp));

      // Raw binary key bytes still hash into standard SHA256:<base64> without padding
      final rawBlob = Uint8List.fromList([0, 0, 0, 11, 115, 115, 104, 45, 101, 100]);
      final hashed = SshEngine.formatSha256Fingerprint(rawBlob);
      expect(hashed, startsWith('SHA256:'));
      expect(hashed.contains('='), isFalse);

      // Known-host key normalizes hostname casing
      final store = CredentialStore(memoryOnly: true);
      expect(store.knownHostKey('Prod.Example.COM', 22), 'prod.example.com:22');
    });

    test('Image preview enforces 64 million pixel limit from PNG headers', () {
      Uint8List fakePng(int w, int h) {
        final b = ByteData(24);
        final sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
        for (var i = 0; i < 8; i++) {
          b.setUint8(i, sig[i]);
        }
        b.setUint32(8, 13);
        b.setUint8(12, 0x49); // I
        b.setUint8(13, 0x48); // H
        b.setUint8(14, 0x44); // D
        b.setUint8(15, 0x52); // R
        b.setUint32(16, w);
        b.setUint32(20, h);
        return b.buffer.asUint8List();
      }

      expect(PreviewKind.isAllowedImageDimensions(8000, 8000), isTrue);
      expect(PreviewKind.isAllowedImageDimensions(8001, 8000), isFalse);
      expect(PreviewKind.isImageWithinPixelLimit(fakePng(4000, 3000)), isTrue);
      expect(PreviewKind.isImageWithinPixelLimit(fakePng(10000, 10000)), isFalse);
    });

    test('Sticky Ctrl and Alt modifiers transform soft-keyboard terminal input', () {
      expect(
        ConsoleSession.applyStickyModifiers('d', ctrl: true, alt: false),
        '\x04',
      );
      expect(
        ConsoleSession.applyStickyModifiers('L', ctrl: true, alt: false),
        '\x0c',
      );
      expect(
        ConsoleSession.applyStickyModifiers('c', ctrl: true, alt: false),
        '\x03',
      );
      expect(
        ConsoleSession.applyStickyModifiers('b', ctrl: false, alt: true),
        '\x1bb',
      );
    });
  });
}
