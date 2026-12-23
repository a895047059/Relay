import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:path/path.dart' as p;

import '../models/host.dart';
import '../models/remote_file.dart';
import '../models/session.dart';
import '../protocol/remote_file_protocol.dart';
import '../protocol/ssh_commands.dart';
import 'credential_store.dart';

class HostKeyVerificationRequest {
  const HostKeyVerificationRequest({
    required this.host,
    required this.port,
    required this.keyType,
    required this.fingerprintSha256,
    this.previousFingerprint,
  });

  final String host;
  final int port;
  final String keyType;
  final String fingerprintSha256;
  final String? previousFingerprint;

  bool get isChanged => previousFingerprint != null;
}

typedef HostKeyPromptHandler = Future<bool> Function(
  HostKeyVerificationRequest request,
);

class SshInteractiveHandle {
  SshInteractiveHandle({
    required this.client,
    required this.session,
  }) {
    session.done.then(
      (_) => _sessionClosed = true,
      onError: (_) => _sessionClosed = true,
    );
    client.done.then(
      (_) => _clientClosed = true,
      onError: (_) => _clientClosed = true,
    );
  }

  final SSHClient client;
  final SSHSession session;
  bool _sessionClosed = false;
  bool _clientClosed = false;

  bool get isAlive => !_sessionClosed && !_clientClosed && !client.isClosed;
  int? get exitCode => session.exitCode;

  Stream<Uint8List> get stdout => session.stdout;
  Stream<Uint8List> get stderr => session.stderr;
  Future<void> get done => session.done;

  void writeText(String data) {
    session.write(Uint8List.fromList(utf8.encode(data)));
  }

  void writeBytes(Uint8List bytes) {
    session.write(bytes);
  }

  void resize(int cols, int rows) {
    if (cols > 0 && rows > 0) {
      session.resizeTerminal(cols, rows);
    }
  }

  void close() {
    try {
      session.close();
    } catch (_) {}
    try {
      client.close();
    } catch (_) {}
  }
}

/// Pure-Dart SSH2 transport engine backed by `dartssh2` with:
/// - TOFU host key fingerprint verification + changed-key security blocking
/// - OpenSSH Ed25519 / ECDSA / RSA private keys + password + keyboard-interactive auth
/// - Relay `SSH.probe`, `connectCommand`, `resumeCommand`, `terminationCommand`
/// - Relay `RemoteFileCommand` Python 3 streaming directory browse, preview, download, ZIP
/// - Relay streaming file upload with `R_UPLOAD_<token>` verification
class SshEngine {
  SshEngine({
    required this.credentials,
    this.onVerifyUnknownHostKey,
    this.onHostKeyChanged,
  });

  static const Duration defaultKeepAliveInterval = Duration(seconds: 10);

  final CredentialStore credentials;
  HostKeyPromptHandler? onVerifyUnknownHostKey;
  Future<void> Function(HostKeyVerificationRequest request)? onHostKeyChanged;

  static final RegExp _encodedSha256Pattern =
      RegExp(r'^SHA256:[A-Za-z0-9+/=]{32,64}$');

  /// Normalizes host key fingerprint bytes received from `dartssh2` `onVerifyHostKey`.
  /// In `dartssh2 2.22.x`, `fingerprint` is already UTF-8 encoded `SHA256:<base64>`.
  /// Passing already-formatted bytes through directly avoids double-hashing, while
  /// raw public-key bytes still get hashed into standard OpenSSH `SHA256:<base64>`.
  static String formatSha256Fingerprint(Uint8List fingerprintBytes) {
    try {
      final decoded = utf8.decode(fingerprintBytes, allowMalformed: false);
      if (_encodedSha256Pattern.hasMatch(decoded)) {
        return decoded.replaceAll('=', '');
      }
    } catch (_) {
      // Not UTF-8 text; treat as raw key blob bytes below.
    }
    final digest = sha256.convert(fingerprintBytes);
    final b64 = base64Encode(digest.bytes).replaceAll('=', '');
    return 'SHA256:$b64';
  }

