import Foundation
import PDFKit
import UIKit

/// Local simulated workspace for App Store 2.1 review and zero-setup evaluation.
/// Clearly labeled in UI as a local sandbox — never initiates network traffic.
enum DemoWorkspaceEngine {
    static let demoHostID = "demo-prod.relay.local"

    struct DemoFile: Identifiable, Sendable {
        let path: String
        let name: String
        let isFolder: Bool
        let size: Int64
        let modified: Int64
        let children: [DemoFile]
        let payload: Payload?

        var id: String { path }

        enum Payload: Sendable {
            case text(String)
            case html(String)
            case svg(String)
            case generatedChartPNG
            case generatedReportPDF
        }
    }

    static let rootPath = "/srv/demo"

    static var fileTree: [DemoFile] {
        let now = Int64(Date().timeIntervalSince1970)
        return [
            DemoFile(
                path: "/srv/demo/logs",
                name: "logs",
                isFolder: true,
                size: 4096,
                modified: now - 120,
                children: [
                    DemoFile(
                        path: "/srv/demo/logs/deploy.log",
                        name: "deploy.log",
                        isFolder: false,
                        size: 1420,
                        modified: now - 45,
                        children: [],
                        payload: .text("""
                        2026-12-22T18:40:01Z [INFO] Starting rolling deploy relay-api v1.8.7
                        2026-12-22T18:40:04Z [INFO] Pulling container digest sha256:9f2c8b...e41a
                        2026-12-22T18:40:09Z [OK]   Health check passed on pod-1 (12ms)
                        2026-12-22T18:40:12Z [OK]   Health check passed on pod-2 (11ms)
                        2026-12-22T18:40:15Z [OK]   Traffic shifted 100% -> v1.8.7
                        2026-12-22T18:41:02Z [INFO] Latency p99=18.4ms · Error rate=0.00%
                        """)
                    ),
                    DemoFile(
                        path: "/srv/demo/logs/metrics.json",
                        name: "metrics.json",
                        isFolder: false,
                        size: 512,
                        modified: now - 30,
                        children: [],
                        payload: .text("""
                        {
                          "service": "relay-api",
                          "version": "1.8.7",
                          "region": "us-west-2",
                          "uptime_seconds": 864120,
                          "active_sessions": 3,
                          "p50_ms": 4.2,
                          "p99_ms": 18.4,
                          "status": "healthy"
                        }
                        """)
                    )
                ],
                payload: nil
            ),
            DemoFile(
                path: "/srv/demo/metrics.png",
                name: "metrics.png",
                isFolder: false,
                size: 48200,
                modified: now - 180,
                children: [],
                payload: .generatedChartPNG
            ),
            DemoFile(
                path: "/srv/demo/architecture.svg",
                name: "architecture.svg",
                isFolder: false,
                size: 2150,
                modified: now - 360,
                children: [],
                payload: .svg("""
                <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 320" width="680" height="320">
                  <defs>
                    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
                      <stop offset="0%" stop-color="#19202e"/>
                      <stop offset="100%" stop-color="#27364b"/>
                    </linearGradient>
                    <linearGradient id="accent" x1="0" y1="0" x2="1" y2="0">
                      <stop offset="0%" stop-color="#534efb"/>
                      <stop offset="100%" stop-color="#7239ff"/>
                    </linearGradient>
                  </defs>
                  <rect width="680" height="320" rx="20" fill="url(#bg)"/>
                  <text x="36" y="48" fill="#dde6f4" font-family="-apple-system,sans-serif" font-size="20" font-weight="600">Relay Persistent Session Flow (Local Demo)</text>
                  <rect x="36" y="88" width="160" height="96" rx="14" fill="#2d3b54" stroke="#8bb9ff" stroke-width="2"/>
                  <text x="116" y="130" text-anchor="middle" fill="#ffffff" font-family="-apple-system,sans-serif" font-size="16" font-weight="600">Relay iOS</text>
                  <text x="116" y="156" text-anchor="middle" fill="#9abaff" font-family="monospace" font-size="12">SwiftTerm + Citadel</text>
                  <line x1="196" y1="136" x2="260" y2="136" stroke="#87d7ad" stroke-width="3"/>
                  <rect x="260" y="88" width="160" height="96" rx="14" fill="url(#accent)"/>
                  <text x="340" y="130" text-anchor="middle" fill="#ffffff" font-family="-apple-system,sans-serif" font-size="16" font-weight="600">SSH Channel</text>
                  <text x="340" y="156" text-anchor="middle" fill="#e8e2ff" font-family="monospace" font-size="12">TOFU + Ed25519</text>
                  <line x1="420" y1="136" x2="484" y2="136" stroke="#87d7ad" stroke-width="3"/>
                  <rect x="484" y="88" width="160" height="96" rx="14" fill="#2d3b54" stroke="#c7a2fb" stroke-width="2"/>
                  <text x="564" y="130" text-anchor="middle" fill="#ffffff" font-family="-apple-system,sans-serif" font-size="16" font-weight="600">ZMX / tmux</text>
                  <text x="564" y="156" text-anchor="middle" fill="#c7a2fb" font-family="monospace" font-size="12">Auto-Resume PTY</text>
                  <text x="36" y="246" fill="#97a6be" font-family="monospace" font-size="13">• Seamless background recovery via connectCommand / resumeCommand</text>
                  <text x="36" y="272" fill="#97a6be" font-family="monospace" font-size="13">• Zero external network requests in static HTML / SVG preview sandbox</text>
                </svg>
                """)
            ),
            DemoFile(
                path: "/srv/demo/release-notes.html",
                name: "release-notes.html",
                isFolder: false,
                size: 1640,
                modified: now - 540,
                children: [],
                payload: .html("""
                <!doctype html>
                <html>
                <head>
                  <meta charset="utf-8">
                  <title>Relay 1.8.7 Release Report</title>
                  <style>
                    body { font-family: -apple-system, sans-serif; padding: 20px; background: #f6f7fb; color: #1f2430; }
                    .card { background: #fff; border-radius: 14px; padding: 18px; box-shadow: 0 2px 10px rgba(0,0,0,0.06); }
                    .badge { display: inline-block; padding: 4px 10px; border-radius: 999px; background: #e8e6ff; color: #4231e6; font-size: 12px; font-weight: 600; }
                    h1 { margin: 12px 0 8px; font-size: 22px; }
                    li { margin: 8px 0; }
                  </style>
                </head>
                <body>
                  <div class="card">
                    <span class="badge">Static Sandbox Preview</span>
                    <h1>Relay 1.8.7 Deployment Summary</h1>
                    <p>This HTML file is rendered inside Relay's hardened WebKit sandbox: JavaScript and all external network loads are blocked.</p>
                    <ul>
                      <li><strong>Cluster:</strong> demo-prod.relay.local (Local Demo Sandbox)</li>
                      <li><strong>Sessions:</strong> 3 persistent workspaces active (ZMX + tmux)</li>
                      <li><strong>Security:</strong> Strict CSP &amp; WKContentRuleList enforced</li>
                    </ul>
                    <script>document.body.innerHTML = 'SCRIPT SHOULD BE BLOCKED';</script>
                  </div>
                </body>
                </html>
                """)
            ),
            DemoFile(
                path: "/srv/demo/report.pdf",
                name: "report.pdf",
                isFolder: false,
                size: 18400,
                modified: now - 900,
                children: [],
                payload: .generatedReportPDF
            ),
            DemoFile(
                path: "/srv/demo/server.swift",
                name: "server.swift",
                isFolder: false,
                size: 960,
                modified: now - 1500,
                children: [],
                payload: .text("""
                import Foundation

                struct DeploymentHealth: Codable {
                    let version: String
                    let activeSessions: Int
                    let p99LatencyMs: Double
                }

                func evaluateCluster() -> DeploymentHealth {
                    // Simulated remote source file for Relay iOS Demo Workspace
                    return DeploymentHealth(
                        version: "1.8.7",
                        activeSessions: 3,
                        p99LatencyMs: 18.4
                    )
                }
                """)
            )
        ]
    }

