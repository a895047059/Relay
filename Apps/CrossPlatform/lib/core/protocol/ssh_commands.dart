import '../models/session.dart';

class RemoteFailure implements Exception {
  const RemoteFailure(this.message, {this.temporary = false});
  final String message;
  final bool temporary;

  @override
  String toString() => message;
}

/// 100% parity implementation of macOS Relay 1.8.7 `SSH.swift` & `SessionActions.swift`.
class SSHCommands {
  static const int maxOutputBytes = 4 * 1024 * 1024;
  static const int maxUploadBytes = 100 * 1024 * 1024;

  static const String environment =
      r'export PATH="$HOME/.local/share/relay/bin:$HOME/.local/bin:$HOME/.local/share/ghostty-ssh/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; ';

  static const String paneTitle = '#{s/[\\x01-\\x1f]/ /g:pane_title}';

  static const List<String> sshOptions = [
    '-o',
    'ConnectTimeout=8',
    '-o',
    'TCPKeepAlive=yes',
    '-o',
    'ServerAliveInterval=10',
    '-o',
    'ServerAliveCountMax=6',
    '-o',
    'RemoteCommand=none',
  ];

  /// Exact macOS Relay 1.8.7 `SSH.probe` script, including ZMX 1.0.2 `ended=` tombstone filtering
  /// and `R_HAS_Z=1` / `R_HAS_T=1` capability markers.
  static const String probe = environment +
      r'''printf 'R_PLATFORM\t%s-%s\n' "$(uname -s)" "$(uname -m)"
printf 'R_HOME\t%s\n' "$HOME"
if command -v zmx >/dev/null 2>&1; then
  printf 'R_HAS_Z\t1\n'
  zmx list | awk -F '\t' '
    {sub(/^[ ]*/, "", $1)}
    $1~/^name=/ && $2~/^pid=[0-9]+$/ && $3~/^clients=[0-9]+$/ && $4~/^created=[0-9]+$/ {
      seen=1; ended=0
      for (i=2; i<=NF; i++) if ($i ~ /^ended=/) ended=1
      if (!ended) printf "R_Z\t%s\t\t%s\t2\t%s-%s\n",substr($1,6),substr($3,9),substr($2,5),substr($4,9)
    }
    END {exit !seen}' || zmx list --short | while IFS= read -r n; do printf 'R_Z\t%s\n' "$n"; done
fi
if command -v tmux >/dev/null 2>&1; then
  printf 'R_HAS_T\t1\n'
  tmux list-sessions -F '#{session_name}	#{pane_current_command}	#{session_attached}	#{w:#{l:☰}}	#{pid}-#{session_created}-#{session_id}	''' +
      paneTitle +
      r'''' 2>/dev/null | while IFS= read -r n; do printf 'R_T\t%s\n' "$n"; done
fi
exit 0''';

  static const String zmxInstallCommand = r'''set -eu
umask 077
dest="$HOME/.local/share/relay/bin"
mkdir -p "$dest"
tmp=$(mktemp -d "$dest/.setup.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
tar -xzf - -C "$tmp" zmx
chmod 700 "$tmp/zmx"
"$tmp/zmx" version >/dev/null
ln "$tmp/zmx" "$dest/zmx"''';

  /// POSIX single-quote escaping matching `SSH.quote(_:)`.
  static String shellQuote(String value) {
    return "'${value.replaceAll("'", r"'\''")}'";
  }