  Future<List<SSHKeyPair>> _loadIdentities(RelayHost host) async {
    final pairs = <SSHKeyPair>[];
    final secretId = host.secretId ?? host.id;
    final storedPem = await credentials.readPrivateKey(secretId);
    final storedPass = await credentials.readPassphrase(secretId);

    if (storedPem != null && storedPem.trim().isNotEmpty) {
      try {
        pairs.addAll(SSHKeyPair.fromPem(storedPem, storedPass));
      } catch (e) {
        throw RemoteFailure('Could not decode private key: $e');
      }
    }

    // On desktop, also try host.identity file or standard ~/.ssh/id_* files if automatic/key.
    if (pairs.isEmpty &&
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      final candidates = <String>[
        if (host.identity != null && host.identity!.isNotEmpty) host.identity!,
        if (host.effectiveLogin == LoginMethod.automatic) ...[
          p.join(HostReader.defaultHomeDirectory(), '.ssh', 'id_ed25519'),
          p.join(HostReader.defaultHomeDirectory(), '.ssh', 'id_ecdsa'),
          p.join(HostReader.defaultHomeDirectory(), '.ssh', 'id_rsa'),
        ],
      ];
      for (final path in candidates) {
        final file = File(path);
        if (!file.existsSync()) continue;
        try {
          final pem = await file.readAsString();
          if (SSHKeyPair.isEncryptedPem(pem) &&
              (storedPass == null || storedPass.isEmpty)) {
            continue;
          }
          pairs.addAll(SSHKeyPair.fromPem(pem, storedPass));
          if (pairs.isNotEmpty) break;
        } catch (_) {}
      }
    }
    return pairs;
  }

  Future<SSHClient> connect(
    RelayHost host, {
    Duration timeout = const Duration(seconds: 10),
    String? overridePassword,
  }) async {
    final targetHost = host.effectiveHost;
    final targetPort = host.effectivePort;
    final username = host.user.isNotEmpty
        ? host.user
        : (Platform.environment['USER'] ??
            Platform.environment['USERNAME'] ??
            'root');

    final SSHSocket socket;
    try {
      socket = await SSHSocket.connect(
        targetHost,
        targetPort,
        timeout: timeout,
      );
    } catch (e) {
      throw RemoteFailure(
        'Could not connect to $targetHost:$targetPort ($e)',
        temporary: true,
      );
    }

    final identities = host.effectiveLogin == LoginMethod.password
        ? const <SSHKeyPair>[]
        : await _loadIdentities(host);
    final secretId = host.secretId ?? host.id;
    final savedPassword =
        overridePassword ?? await credentials.readPassword(secretId);

    String? hostKeyBlockError;
    final knownKey = credentials.knownHostKey(targetHost, targetPort);

    final client = SSHClient(
      socket,
      username: username,
      identities: identities.isEmpty ? null : identities,
      keepAliveInterval: defaultKeepAliveInterval,
      handshakeTimeout: timeout,
      authTimeout: const Duration(seconds: 15),
      onVerifyHostKey: (String type, Uint8List fingerprintBytes) async {
        final fp = formatSha256Fingerprint(fingerprintBytes);
        final known = credentials.loadKnownHosts();
        final existing = known[knownKey];
        if (existing != null) {
          if (existing.fingerprintSha256 == fp && existing.keyType == type) {
            return true;
          }
          final req = HostKeyVerificationRequest(
            host: targetHost,
            port: targetPort,
            keyType: type,
            fingerprintSha256: fp,
            previousFingerprint:
                '${existing.keyType} ${existing.fingerprintSha256}',
          );
          hostKeyBlockError =
              'REMOTE HOST IDENTIFICATION HAS CHANGED for $targetHost:$targetPort. Expected ${existing.keyType} ${existing.fingerprintSha256}, got $type $fp.';
          if (onHostKeyChanged != null) {
            await onHostKeyChanged!(req);
          }
          return false;
        }
        final req = HostKeyVerificationRequest(
          host: targetHost,
          port: targetPort,
          keyType: type,
          fingerprintSha256: fp,
        );
        final accepted = onVerifyUnknownHostKey != null
            ? await onVerifyUnknownHostKey!(req)
            : false;
        if (accepted) {
          await credentials.saveKnownHost(
            KnownHostRecord(
              hostKey: knownKey,
              keyType: type,
              fingerprintSha256: fp,
              firstSeenIso: DateTime.now().toUtc().toIso8601String(),
            ),
          );
          return true;
        }
        hostKeyBlockError =
            'Host key verification rejected for $targetHost:$targetPort.';
        return false;
      },
      onPasswordRequest: () => savedPassword,
      onUserInfoRequest: (request) {
        if (savedPassword == null) return null;
        return List<String>.filled(request.prompts.length, savedPassword);
      },
    );

    try {
      await client.authenticated;
    } catch (e) {
      client.close();
      if (hostKeyBlockError != null) {
        throw RemoteFailure(hostKeyBlockError!);
      }
      final msg = e.toString();
      if (msg.contains('auth') ||
          msg.contains('Auth') ||
          msg.contains('Permission')) {
        throw const RemoteFailure(
          'Permission denied. Check the username, password or private key.',
        );
      }
      throw RemoteFailure(
        'SSH connection failed: $msg',
        temporary: true,
      );
    }
    return client;
  }