    static func listDirectory(_ path: String) -> (resolvedPath: String, entries: [DemoFile]) {
        let normalized = normalize(path)
        if normalized == rootPath || normalized == "/" || normalized == "~" {
            return (rootPath, fileTree)
        }
        if let folder = findFile(at: normalized), folder.isFolder {
            return (folder.path, folder.children)
        }
        return (rootPath, fileTree)
    }

    static func findFile(at path: String) -> DemoFile? {
        let target = normalize(path)
        func walk(_ items: [DemoFile]) -> DemoFile? {
            for item in items {
                if item.path == target { return item }
                if let hit = walk(item.children) { return hit }
            }
            return nil
        }
        return walk(fileTree)
    }

    static func normalize(_ path: String) -> String {
        var cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == "~" {
            return rootPath
        }
        if !cleaned.hasPrefix("/") {
            cleaned = rootPath + "/" + cleaned
        }
        return (cleaned as NSString).standardizingPath
    }

    static func renderDemoChartPNG() -> Data {
        let size = CGSize(width: 960, height: 560)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            UIColor(red: 0.10, green: 0.13, blue: 0.18, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 28, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            "Relay API · Request Latency (p50 / p99 ms)".draw(at: CGPoint(x: 42, y: 36), withAttributes: titleAttrs)

            let subtitleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 16, weight: .regular),
                .foregroundColor: UIColor(white: 0.72, alpha: 1)
            ]
            "demo-prod.relay.local · Local Demo Sandbox · 24h Window".draw(at: CGPoint(x: 42, y: 78), withAttributes: subtitleAttrs)

