import Foundation

struct RemoteFailure: LocalizedError {
    var message:String
    var errorDescription:String? { message }
    let temporary:Bool
    init(_ text:String,temporary:Bool=false) { message=text;self.temporary=temporary }
}

enum SSH {
    static let environment = #"export PATH="$HOME/.local/share/relay/bin:$HOME/.local/bin:$HOME/.local/share/ghostty-ssh/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; "#
    // Keep tabs and newlines out of the list protocol, including titles set by a remote TUI.
    static let paneTitle = "#{s/[\u{01}-\u{1f}]/ /g:pane_title}"
    static let probe = environment + #"""
    printf 'R_PLATFORM\t%s-%s\n' "$(uname -s)" "$(uname -m)"
    printf 'R_HOME\t%s\n' "$HOME"
    if command -v zmx >/dev/null 2>&1; then
      printf 'R_HAS_Z\t1\n'
      zmx list | awk -F '\t' '
        {sub(/^[ ]*/, "", $1)}
        $1~/^name=/ && $2~/^pid=[0-9]+$/ && $3~/^clients=[0-9]+$/ && $4~/^created=[0-9]+$/ {
          printf "R_Z\t%s\t\t%s\t2\t%s-%s\n",substr($1,6),substr($3,9),substr($2,5),substr($4,9); seen=1
        }
        END {exit !seen}' || zmx list --short | while IFS= read -r n; do printf 'R_Z\t%s\n' "$n"; done
    fi
    if command -v tmux >/dev/null 2>&1; then
      printf 'R_HAS_T\t1\n'
      tmux list-sessions -F '#{session_name}	#{pane_current_command}	#{session_attached}	#{w:#{l:☰}}	#{pid}-#{session_created}-#{session_id}	\#(paneTitle)' 2>/dev/null | while IFS= read -r n; do printf 'R_T\t%s\n' "$n"; done
    fi
    exit 0
    """#
    static let install = #"""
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
    static let options = ["-o","ConnectTimeout=8","-o","ServerAliveInterval=15","-o","ServerAliveCountMax=3","-o","RemoteCommand=none"]
    static func quote(_ value:String) -> String { "'" + value.replacingOccurrences(of:"'",with:"'\\''") + "'" }
    static func command(_ session:RemoteSession, create:Bool, codex:Bool=false) -> String? {
        guard session.kind != .plain else { return nil }
        precondition(RemoteSession.validName(session.name))
        let q = quote(session.name)
        if session.kind == .tmux {
            if create {return environment + "exec tmux new-session -s \(q)"}
            // zsh expands an unquoted leading '=' to a program path. Limit the option to this SSH command.
            return environment + #"if [ -n "${ZSH_VERSION-}" ]; then unsetopt EQUALS; fi; "# + "exec tmux attach-session -t =\(q)"
        }
        let check = create
          ? "if zmx list --short | grep -Fxq -- \(q); then echo \(quote(tr("A session with this name already exists. Refresh and open it."))); exit 1; fi; "
          : "zmx list --short | grep -Fxq -- \(q) || { echo \(quote(tr("Session ended. Go back and refresh the list."))); exit 1; }; "
        return environment + check + "exec zmx attach \(q)" + (create && codex ? " codex" : "")
    }
    static func args(_ host:Host, _ remote:String?) -> [String] {
        ["-tt"] + options + host.arguments + (remote.map { [$0] } ?? [])
    }
    static func inspect(_ host:Host) async throws -> Inventory {
        let value=Inventory(try await perform(host, command:probe))
        guard !value.platform.isEmpty else { throw RemoteFailure(tr("No session list returned. You can still connect via SSH.")) }
        return value
    }
    static func setup(_ host:Host, platform:String) async throws {
        guard ["linux-x86_64","linux-aarch64","macos-aarch64","macos-x86_64"].contains(platform),
              let file = Bundle.main.url(forResource:platform,withExtension:"tar.gz") else {
            throw RemoteFailure(tr("The bundled installer does not support this server."))
        }
        _ = try await perform(host,command:install,input:file)
    }
    static func perform(_ host:Host, command:String, input:URL? = nil,
                        progress:UploadReceipt.Observer? = nil) async throws -> String {
        try await Task.detached(priority:.userInitiated) {
            let p=Process(), pipe=Pipe()
            p.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
            p.arguments = host.batchOptions + options + host.arguments + [command]
            var env=ProcessInfo.processInfo.environment
            LoginStore.configure(host,environment:&env,interactive:false)
            p.environment=env
            let file = try input.map { try FileHandle(forReadingFrom:$0) }
            defer { try? file?.close() }
            p.standardInput=file ?? FileHandle.nullDevice
            p.standardOutput=pipe; p.standardError=pipe
            try p.run()
            let timeout=DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline:.now() + (input == nil ? 14:120),execute:timeout)
            defer { timeout.cancel() }
            var receipt:UploadReceipt?
            if let input,let progress,let size=try? input.resourceValues(forKeys:[.fileSizeKey]).fileSize {
                receipt=UploadReceipt(total:Int64(size),report:progress)
            }
            var bytes=Data()
            while true {
                let chunk=pipe.fileHandleForReading.availableData
                if chunk.isEmpty {break}
                receipt?.consume(chunk)
                bytes.append(chunk)
            }
            p.waitUntilExit()
            let output=String(decoding:bytes,as:UTF8.self)
            guard p.terminationStatus == 0 else {
                if output.contains("Host key verification") || output.contains("IDENTIFICATION HAS CHANGED") {
                    throw RemoteFailure(tr("Connect directly to verify the host fingerprint before refreshing."))
                }
                if output.contains("Permission denied") {
                    throw RemoteFailure(tr("Sign-in failed. Check the username, password or key, or connect directly."))
                }
                if output.contains("File exists") { throw RemoteFailure(tr("File already exists. Refresh and try again.")) }
                throw RemoteFailure(input == nil ? tr("Could not load sessions. Check the network, server address and login permissions.") : tr("Transfer failed. Check the network, write permissions and available space."),temporary:input==nil)
            }
            return output
        }.value
    }
    static func upload(_ host:Host, file:URL,progress:UploadReceipt.Observer?=nil) async throws -> String {
        guard let length=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize else {
            throw RemoteFailure(tr("Could not read file size."))
        }
        let ext = file.pathExtension
        let suffix = ext.count < 12 && !ext.isEmpty && ext.allSatisfy({ $0.isLetter || $0.isNumber }) ? "."+ext : ""
        let name = "upload-" + UUID().uuidString.lowercased() + suffix
        let result = try await perform(host,command: #"""
        set -eu
        umask 077
        dir="$HOME/.local/share/relay/uploads"
        mkdir -p "$dir"
        file="$dir/\#(name)"
        target="$file"
        trap 'rm -f "$file"' EXIT
        \#(UploadReceipt.receive)
        [ "$(wc -c < "$file")" -eq \#(length) ]
        trap - EXIT
        printf '\nR_UPLOAD\t%s\n' "$file"
        """#,input:file,progress:progress)
        guard let line=result.components(separatedBy:"\n").first(where:{$0.hasPrefix("R_UPLOAD\t")}) else { throw RemoteFailure(tr("No remote path received.")) }
        return String(line.dropFirst(9))
    }
}