  /// Creates or attaches to a session (matches `SSH.command(_:create:codex:)`).
  static String? sessionCommand(
    RemoteSession session, {
    required bool create,
    bool codex = false,
    TranslatorFn? tr,
  }) {
    final t = tr ?? _identityTr;
    if (session.kind == SessionKind.plain) return null;
    if (!RemoteSession.validNameFor(session.name, session.kind)) {
      return 'exit 1';
    }
    final q = shellQuote(session.name);
    if (session.kind == SessionKind.tmux) {
      if (create) {
        return '${environment}exec tmux new-session -s $q';
      }
      return '${environment}if [ -n "\${ZSH_VERSION-}" ]; then unsetopt EQUALS; fi; exec tmux attach-session -t =$q';
    }
    final check = create
        ? 'if zmx list --short | grep -Fxq -- $q; then echo ${shellQuote(t('A session with this name already exists. Refresh and open it.'))}; exit 1; fi; '
        : 'zmx list --short | grep -Fxq -- $q || { echo ${shellQuote(t('Session ended. Go back and refresh the list.'))}; exit 1; }; ';
    final suffix = (create && codex) ? ' codex' : '';
    return '$environment${check}exec zmx attach $q$suffix';
  }

  static String? _identityGuard(RemoteSession entry) {
    if (!RemoteSession.validName(entry.name) || !entry.hasInstanceId) {
      return null;
    }
    final target = shellQuote(entry.name);
    final marker = entry.kind == SessionKind.zmx ? 'R_Z' : 'R_T';
    return '$environment'
        'current=\$(\n'
        '(\n'
        '$probe\n'
        ') | RELAY_TARGET=$target awk -F \'\\t\' \'\$1=="$marker" && ("@" \$2)==("@" ENVIRON["RELAY_TARGET"]) {print \$6; exit}\'\n'
        ')\n'
        'if [ "\$current" != ${shellQuote(entry.instance)} ]; then\n';
  }

  static String _tmuxId(RemoteSession entry) {
    final parts = entry.instance.split('-');
    return shellQuote(parts.isEmpty ? '' : parts.last);
  }

  /// Generates strict identity-checked resume command with optional OSC 0 mismatch nonce
  /// (matches `SessionTarget.resumeCommand(mismatchNonce:)`).
  static String resumeCommand(
    RemoteSession entry, {
    String? mismatchNonce,
    TranslatorFn? tr,
  }) {
    final t = tr ?? _identityTr;
    final check = _identityGuard(entry);
    if (check == null) return 'exit 1';
    final action = entry.kind == SessionKind.zmx
        ? 'zmx attach ${shellQuote(entry.name)}'
        : 'tmux attach-session -t ${_tmuxId(entry)}';
    final message =
        shellQuote(t('The original session ended or was replaced. Check the server.'));
    final signal = mismatchNonce != null
        ? "  printf '\\033]0;%s\\007' ${shellQuote(mismatchNonce)}\n"
        : '';
    return '$check'
        '$signal'
        '  echo $message\n'
        '  exit 1\n'
        'fi\n'
        'exec $action';
  }