            // Grid lines
            UIColor(white: 1, alpha: 0.12).setStroke()
            cg.setLineWidth(1)
            for row in 0..<5 {
                let y = CGFloat(140 + row * 85)
                cg.move(to: CGPoint(x: 42, y: y))
                cg.addLine(to: CGPoint(x: 918, y: y))
            }
            cg.strokePath()

            // Bar chart data
            let bars: [(String, CGFloat, UIColor)] = [
                ("00h", 0.35, UIColor(red: 0.42, green: 0.62, blue: 1.0, alpha: 1)),
                ("04h", 0.28, UIColor(red: 0.42, green: 0.62, blue: 1.0, alpha: 1)),
                ("08h", 0.56, UIColor(red: 0.53, green: 0.48, blue: 1.0, alpha: 1)),
                ("12h", 0.78, UIColor(red: 0.45, green: 0.22, blue: 1.0, alpha: 1)),
                ("16h", 0.65, UIColor(red: 0.53, green: 0.48, blue: 1.0, alpha: 1)),
                ("20h", 0.48, UIColor(red: 0.53, green: 0.84, blue: 0.68, alpha: 1)),
                ("Now", 0.41, UIColor(red: 0.53, green: 0.84, blue: 0.68, alpha: 1))
            ]
            let baseline: CGFloat = 480
            let maxBarHeight: CGFloat = 320
            for (index, item) in bars.enumerated() {
                let x = CGFloat(78 + index * 120)
                let h = maxBarHeight * item.1
                let rect = CGRect(x: x, y: baseline - h, width: 64, height: h)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 10)
                item.2.setFill()
                path.fill()