  Future<String> runCommand(
    RelayHost host,
    String command, {
    Duration timeout = const Duration(seconds: 15),
    int maxBytes = SSHCommands.maxOutputBytes,
  }) async {
    final client = await connect(host, timeout: timeout);
    try {
      final session = await client.execute(command);
      final chunks = BytesBuilder(copy: false);
      final doneSub = Completer<void>();

      void onData(Uint8List data) {
        if (chunks.length + data.length > maxBytes) {
          session.close();
          if (!doneSub.isCompleted) {
            doneSub.completeError(
              const RemoteFailure('Remote command output exceeded safety limit.'),
            );
          }
          return;
        }
        chunks.add(data);
      }

      final s1 = session.stdout.listen(onData);
      final s2 = session.stderr.listen(onData);
      await Future.any([
        session.done.then((_) {
          if (!doneSub.isCompleted) doneSub.complete();
        }),
        doneSub.future,
      ]).timeout(timeout, onTimeout: () {
        session.close();
        throw const RemoteFailure('Remote command timed out.', temporary: true);
      });
      await s1.cancel();
      await s2.cancel();
      return utf8.decode(chunks.takeBytes(), allowMalformed: true);
    } finally {
      client.close();
    }
  }

  Future<Inventory> probe(RelayHost host) async {
    final output = await runCommand(host, SSHCommands.probe);
    final inv = Inventory.parse(output);
    if (inv.platform.isEmpty) {
      throw const RemoteFailure(
        'No session list returned. You can still connect via SSH.',
        temporary: true,
      );
    }
    return inv;
  }

  Future<SshInteractiveHandle> openInteractive(
    RelayHost host, {
    String? remoteCommand,
    int cols = 80,
    int rows = 24,
  }) async {
    final client = await connect(host);
    try {
      final pty = SSHPtyConfig(
        type: 'xterm-256color',
        width: cols,
        height: rows,
      );
      final SSHSession session;
      if (remoteCommand != null && remoteCommand.isNotEmpty) {
        session = await client.execute(remoteCommand, pty: pty);
      } else {
        session = await client.shell(pty: pty);
      }
      return SshInteractiveHandle(client: client, session: session);
    } catch (e) {
      client.close();
      rethrow;
    }
  }

  Future<String> terminateSession(RelayHost host, RemoteSession entry) async {
    final cmd = SSHCommands.terminationCommand(entry);
    final output = await runCommand(host, cmd);
    final lines = output
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return lines.isEmpty ? '' : lines.last;
  }

  Future<RemoteListing> listDirectory(
    RelayHost host,
    RemoteSession session, {
    String path = '.',
    String cwd = '',
    String filter = '',
    String after = '',
  }) async {
    final query = FileQuery(
      session: session,
      cwd: cwd,
      path: path,
      action: 'browse',
      filter: filter,
      after: after,
    );
    final out = await runCommand(host, query.buildCommand());
    final firstLine = out.split('\n').firstWhere(
          (l) => l.trim().isNotEmpty,
          orElse: () => '',
        );
    if (firstLine.isEmpty) {
      throw const RemoteFailure('Empty response from remote file browser.');
    }
    final decoded = jsonDecode(firstLine) as Map<String, dynamic>;
    if (decoded['error'] != null) {
      throw RemoteFailure('Remote file error: ${decoded['error']}');
    }
    return RemoteListing.fromJson(decoded);
  }