  /// Negotiates live session attachment in one SSH round-trip, cleaning dead ZMX tombstones
  /// when allowed and optionally recreating a clean session (matches `SessionTarget.connectCommand`).
  static String connectCommand(
    RemoteSession entry, {
    bool allowRecreate = true,
    TranslatorFn? tr,
  }) {
    final t = tr ?? _identityTr;
    if (entry.kind == SessionKind.plain ||
        !RemoteSession.validNameFor(entry.name, entry.kind)) {
      return 'exit 1';
    }
    final q = shellQuote(entry.name);
    final recreateNotice = shellQuote(
      t('Original session ended. Starting a fresh session with the same name…'),
    );
    final endedNotice =
        shellQuote(t('Session ended. Go back and refresh the list.'));

    if (entry.kind == SessionKind.tmux) {
      final missing = allowRecreate
          ? "printf '%s\\n' $recreateNotice\nexec tmux new-session -s $q"
          : 'echo $endedNotice\nexit 1';
      return '${environment}if [ -n "\${ZSH_VERSION-}" ]; then unsetopt EQUALS; fi\n'
          'command -v tmux >/dev/null 2>&1 || exit 127\n'
          'if tmux has-session -t =$q 2>/dev/null; then\n'
          '  exec tmux attach-session -t =$q\n'
          'fi\n'
          '$missing';
    }

    final missing = allowRecreate
        ? "printf '%s\\n' $recreateNotice\nexec zmx attach $q"
        : 'echo $endedNotice\nexit 1';
    final endedAction = allowRecreate
        ? 'zmx kill $q --force >/dev/null 2>&1 || true\n  ${missing.replaceAll('\n', '\n  ')}'
        : 'echo $endedNotice\n  exit 1';

    return '${environment}command -v zmx >/dev/null 2>&1 || exit 127\n'
        'zmx_state=\$(\n'
        'zmx list 2>/dev/null | RELAY_TARGET=$q awk -F \'\\t\' \'\n'
        '  {sub(/^[ ]*/, "", \$1)}\n'
        '  \$1 == ("name=" ENVIRON["RELAY_TARGET"]) {\n'
        '    ended=0\n'
        '    for (i=2; i<=NF; i++) if (\$i ~ /^ended=/) ended=1\n'
        '    print (ended ? "ended" : "live")\n'
        '    found=1; exit\n'
        '  }\n'
        '  END { if (!found) print "missing" }\'\n'
        ')\n'
        'if [ "\$zmx_state" = "live" ]; then\n'
        '  exec zmx attach $q\n'
        'elif [ "\$zmx_state" = "ended" ]; then\n'
        '  $endedAction\n'
        'elif zmx list --short 2>/dev/null | grep -Fxq -- $q; then\n'
        '  exec zmx attach $q\n'
        'else\n'
        '  $missing\n'
        'fi';
  }

  /// Generates strict identity-guarded remote session deletion command.
  static String terminationCommand(RemoteSession entry) {
    final check = _identityGuard(entry);
    if (check == null) {
      throw const RemoteFailure(
        'Cannot verify session identity. Refresh and try again.',
      );
    }
    final action = entry.kind == SessionKind.zmx
        ? 'zmx kill ${shellQuote(entry.name)} --force'
        : 'tmux kill-session -t ${_tmuxId(entry)}';
    return '$check'
        "  printf '\\nRELAY_SESSION_CHANGED\\n'\n"
        'elif $action >/dev/null 2>&1; then\n'
        "  printf '\\nRELAY_SESSION_ENDED\\n'\n"
        'else\n'
        "  printf '\\nRELAY_SESSION_FAILED\\n'\n"
        'fi';
  }

  /// Detects if a terminal OSC 0 title or output line matches the expected resume mismatch nonce.
  static bool matchesMismatchNonce(String text, String? expectedNonce) {
    if (expectedNonce == null || expectedNonce.isEmpty) return false;
    return text.trim() == expectedNonce ||
        text.contains('\x1b]0;$expectedNonce\x07') ||
        text.contains('\x1b]0;$expectedNonce\x1b\\');
  }

  /// Validates uploaded remote path returned by Relay upload command.
  static String parseUploadPath(
    String result, {
    required String marker,
    required String expectedName,
  }) {
    String? line;
    for (final candidate in result.split(RegExp(r'\r?\n'))) {
      if (candidate.startsWith(marker)) {
        line = candidate;
      }
    }
    if (line == null) {
      throw const RemoteFailure('No remote path received.');
    }
    final path = line.substring(marker.length);
    final safePathPattern = RegExp(r'^[\p{L}\p{N}/._-]+$', unicode: true);
    if (!path.startsWith('/') ||
        !path.endsWith('/$expectedName') ||
        path.split('/').contains('..') ||
        !safePathPattern.hasMatch(path)) {
      throw const RemoteFailure(
        'Remote path contains special characters and was not inserted.',
      );
    }
    return path;
  }

  static String uploadSuffix(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return '';
    final ext = fileName.substring(dot + 1);
    if (ext.length < 12 && RegExp(r'^[A-Za-z0-9]+$').hasMatch(ext)) {
      return '.$ext';
    }
    return '';
  }

  static String _identityTr(String key, [List<Object> args = const []]) => key;
}
