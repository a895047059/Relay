import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:relay_app/core/models/host.dart';
import 'package:relay_app/core/models/remote_file.dart';
import 'package:relay_app/core/models/session.dart';
import 'package:relay_app/core/protocol/remote_file_protocol.dart';
import 'package:relay_app/core/protocol/session_recovery.dart';
import 'package:relay_app/core/protocol/ssh_commands.dart';
import 'package:relay_app/core/services/localization.dart';
import 'package:relay_app/core/services/theme_registry.dart';

void main() {
  final protocolDir = Directory('../../Shared/Protocol');
  final goldenFile = File('${protocolDir.path}/golden_cases.json');
  final localesFile = File('${protocolDir.path}/locales.json');
  final themesFile = File('${protocolDir.path}/themes.json');

  late Map<String, dynamic> golden;

  setUpAll(() {
    expect(goldenFile.existsSync(), isTrue,
        reason: 'Shared/Protocol/golden_cases.json must exist');
    golden = jsonDecode(goldenFile.readAsStringSync()) as Map<String, dynamic>;
    RelayLocalization.instance.loadFromJsonString(localesFile.readAsStringSync());
    ThemeRegistry.instance.loadFromJsonString(themesFile.readAsStringSync());
  });

  test('bundled assets match Shared/Protocol sources', () {
    final assetLocales = File('assets/protocol/locales.json');
    final assetThemes = File('assets/protocol/themes.json');
    expect(assetLocales.existsSync(), isTrue);
    expect(assetThemes.existsSync(), isTrue);
    expect(
      jsonDecode(assetLocales.readAsStringSync()),
      equals(jsonDecode(localesFile.readAsStringSync())),
    );
    expect(
      jsonDecode(assetThemes.readAsStringSync()),
      equals(jsonDecode(themesFile.readAsStringSync())),
    );
    expect(ThemeRegistry.instance.themes.length, 12);
    expect(ThemeRegistry.instance.lightThemes.length, 6);
    expect(ThemeRegistry.instance.darkThemes.length, 6);
    expect(RelayLocalization.instance.languages.length, 10);
    expect(RelayLocalization.instance.entryCount, greaterThanOrEqualTo(498));
  });

  test('golden: shellQuote', () {
    for (final item in (golden['shellQuote'] as List).cast<Map<String, dynamic>>()) {
      expect(
        SSHCommands.shellQuote(item['input'] as String),
        equals(item['expected']),
        reason: 'shellQuote(${item['input']})',
      );
    }
  });

  test('golden: hostSafe', () {
    for (final item in (golden['hostSafe'] as List).cast<Map<String, dynamic>>()) {
      expect(
        RelayHost.isSafe(item['input'] as String),
        equals(item['expected']),
        reason: 'hostSafe(${item['input']})',
      );
    }
  });

  test('golden: hostConfigTokenize', () {
    for (final item
        in (golden['hostConfigTokenize'] as List).cast<Map<String, dynamic>>()) {
      expect(
        HostReader.tokenize(item['line'] as String),
        equals((item['expected'] as List).cast<String>()),
        reason: 'tokenize(${item['line']})',
      );
    }
  });

  test('golden: sessionValidName', () {
    for (final item
        in (golden['sessionValidName'] as List).cast<Map<String, dynamic>>()) {
      final kind = SessionKind.fromRaw(item['kind'] as String);
      expect(
        RemoteSession.validNameFor(item['name'] as String, kind),
        equals(item['expected']),
        reason: 'validNameFor(${item['name']}, $kind)',
      );
    }
  });

  test('golden: sessionInstanceID', () {
    for (final item
        in (golden['sessionInstanceID'] as List).cast<Map<String, dynamic>>()) {
      final kind = SessionKind.fromRaw(item['kind'] as String);
      final s = RemoteSession(
        kind: kind,
        name: 'test',
        instance: item['instance'] as String,
      );
      expect(
        s.hasInstanceId,
        equals(item['expected']),
        reason: 'hasInstanceId($kind, ${item['instance']})',
      );
    }
  });

  test('golden: taskName and liveTitle', () {
    for (final item in (golden['taskName'] as List).cast<Map<String, dynamic>>()) {
      expect(
        RemoteSession.taskName(
          item['title'] as String,
          program: item['program'] as String,
        ),
        equals(item['expected']),
        reason: 'taskName(${item['title']}, ${item['program']})',
      );
    }
    for (final item in (golden['liveTitle'] as List).cast<Map<String, dynamic>>()) {
      expect(
        RemoteSession.liveTitle(
          item['title'] as String,
          program: item['program'] as String,
        ),
        equals(item['expected']),
        reason: 'liveTitle(${item['title']}, ${item['program']})',
      );
    }
    final existing = {'amber-10', 'cedar-42'};
    final generated = RemoteSession.randomName(excluding: existing);
    expect(existing.contains(generated), isFalse);
    expect(RemoteSession.validNameFor(generated, SessionKind.zmx), isTrue);
    expect(RemoteSession.validNameFor(generated, SessionKind.tmux), isTrue);

    // 160-rune truncation must not split non-BMP emoji surrogate pairs, and ALM/BOM must be stripped.
    final emojiTitle = List.filled(180, '🚀').join();
    final truncated = RemoteSession.liveTitle(emojiTitle);
    expect(truncated, isNotNull);
    expect(truncated!.runes.length, equals(160));
    expect(RemoteSession.liveTitle('\uFEFF\u061C修复标题'), equals('修复标题'));
  });

  test('golden: inventoryParse', () {
    for (final item
        in (golden['inventoryParse'] as List).cast<Map<String, dynamic>>()) {
      final parsed = Inventory.parse(item['raw'] as String);
      final exp = item['expected'] as Map<String, dynamic>;
      expect(parsed.platform, equals(exp['platform']));
      expect(parsed.home, equals(exp['home']));
      expect(parsed.zmx, equals(exp['zmx']));
      expect(parsed.tmux, equals(exp['tmux']));
      final expEntries = (exp['entries'] as List).cast<Map<String, dynamic>>();
      expect(parsed.entries.length, equals(expEntries.length));
      for (var i = 0; i < expEntries.length; i++) {
        final actual = parsed.entries[i];
        final want = expEntries[i];
        expect(actual.kind.rawValue, equals(want['kind']));
        expect(actual.name, equals(want['name']));
        expect(actual.program, equals(want['program']));
        expect(actual.connected, equals(want['connected']));
        expect(actual.legacySymbols, equals(want['legacySymbols']));
        expect(actual.instance, equals(want['instance']));
        expect(actual.taskTitle, equals(want['taskTitle']));
      }
    }
  });

  test('golden: sessionCommands', () {
    for (final item
        in (golden['sessionCommands'] as List).cast<Map<String, dynamic>>()) {
      final action = item['action'] as String;
      final kindStr = (item['kind'] as String).toLowerCase();
      final kind = kindStr == 'zmx'
          ? SessionKind.zmx
          : kindStr == 'tmux'
              ? SessionKind.tmux
              : SessionKind.plain;
      final session = RemoteSession(
        kind: kind,
        name: item['name'] as String,
        instance: (item['instance'] as String?) ?? '',
      );
      String cmd;
      switch (action) {
        case 'connect':
          cmd = SSHCommands.connectCommand(
            session,
            allowRecreate: (item['allowRecreate'] as bool?) ?? true,
          );
          break;
        case 'resume':
          cmd = SSHCommands.resumeCommand(
            session,
            mismatchNonce: item['mismatchNonce'] as String?,
          );
          break;
        case 'create':
          cmd = SSHCommands.sessionCommand(
                session,
                create: true,
                codex: (item['codex'] as bool?) ?? false,
              ) ??
              '';
          break;
        case 'kill':
          cmd = SSHCommands.terminationCommand(session);
          break;
        default:
          fail('Unknown action $action');
      }
      if (item.containsKey('expectedExact')) {
        expect(cmd, equals(item['expectedExact']), reason: 'action=$action');
      }
      if (item['expectedContains'] != null) {
        for (final sub in (item['expectedContains'] as List).cast<String>()) {
          expect(cmd, contains(sub), reason: 'action=$action missing $sub');
        }
      }
      if (item['expectedNotContains'] != null) {
        for (final sub
            in (item['expectedNotContains'] as List).cast<String>()) {
          expect(cmd, isNot(contains(sub)),
              reason: 'action=$action should not contain $sub');
        }
      }
    }
  });

  test('golden: safeName', () {
    for (final item in (golden['safeName'] as List).cast<Map<String, dynamic>>()) {
      final input = item.containsKey('repeatChar')
          ? (item['repeatChar'] as String) * (item['repeatCount'] as int)
          : item['name'] as String;
      expect(
        FileQuery.safeName(input),
        equals(item['expected']),
        reason: 'safeName(${item['name']})',
      );
    }
  });

  test('golden: resolvedDownloadName', () {
    for (final item in (golden['resolvedDownloadName'] as List)
        .cast<Map<String, dynamic>>()) {
      expect(
        FileQuery.resolvedDownloadName(
          headerName: item['headerName'] as String?,
          queryPath: item['queryPath'] as String,
          isZip: item['isZip'] as bool,
        ),
        equals(item['expected']),
      );
    }
  });

  test('golden: terminalFilePathParse', () {
    for (final item in (golden['terminalFilePathParse'] as List)
        .cast<Map<String, dynamic>>()) {
      expect(
        TerminalFilePath.parse(
          item['raw'] as String,
          explicit: item['explicit'] as bool,
        ),
        equals(item['expected']),
        reason: 'parse(${item['raw']})',
      );
    }
  });

  test('golden: terminalFilePathResolve', () {
    for (final item in (golden['terminalFilePathResolve'] as List)
        .cast<Map<String, dynamic>>()) {
      expect(
        TerminalFilePath.resolve(
          link: item['link'] as String?,
          explicit: item['explicit'] as bool,
          row: item['row'] as String,
          offset: item['offset'] as int,
        ),
        equals(item['expected']),
        reason: 'resolve(${item['row']} @ ${item['offset']})',
      );
    }
  });

  test('golden: terminalFilePathThinkingContext', () {
    final cases = (golden['terminalFilePathThinkingContext'] as List)
        .cast<Map<String, dynamic>>();
    expect(cases, isNotEmpty);
    for (final item in cases) {
      expect(
        TerminalFilePath.isThinkingContext(
          item['row'] as String,
          previousRows:
              ((item['previousRows'] as List?) ?? const []).cast<String>(),
          isDimOrItalic: (item['isDimOrItalic'] as bool?) ?? false,
        ),
        equals(item['expected']),
        reason:
            'isThinkingContext(${item['row']}, prev=${item['previousRows']}, dim=${item['isDimOrItalic']})',
      );
    }
    // Thinking context suppresses both implicit and explicit OSC-8 file links
    expect(
      TerminalFilePath.resolve(
        link: 'file:///tmp/Console.swift',
        explicit: true,
        row: '  └ Read Sources/Relay/Console.swift',
        offset: 12,
      ),
      isNull,
    );
  });

  test('golden: previewKindAndDetect', () {
    for (final item in (golden['previewKindAndDetect'] as List)
        .cast<Map<String, dynamic>>()) {
      final path = item['path'] as String;
      Uint8List bytes;
      if (item.containsKey('prefixBase64')) {
        bytes = base64Decode(item['prefixBase64'] as String);
      } else {
        bytes = Uint8List.fromList(utf8.encode(item['prefixUtf8'] as String));
      }
      expect(
        PreviewKind.fromPath(path)?.rawValue,
        equals(item['expectedKind']),
        reason: 'fromPath($path)',
      );
      expect(
        PreviewKind.detect(bytes, path)?.rawValue,
        equals(item['expectedDetect']),
        reason: 'detect($path)',
      );
    }
  });

  test('golden: sessionIdle', () {
    for (final item
        in (golden['sessionIdle'] as List).cast<Map<String, dynamic>>()) {
      final elapsedSec = (item['elapsed'] as num).toDouble();
      final duration = Duration(milliseconds: (elapsedSec * 1000).round());
      final lang = item['language'] as String;
      String tr(String key, [List<Object> args = const []]) =>
          RelayLocalization.instance.tr(key, args, lang);
      expect(
        SessionIdle.label(duration, tr),
        equals(item['expectedLabel']),
        reason: 'label($elapsedSec, $lang)',
      );
      expect(
        SessionIdle.compact(duration, tr),
        equals(item['expectedCompact']),
        reason: 'compact($elapsedSec, $lang)',
      );
    }
  });

  test('golden: localization', () {
    for (final item
        in (golden['localization'] as List).cast<Map<String, dynamic>>()) {
      final lang = item['language'] as String;
      final source = item['source'] as String;
      final args = (item['args'] as List).cast<Object>();
      expect(
        RelayLocalization.instance.tr(source, args, lang),
        equals(item['expected']),
        reason: 'tr($lang, $source, $args)',
      );
    }
  });

  test('golden: sessionActivity', () {
    for (final item
        in (golden['sessionActivity'] as List).cast<Map<String, dynamic>>()) {
      expect(
        SessionActivity.isRunningInText(item['text'] as String),
        equals(item['expectedRunning']),
      );
    }
  });

  test('golden: authFailureGuard', () {
    for (final item
        in (golden['authFailureGuard'] as List).cast<Map<String, dynamic>>()) {
      expect(
        SessionRecoveryEngine.isAuthOrHostKeyFailure(item['tail'] as String),
        equals(item['expectedBlocked']),
      );
    }
  });

  test('golden: sshOptions', () {
    final expected = (golden['sshOptions'] as List).cast<String>();
    expect(SSHCommands.sshOptions, equals(expected));
  });

  test('golden: transientDisconnectOutput', () {
    for (final item in (golden['transientDisconnectOutput'] as List)
        .cast<Map<String, dynamic>>()) {
      expect(
        SessionRecoveryEngine.isTransientDisconnectOutput(
          item['tail'] as String,
        ),
        equals(item['expected']),
        reason: 'transientDisconnectOutput(${item['tail']})',
      );
    }
  });

  test('golden: recoveryShouldReconnect', () {
    for (final item in (golden['recoveryShouldReconnect'] as List)
        .cast<Map<String, dynamic>>()) {
      expect(
        SessionRecoveryEngine.shouldReconnect(
          exitCode: item['exitCode'] as int?,
          tail: item['tail'] as String,
          hasInstanceId: item['hasInstanceID'] as bool,
          isPersistent: item['isPersistent'] as bool,
        ),
        equals(item['expected']),
        reason: 'recoveryShouldReconnect($item)',
      );
    }
  });

  test('golden: recoveryRetryDelays', () {
    for (final item in (golden['recoveryRetryDelays'] as List)
        .cast<Map<String, dynamic>>()) {
      expect(
        SessionRecoveryEngine.retryDelayForAttempt(item['attempt'] as int),
        equals(item['expectedDelay']),
        reason: 'recoveryRetryDelays(${item['attempt']})',
      );
    }
  });
}