  Future<RemotePreviewPayload> previewFile(
    RelayHost host,
    RemoteSession session, {
    required String remotePath,
    String cwd = '',
  }) async {
    final query = FileQuery(
      session: session,
      cwd: cwd,
      path: remotePath,
      action: 'preview',
    );
    final client = await connect(host);
    try {
      final sshSession = await client.execute(query.buildCommand());
      final allBytes = BytesBuilder(copy: false);
      final limit = PreviewKind.maxPreviewBytes + 16384;
      await for (final chunk in sshSession.stdout) {
        if (allBytes.length + chunk.length > limit) {
          sshSession.close();
          throw const RemoteFailure('File exceeds 32 MB. Save to view.');
        }
        allBytes.add(chunk);
      }
      await sshSession.done;
      final raw = allBytes.takeBytes();
      final nl = raw.indexOf(0x0A);
      if (nl < 0) {
        throw const RemoteFailure('Cannot preview this file.');
      }
      final headerJson =
          jsonDecode(utf8.decode(raw.sublist(0, nl))) as Map<String, dynamic>;
      if (headerJson['error'] == 'large') {
        throw const RemoteFailure('File exceeds 32 MB. Save to view.');
      }
      if (headerJson['error'] != null) {
        throw RemoteFailure('Cannot preview file (${headerJson['error']}).');
      }
      if (headerJson['file'] != null) {
        throw const RemoteFailure('Binary or unsupported file. Download to view.');
      }
      final body = raw.sublist(nl + 1);
      final detected = PreviewKind.detect(body, remotePath);
      if (detected == null) {
        throw const RemoteFailure('Cannot preview this file.');
      }
      if (detected == PreviewKind.image &&
          !PreviewKind.isImageWithinPixelLimit(body)) {
        throw const RemoteFailure(
          'Image exceeds 64 million pixel preview limit. Save to view.',
        );
      }
      String? text;
      if (detected == PreviewKind.text ||
          detected == PreviewKind.html ||
          detected == PreviewKind.svg) {
        if (detected == PreviewKind.text &&
            body.length > PreviewKind.maxTextPreviewBytes) {
          throw const RemoteFailure('Text too large. Save to view.');
        }
        if (detected == PreviewKind.text && body.contains(0)) {
          throw const RemoteFailure('Cannot preview binary file as text.');
        }
        text = utf8.decode(body, allowMalformed: detected != PreviewKind.text);
      }
      return RemotePreviewPayload(
        remotePath: remotePath,
        kind: detected,
        bytes: body,
        text: text,
        version: headerJson['version'] as String?,
      );
    } finally {
      client.close();
    }
  }