                item.0.draw(at: CGPoint(x: x + 14, y: baseline + 14), withAttributes: subtitleAttrs)
            }
        }
        return image.pngData() ?? Data()
    }

    static func renderDemoReportPDF() -> Data {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        return renderer.pdfData { ctx in
            ctx.beginPage()
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 24, weight: .bold),
                .foregroundColor: UIColor(red: 0.16, green: 0.20, blue: 0.35, alpha: 1)
            ]
            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: UIColor.darkGray
            ]
            let monoAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: UIColor(red: 0.26, green: 0.19, blue: 0.90, alpha: 1)
            ]

            "Relay Mobile — Cluster Health Report".draw(at: CGPoint(x: 48, y: 56), withAttributes: titleAttrs)
            "Local Demo Sandbox · Generated on device (No remote connection)".draw(at: CGPoint(x: 48, y: 92), withAttributes: monoAttrs)

            let body = """
            1. Persistent Session Resilience
               Relay tracks live ZMX and tmux sessions on your servers. When your iPhone switches
               between Wi-Fi and 5G or returns from the background, Relay automatically probes
               and re-attaches without interrupting running remote tasks.

            2. Security Architecture
               • Credentials stored exclusively in iOS Keychain (AfterFirstUnlockThisDeviceOnly)
               • Optional Face ID / Touch ID gating before credential unlock
               • Strict TOFU host key fingerprint verification and mismatch interception
               • Static HTML/SVG preview rendered in non-persistent WebKit with scripts blocked

            3. Active Demo Sessions
               • api-deploy (ZMX)  — Rolling deploy verified, p99 latency 18.4ms
               • codex-agent (tmux) — Ready for follow-up input
               • logs-tail (tmux)  — Streaming access logs
            """
            body.draw(in: CGRect(x: 48, y: 140, width: 516, height: 560), withAttributes: bodyAttrs)
        }
    }
}

/// Interactive line-buffered shell simulator for Demo Workspace sessions.
@MainActor
final class DemoTerminalSession {
    let sessionName: String
    let kindLabel: String
    private var cwd: String = DemoWorkspaceEngine.rootPath
    private var inputBuffer: String = ""
    private var history: [String] = []
    private var historyIndex: Int = 0
    private let emit: (String) -> Void

    init(sessionName: String, kindLabel: String, emit: @escaping (String) -> Void) {
        self.sessionName = sessionName
        self.kindLabel = kindLabel
        self.emit = emit
    }

    func start() {
        emit("\u{1B}[1;36mRelay Demo Sandbox\u{1B}[0m · \(kindLabel) `\u{1B}[1m\(sessionName)\u{1B}[0m`\r\n")
        emit("\u{1B}[2mLocal simulation. Type `help` or tap a file:\u{1B}[0m\r\n\r\n")
        emit("  \u{1B}[4;34m/srv/demo/metrics.png\u{1B}[0m\r\n")
        emit("  \u{1B}[4;34m/srv/demo/architecture.svg\u{1B}[0m\r\n")
        emit("  \u{1B}[4;34m/srv/demo/release-notes.html\u{1B}[0m\r\n")
        emit("  \u{1B}[4;34m/srv/demo/report.pdf\u{1B}[0m\r\n")
        emit("  \u{1B}[4;34m/srv/demo/server.swift\u{1B}[0m\r\n\r\n")
        prompt()
    }

