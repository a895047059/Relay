import Foundation
import Darwin

struct RemoteFailure: LocalizedError {
    var message:String
    var errorDescription:String? { message }
    let temporary:Bool
    init(_ text:String,temporary:Bool=false) { message=text;self.temporary=temporary }
}

enum SSH {
    static let maxOutputBytes = 4 * 1024 * 1024
    static let maxUploadBytes: Int64 = 100 * 1024 * 1024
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
    static let options = ["-o","ConnectTimeout=8","-o","TCPKeepAlive=yes","-o","ServerAliveInterval=10","-o","ServerAliveCountMax=6","-o","RemoteCommand=none"]
    static func quote(_ value:String) -> String { "'" + value.replacingOccurrences(of:"'",with:"'\\''") + "'" }
    static func command(_ session:RemoteSession, create:Bool, codex:Bool=false) -> String? {
        guard session.kind != .plain else { return nil }
        guard RemoteSession.validName(session.name, for: session.kind) else { return "exit 1" }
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
    static func parseInspectOutput(_ raw:String) throws -> Inventory {
        let value=Inventory(raw)
        guard !value.platform.isEmpty else { throw RemoteFailure(tr("No session list returned. You can still connect via SSH."),temporary:true) }
        return value
    }
    static func inspect(_ host:Host) async throws -> Inventory {
        try parseInspectOutput(try await perform(host, command:probe))
    }
    static func setup(_ host:Host, platform:String) async throws {
        guard ["linux-x86_64","linux-aarch64","macos-aarch64","macos-x86_64"].contains(platform),
              let file = Bundle.main.url(forResource:platform,withExtension:"tar.gz") else {
            throw RemoteFailure(tr("The bundled installer does not support this server."))
        }
        _ = try await perform(host,command:install,input:file)
    }

    private final class Runner: @unchecked Sendable {
        let process = Process()
        private let lock = NSLock()
        private var cancelled = false
        func cancel() {
            lock.withLock {
                cancelled = true
                if process.isRunning { process.terminate() }
            }
        }
        var isCancelled: Bool { lock.withLock { cancelled } }
        func start() throws {
            try lock.withLock {
                guard !cancelled else { throw CancellationError() }
                try process.run()
            }
        }
    }

    static func collectOutput(from handle:FileHandle, limit:Int = maxOutputBytes,
                              receipt:inout UploadReceipt?, isCancelled:()->Bool = { false },
                              onLimit:()->Void = {}) throws -> Data {
        var bytes = Data()
        while true {
            if isCancelled() { throw CancellationError() }
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            if bytes.count + chunk.count > limit {
                onLimit()
                throw RemoteFailure(tr("Transfer failed. Check the network, write permissions and available space."))
            }
            receipt?.consume(chunk)
            bytes.append(chunk)
        }
        return bytes
    }

    static func perform(_ host:Host, command:String, input:URL? = nil,
                        progress:UploadReceipt.Observer? = nil) async throws -> String {
        let file = try input.map { try FileHandle(forReadingFrom:$0) }
        let length = input.flatMap { try? $0.resourceValues(forKeys:[.fileSizeKey]).fileSize }.map(Int64.init)
        return try await perform(host, command:command, inputHandle:file, inputLength:length, hasInput:input != nil, progress:progress)
    }

    private static func perform(_ host:Host, command:String, inputHandle:FileHandle?, inputLength:Int64?,
                                hasInput:Bool, progress:UploadReceipt.Observer?) async throws -> String {
        let runner = Runner()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority:.userInitiated) {
                defer { try? inputHandle?.close() }
                let p = runner.process, pipe = Pipe()
                p.executableURL = URL(fileURLWithPath:"/usr/bin/ssh")
                p.arguments = host.batchOptions + options + host.arguments + [command]
                var env = ProcessInfo.processInfo.environment
                LoginStore.configure(host,environment:&env,interactive:false)
                p.environment = env
                if let inputHandle {
                    _ = fcntl(inputHandle.fileDescriptor, F_SETNOSIGPIPE, 1)
                }
                p.standardInput = inputHandle ?? FileHandle.nullDevice
                p.standardOutput = pipe; p.standardError = pipe
                try runner.start()
                let timeout = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline:.now() + (hasInput ? 120 : 14),execute:timeout)
                defer {
                    timeout.cancel()
                    try? pipe.fileHandleForReading.close()
                    if p.isRunning { p.terminate() }
                }
                var receipt: UploadReceipt?
                if hasInput, let progress, let inputLength {
                    receipt = UploadReceipt(total:inputLength, report:progress)
                }
                let bytes = try collectOutput(from:pipe.fileHandleForReading, limit:maxOutputBytes, receipt:&receipt,
                                              isCancelled:{ runner.isCancelled },
                                              onLimit:{ if p.isRunning { p.terminate() } })
                p.waitUntilExit()
                if runner.isCancelled { throw CancellationError() }
                let output = String(decoding:bytes, as:UTF8.self)
                guard p.terminationStatus == 0 else {
                    if output.contains("Host key verification") || output.contains("IDENTIFICATION HAS CHANGED") {
                        throw RemoteFailure(tr("Connect directly to verify the host fingerprint before refreshing."))
                    }
                    if output.contains("Permission denied") {
                        throw RemoteFailure(tr("Sign-in failed. Check the username, password or key, or connect directly."))
                    }
                    if output.contains("File exists") { throw RemoteFailure(tr("File already exists. Refresh and try again.")) }
                    throw RemoteFailure(!hasInput ? tr("Could not load sessions. Check the network, server address and login permissions.") : tr("Transfer failed. Check the network, write permissions and available space."),temporary:!hasInput)
                }
                return output
            }.value
        } onCancel: {
            runner.cancel()
        }
    }

    static func uploadSuffix(for file:URL) -> String {
        let ext = file.pathExtension
        return ext.count < 12 && !ext.isEmpty && ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) ? "."+ext : ""
    }

    static func openUploadFile(_ file:URL, maxBytes:Int64 = maxUploadBytes) throws -> (FileHandle, Int64) {
        guard file.isFileURL else {
            throw RemoteFailure(tr("Select the original file. Links and special files are unsupported."))
        }
        let fd = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ELOOP {
                throw RemoteFailure(tr("Select the original file. Links and special files are unsupported."))
            }
            throw RemoteFailure(tr("Could not read file size."))
        }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            throw RemoteFailure(tr("Select the original file. Links and special files are unsupported."))
        }
        guard st.st_size >= 0, st.st_size <= maxBytes else {
            close(fd)
            throw RemoteFailure(tr("File too large."))
        }
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) }
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        return (FileHandle(fileDescriptor:fd, closeOnDealloc:true), st.st_size)
    }

    static func parseUploadPath(_ result:String, marker:String, expectedName:String) throws -> String {
        guard let line = result.split(whereSeparator:{ $0.isNewline }).last(where:{ $0.hasPrefix(marker) }) else {
            throw RemoteFailure(tr("No remote path received."))
        }
        let path = String(line.dropFirst(marker.count))
        guard path.hasPrefix("/"),
              path.hasSuffix("/" + expectedName),
              !path.split(separator:"/").contains(".."),
              path.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(.init(charactersIn:"/._-")).contains($0) }) else {
            throw RemoteFailure(tr("Remote path contains special characters and was not inserted."))
        }
        return path
    }

    static func upload(_ host:Host, file:URL,progress:UploadReceipt.Observer?=nil) async throws -> String {
        let (handle, length) = try openUploadFile(file)
        let suffix = uploadSuffix(for:file)
        let token = UUID().uuidString.lowercased()
        let name = "upload-" + token + suffix
        let marker = "R_UPLOAD_" + token + "\t"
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
        printf '\n\#(marker)%s\n' "$file"
        """#,inputHandle:handle,inputLength:length,hasInput:true,progress:progress)
        return try parseUploadPath(result, marker:marker, expectedName:name)
    }
}
