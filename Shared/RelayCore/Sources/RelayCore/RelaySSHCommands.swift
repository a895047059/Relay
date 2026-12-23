import Foundation

public enum RelaySSHCommands: Sendable {
    public static let maxOutputBytes = 4 * 1024 * 1024
    public static let maxUploadBytes: Int64 = 100 * 1024 * 1024
    public static let supportedZmxPlatforms = [
        "linux-x86_64", "linux-aarch64", "macos-aarch64", "macos-x86_64"
    ]

    public static let environment = #"export PATH="$HOME/.local/share/relay/bin:$HOME/.local/bin:$HOME/.local/share/ghostty-ssh/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; "#

    public static let paneTitle = "#{s/[\u{01}-\u{1f}]/ /g:pane_title}"

    public static let sshOptions = [
        "-o", "ConnectTimeout=8",
        "-o", "TCPKeepAlive=yes",
        "-o", "ServerAliveInterval=10",
        "-o", "ServerAliveCountMax=6",
        "-o", "RemoteCommand=none"
    ]

    public static let probeCommand = environment + #"""
    printf 'R_PLATFORM\t%s-%s\n' "$(uname -s)" "$(uname -m)"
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
      tmux list-sessions -F '#{session_name}	#{pane_current_command}	#{session_attached}	#{w:#{l:☰}}	#{pid}-#{session_created}-#{session_id}	\#(paneTitle)' 2>/dev/null | while IFS= read -r n; do printf 'R_T\t%s\n' "$n"; done
    fi
    exit 0
    """#

    public static let zmxInstallCommand = #"""
    set -eu
    umask 077
    dest="$HOME/.local/share/relay/bin"
    mkdir -p "$dest"
    tmp=$(mktemp -d "$dest/.setup.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    tar -xzf - -C "$tmp" zmx
    chmod 700 "$tmp/zmx"
    "$tmp/zmx" version >/dev/null
    ln "$tmp/zmx" "$dest/zmx"
    """#

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func createCommand(
        for session: RelaySession,
        codex: Bool = false,
        language: RelayLanguageCode = .english
    ) -> String? {
        sessionCommand(session, create: true, codex: codex, language: language)
    }

    public static func attachCommand(
        for session: RelaySession,
        language: RelayLanguageCode = .english
    ) -> String? {
        sessionCommand(session, create: false, codex: false, language: language)
    }

    private static func sessionCommand(
        _ session: RelaySession,
        create: Bool,
        codex: Bool,
        language: RelayLanguageCode
    ) -> String? {
        guard session.kind != .plain else { return nil }
        guard RelaySession.validName(session.name, for: session.kind) else { return "exit 1" }
        let q = shellQuote(session.name)
        if session.kind == .tmux {
            if create {
                return environment + "exec tmux new-session -s \(q)"
            }
            return environment
                + #"if [ -n "${ZSH_VERSION-}" ]; then unsetopt EQUALS; fi; "#
                + "exec tmux attach-session -t =\(q)"
        }
        let existsMsg = language.text("A session with this name already exists. Refresh and open it.")
        let endedMsg = language.text("Session ended. Go back and refresh the list.")
        let check = create
            ? "if zmx list --short | grep -Fxq -- \(q); then echo \(shellQuote(existsMsg)); exit 1; fi; "
            : "zmx list --short | grep -Fxq -- \(q) || { echo \(shellQuote(endedMsg)); exit 1; }; "
        return environment + check + "exec zmx attach \(q)" + (create && codex ? " codex" : "")
    }

    public static func connectCommand(
        for session: RelaySession,
        allowRecreate: Bool = true,
        language: RelayLanguageCode = .english
    ) -> String {
        guard session.kind != .plain, RelaySession.validName(session.name, for: session.kind) else {
            return "exit 1"
        }
        let q = shellQuote(session.name)
        let recreateNotice = shellQuote(language.text("Original session ended. Starting a fresh session with the same name…"))
        let endedNotice = shellQuote(language.text("Session ended. Go back and refresh the list."))
        if session.kind == .tmux {
            let missing = allowRecreate
                ? "printf '%s\\n' \(recreateNotice)\nexec tmux new-session -s \(q)"
                : "echo \(endedNotice)\nexit 1"
            return environment + """
            if [ -n "${ZSH_VERSION-}" ]; then unsetopt EQUALS; fi
            command -v tmux >/dev/null 2>&1 || exit 127
            if tmux has-session -t =\(q) 2>/dev/null; then
              exec tmux attach-session -t =\(q)
            fi
            \(missing)
            """
        }
        let missing = allowRecreate
            ? "printf '%s\\n' \(recreateNotice)\nexec zmx attach \(q)"
            : "echo \(endedNotice)\nexit 1"
        let endedAction = allowRecreate
            ? "zmx kill \(q) --force >/dev/null 2>&1 || true\n  " + missing.replacingOccurrences(of: "\n", with: "\n  ")
            : "echo \(endedNotice)\n  exit 1"
        return environment + #"""
        command -v zmx >/dev/null 2>&1 || exit 127
        zmx_state=$(
        zmx list 2>/dev/null | RELAY_TARGET=\#(q) awk -F '\t' '
          {sub(/^[ ]*/, "", $1)}
          $1 == ("name=" ENVIRON["RELAY_TARGET"]) {
            ended=0
            for (i=2; i<=NF; i++) if ($i ~ /^ended=/) ended=1
            print (ended ? "ended" : "live")
            found=1; exit
          }
          END { if (!found) print "missing" }'
        )
        if [ "$zmx_state" = "live" ]; then
          exec zmx attach \#(q)
        elif [ "$zmx_state" = "ended" ]; then
          \#(endedAction)
        elif zmx list --short 2>/dev/null | grep -Fxq -- \#(q); then
          exec zmx attach \#(q)
        else
          \#(missing)
        fi
        """#
    }

    private static func identityGuard(for session: RelaySession) throws -> String {
        guard RelaySession.validName(session.name), session.hasInstanceID else {
            throw RelayProtocolError.cannotVerifySessionIdentity
        }
        let target = shellQuote(session.name)
        let isZ = session.kind == .zmx
        return environment + #"""
        current=$(
        (
        \#(probeCommand)
        ) | RELAY_TARGET=\#(target) awk -F '\t' '$1=="\#(isZ ? "R_Z" : "R_T")" && ("@" $2)==("@" ENVIRON["RELAY_TARGET"]) {print $6; exit}'
        )
        if [ "$current" != \#(shellQuote(session.instance)) ]; then
        """# + "\n"
    }

    private static func tmuxID(for session: RelaySession) -> String {
        shellQuote(String(session.instance.split(separator: "-").last ?? ""))
    }

    public static func resumeCommand(
        for session: RelaySession,
        mismatchNonce: String? = nil,
        language: RelayLanguageCode = .english
    ) -> String {
        guard let check = try? identityGuard(for: session) else { return "exit 1" }
        let action = session.kind == .zmx
            ? "zmx attach " + shellQuote(session.name)
            : "tmux attach-session -t " + tmuxID(for: session)
        let message = shellQuote(language.text("The original session ended or was replaced. Check the server."))
        let signal = mismatchNonce.map { "  printf '\\033]0;%s\\007' \(shellQuote($0))\n" } ?? ""
        return check + """
        \(signal)  echo \(message)
          exit 1
        fi
        exec \(action)
        """
    }

    public static func killCommand(for session: RelaySession) throws -> String {
        let check = try identityGuard(for: session)
        let action = session.kind == .zmx
            ? "zmx kill " + shellQuote(session.name) + " --force"
            : "tmux kill-session -t " + tmuxID(for: session)
        return check + #"""
          printf '\nRELAY_SESSION_CHANGED\n'
        elif \#(action) >/dev/null 2>&1; then
          printf '\nRELAY_SESSION_ENDED\n'
        else
          printf '\nRELAY_SESSION_FAILED\n'
        fi
        """#
    }

    public static func sshArguments(for host: RelayHost, remoteCommand: String?) -> [String] {
        ["-tt"] + sshOptions + host.arguments + (remoteCommand.map { [$0] } ?? [])
    }

    public static func uploadSuffix(for filename: String) -> String {
        let ext = (filename as NSString).pathExtension
        return ext.count < 12 && !ext.isEmpty && ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
            ? "." + ext
            : ""
    }

    public static func parseUploadPath(_ result: String, marker: String, expectedName: String) throws -> String {
        guard let line = result.split(whereSeparator: { $0.isNewline }).last(where: { $0.hasPrefix(marker) }) else {
            throw RelayProtocolError.missingRemotePath
        }
        let path = String(line.dropFirst(marker.count))
        guard path.hasPrefix("/"),
              path.hasSuffix("/" + expectedName),
              !path.split(separator: "/").contains(".."),
              path.unicodeScalars.allSatisfy({
                  CharacterSet.alphanumerics.union(.init(charactersIn: "/._-")).contains($0)
              }) else {
            throw RelayProtocolError.unsafeRemotePath
        }
        return path
    }
}