    func receiveInput(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return }
        if text == "\u{1B}[A" {
            // Up arrow history
            if !history.isEmpty {
                historyIndex = max(0, historyIndex - 1)
                replaceInput(with: history[historyIndex])
            }
            return
        }
        if text == "\u{1B}[B" {
            if !history.isEmpty {
                historyIndex = min(history.count, historyIndex + 1)
                replaceInput(with: historyIndex < history.count ? history[historyIndex] : "")
            }
            return
        }

        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0D, 0x0A: // Enter
                emit("\r\n")
                let cmd = inputBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                inputBuffer = ""
                if !cmd.isEmpty {
                    history.append(cmd)
                    historyIndex = history.count
                    runCommand(cmd)
                }
                prompt()
            case 0x7F, 0x08: // Backspace
                if !inputBuffer.isEmpty {
                    inputBuffer.removeLast()
                    emit("\u{08} \u{08}")
                }
            case 0x03: // Ctrl-C
                inputBuffer = ""
                emit("^C\r\n")
                prompt()
            case 0x0C: // Ctrl-L
                emit("\u{1B}[2J\u{1B}[H")
                prompt()
                emit(inputBuffer)
            case 0x09: // Tab autocomplete
                if inputBuffer.hasPrefix("cat ") {
                    let prefix = String(inputBuffer.dropFirst(4))
                    let files = DemoWorkspaceEngine.listDirectory(cwd).entries.filter { !$0.isFolder }
                    if let match = files.first(where: { $0.name.hasPrefix(prefix) }) {
                        let rest = String(match.name.dropFirst(prefix.count))
                        inputBuffer += rest
                        emit(rest)
                    }
                }
            default:
                if scalar.value >= 0x20 {
                    let s = String(scalar)
                    inputBuffer += s
                    emit(s)
                }
            }
        }
    }

    private func replaceInput(with next: String) {
        let erase = String(repeating: "\u{08} \u{08}", count: inputBuffer.count)
        inputBuffer = next
        emit(erase + next)
    }

    private func prompt() {
        emit("\u{1B}[1;32mdemo@relay\u{1B}[0m:\u{1B}[1;34m\(cwd)\u{1B}[0m$ ")
    }

    private func runCommand(_ raw: String) {
        let parts = raw.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let cmd = parts.first else { return }
        switch cmd {
        case "help":
            emit("Available demo commands: ls, ll, pwd, cd <dir>, cat <file>, status, uname, uptime, date, clear, echo <text>\r\n")
        case "pwd":
            emit("\(cwd)\r\n")
        case "ls", "ll":
            let listing = DemoWorkspaceEngine.listDirectory(cwd)
            for item in listing.entries {
                if item.isFolder {
                    emit("\u{1B}[1;34m\(item.name)/\u{1B}[0m  ")
                } else {
                    emit("\(item.path)  ")
                }
                if cmd == "ll" { emit("\r\n") }
            }
            if cmd == "ls" { emit("\r\n") }
        case "cd":
            let target = parts.dropFirst().first ?? DemoWorkspaceEngine.rootPath
            let next = target == ".." ? (cwd as NSString).deletingLastPathComponent : (target.hasPrefix("/") ? target : cwd + "/" + target)
            let resolved = DemoWorkspaceEngine.normalize(next)
            if resolved == DemoWorkspaceEngine.rootPath || DemoWorkspaceEngine.findFile(at: resolved)?.isFolder == true {
                cwd = resolved
            } else {
                emit("cd: no such directory: \(target)\r\n")
            }
        case "cat":
            guard let target = parts.dropFirst().first else {
                emit("usage: cat <filename>\r\n")
                return
            }
            let full = target.hasPrefix("/") ? target : cwd + "/" + target
            if let file = DemoWorkspaceEngine.findFile(at: full) {
                switch file.payload {
                case .text(let s), .html(let s), .svg(let s):
                    emit(s.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n")
                case .generatedChartPNG, .generatedReportPDF:
                    emit("[Binary file: \(file.path) — tap the path above or open Files tab to preview]\r\n")
                case nil:
                    emit("cat: \(target): Is a directory\r\n")
                }
            } else {
                emit("cat: \(target): No such file\r\n")
            }
        case "status":
            emit("\u{1B}[32m●\u{1B}[0m relay-api v1.8.7 · 3 persistent sessions · p99=18.4ms · 0 errors\r\n")
        case "uname":
            emit("Linux demo-prod 6.8.0-relay #1 SMP aarch64 GNU/Linux (Local Sandbox)\r\n")
        case "uptime":
            emit("up 10 days, 4:12,  3 sessions,  load average: 0.14, 0.18, 0.16\r\n")
        case "date":
            emit("\(Date().formatted())\r\n")
        case "whoami":
            emit("demo\r\n")
        case "echo":
            emit(parts.dropFirst().joined(separator: " ") + "\r\n")
        case "clear":
            emit("\u{1B}[2J\u{1B}[H")
        default:
            emit("demo-sh: command not found: \(cmd) (try `help`, `ls`, `status`, `cat server.swift`)\r\n")
        }
    }
}