  /// Downloads a remote file or directory (as streamed ZIP) into [localDirectory].
  Future<File> downloadPath(
    RelayHost host,
    RemoteSession session, {
    required String remotePath,
    required Directory localDirectory,
    String cwd = '',
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    final query = FileQuery(
      session: session,
      cwd: cwd,
      path: remotePath,
      action: 'download',
    );
    final client = await connect(host);
    try {
      final sshSession = await client.execute(query.buildCommand());
      final headerBuffer = <int>[];
      var headerParsed = false;
      var isZip = false;
      int? expectedSize;
      String? resolvedName;
      File? tempFile;
      IOSink? sink;
      var received = 0;

      try {
        await for (final chunk in sshSession.stdout) {
          if (!headerParsed) {
            final nlIdx = chunk.indexOf(0x0A);
            if (nlIdx < 0) {
              headerBuffer.addAll(chunk);
              if (headerBuffer.length > 65536) {
                throw const RemoteFailure('Invalid remote download header.');
              }
              continue;
            }
            headerBuffer.addAll(chunk.sublist(0, nlIdx));
            final hdr = jsonDecode(utf8.decode(headerBuffer))
                as Map<String, dynamic>;
            if (hdr['error'] != null) {
              throw RemoteFailure('Download failed: ${hdr['error']}');
            }
            isZip = hdr['zip'] == true;
            expectedSize = (hdr['size'] as num?)?.toInt();
            resolvedName = FileQuery.resolvedDownloadName(
              headerName: hdr['name'] as String?,
              queryPath: remotePath,
              isZip: isZip,
            );
            if (!FileQuery.safeName(resolvedName)) {
              throw const RemoteFailure('Unsafe filename rejected.');
            }
            await localDirectory.create(recursive: true);
            final stamp = DateTime.now().microsecondsSinceEpoch;
            tempFile = File(p.join(localDirectory.path, '.relay-$stamp.part'));
            sink = tempFile.openWrite();
            headerParsed = true;
            final rest = chunk.sublist(nlIdx + 1);
            if (rest.isNotEmpty) {
              received += rest.length;
              if (isZip && received > FileQuery.maxZipBytes) {
                throw const RemoteFailure('ZIP archive exceeded safety limit.');
              }
              sink.add(rest);
              onProgress?.call(received, expectedSize);
            }
          } else {
            received += chunk.length;
            if (isZip && received > FileQuery.maxZipBytes) {
              throw const RemoteFailure('ZIP archive exceeded safety limit.');
            }
            sink!.add(chunk);
            onProgress?.call(received, expectedSize);
          }
        }
        await sshSession.done;
        await sink?.close();
        sink = null;
        if (!headerParsed || tempFile == null || resolvedName == null) {
          throw const RemoteFailure('No download data received.');
        }
        if (expectedSize != null && received != expectedSize) {
          throw const RemoteFailure('Incomplete download.');
        }
        final finalFile = _uniqueDestination(localDirectory, resolvedName);
        return await tempFile.rename(finalFile.path);
      } catch (_) {
        await sink?.close();
        if (tempFile != null && tempFile.existsSync()) {
          try {
            tempFile.deleteSync();
          } catch (_) {}
        }
        rethrow;
      }
    } finally {
      client.close();
    }
  }

  File _uniqueDestination(Directory dir, String name) {
    final ext = p.extension(name);
    final base = p.basenameWithoutExtension(name);
    for (var i = 1; i <= 10000; i++) {
      final candidate = i == 1 ? name : '$base ($i)$ext';
      final file = File(p.join(dir.path, candidate));
      if (!file.existsSync()) return file;
    }
    throw const RemoteFailure('Could not find free destination filename.');
  }

  /// Uploads a local file to `~/.local/share/relay/uploads/` and returns the verified remote path.
  Future<String> uploadFile(
    RelayHost host,
    File localFile, {
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    final stat = await localFile.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw const RemoteFailure('Select a regular file to upload.');
    }
    if (stat.size > SSHCommands.maxUploadBytes) {
      throw const RemoteFailure('File too large (max 100 MB).');
    }
    final suffix = SSHCommands.uploadSuffix(p.basename(localFile.path));
    final token =
        '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}r';
    final remoteName = 'upload-$token$suffix';
    final marker = 'R_UPLOAD_$token\t';
    final script = '''
set -eu
umask 077
dir="\$HOME/.local/share/relay/uploads"
mkdir -p "\$dir"
file="\$dir/$remoteName"
trap 'rm -f "\$file"' EXIT
cat > "\$file"
[ "\$(wc -c < "\$file")" -eq ${stat.size} ]
trap - EXIT
printf '\\n$marker%s\\n' "\$file"
''';

    final client = await connect(host);
    try {
      final session = await client.execute(script);
      final outBuf = BytesBuilder(copy: false);
      final outSub = session.stdout.listen(outBuf.add);
      final errSub = session.stderr.listen(outBuf.add);

      var sent = 0;
      await for (final chunk in localFile.openRead()) {
        final data = Uint8List.fromList(chunk);
        session.write(data);
        sent += data.length;
        onProgress?.call(sent, stat.size);
      }
      await session.stdin.close();
      await session.done;
      await outSub.cancel();
      await errSub.cancel();
      final result = utf8.decode(outBuf.takeBytes(), allowMalformed: true);
      return SSHCommands.parseUploadPath(
        result,
        marker: marker,
        expectedName: remoteName,
      );
    } finally {
      client.close();
    }
  }
}
