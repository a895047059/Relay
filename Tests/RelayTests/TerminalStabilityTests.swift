import AppKit
import SwiftUI
import XCTest
@testable import Relay
import SwiftTerm

@MainActor
final class TerminalStabilityTests: XCTestCase {
    private func pumpMainRunLoop(_ seconds: TimeInterval) {
        let app = NSApplication.shared
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let ev = app.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.002)), inMode: .default, dequeue: true) {
                app.sendEvent(ev)
            }
            app.updateWindows()
        }
    }

    private func makeMetalTerminal(windowed: Bool = false) throws -> (NSWindow?, RelayTerminal) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let frame = NSRect(x: 120, y: 120, width: 720, height: 420)
        let terminal = RelayTerminal(
            frame: frame,
            font: .monospacedSystemFont(ofSize: 14, weight: .regular),
            options: TerminalOptions(scrollback: 1000)
        )
        var window: NSWindow?
        if windowed {
            let win = NSWindow(
                contentRect: frame,
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.contentView = terminal
            win.orderFrontRegardless()
            window = win
        } else {
            terminal.suspendsRenderingWhenNotVisible = false
        }
        try terminal.setUseMetal(true)
        XCTAssertTrue(terminal.isUsingMetalRenderer)
        XCTAssertTrue(terminal.isUsingRenderLoop)
        pumpMainRunLoop(0.08)
        return (window, terminal)
    }

    func testBackgroundMetalTerminalDoesNotRenderOffscreenBeforeWindowAttachment() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let frame = NSRect(x: 120, y: 120, width: 720, height: 420)
        let terminal = RelayTerminal(
            frame: frame,
            font: .monospacedSystemFont(ofSize: 14, weight: .regular),
            options: TerminalOptions(scrollback: 1000)
        )
        // Default Relay background session: window == nil and suspendsRenderingWhenNotVisible == true.
        XCTAssertTrue(terminal.suspendsRenderingWhenNotVisible)
        try terminal.setUseMetal(true)
        XCTAssertTrue(terminal.isUsingMetalRenderer)
        XCTAssertFalse(terminal.isUsingRenderLoop, "Background offscreen terminal must not start RenderLoop before attaching to a window")

        terminal.resetDiagnostics()
        for _ in 0..<200 {
            terminal.feed(byteArray: ArraySlice("bg\r".utf8))
        }
        pumpMainRunLoop(0.05)
        let bgDiag = terminal.diagnostics
        XCTAssertEqual(bgDiag.renderLoopFrames, 0)
        XCTAssertEqual(bgDiag.renders, 0)

        // Once attached to a real window, RenderLoop starts automatically.
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        window.contentView = terminal
        window.orderFrontRegardless()
        pumpMainRunLoop(0.08)
        XCTAssertTrue(terminal.isUsingRenderLoop)
    }

    func testSustainedMetalFeedDoesNotOverflowStackOrSlowDown() throws {
        let (window, terminal) = try makeMetalTerminal(windowed: false)
        defer { window?.orderOut(nil) }
        terminal.resetDiagnostics()

        // Drive 15,000 individual feed transactions on a secondary thread with
        // the same 512 KB default pthread stack as swiftterm-io-reader.
        // Regression for 1.8.3 SIGBUS at ~8,349 feeds caused by storing a closure
        // inside generic Locked<(@Sendable () -> Void)?>.
        let done = expectation(description: "sustained feed finished")
        var firstHalfMs: Double = 0
        var secondHalfMs: Double = 0
        let total = 15_000
        let half = total / 2

        let worker = Thread {
            let chunk = ArraySlice("x\r".utf8)
            let t0 = DispatchTime.now().uptimeNanoseconds
            for i in 0..<total {
                terminal.feed(byteArray: chunk)
                if i == half - 1 {
                    let mid = DispatchTime.now().uptimeNanoseconds
                    firstHalfMs = Double(mid - t0) / 1_000_000
                }
            }
            let t1 = DispatchTime.now().uptimeNanoseconds
            secondHalfMs = Double(t1 - t0) / 1_000_000 - firstHalfMs
            done.fulfill()
        }
        worker.stackSize = 512 * 1024
        worker.start()

        wait(for: [done], timeout: 30)
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            let d = terminal.diagnostics
            if d.renderLoopFrames + d.renderLoopCoalesced >= total { break }
            pumpMainRunLoop(0.01)
        }
        let diag = terminal.diagnostics
        XCTAssertGreaterThanOrEqual(diag.renderLoopFrames + diag.renderLoopCoalesced, total,
                                    "Expected direct RenderLoop wake on every feed, got frames=\(diag.renderLoopFrames) coalesced=\(diag.renderLoopCoalesced)")
        // O(1) per feed: second half must not degrade linearly relative to first half.
        XCTAssertLessThan(secondHalfMs, max(firstHalfMs * 3.0, 250.0),
                          "Feed latency degraded: first=\(firstHalfMs)ms second=\(secondHalfMs)ms")

        terminal.feed(text: "\r\nRELAY_OK\r\n")
        let tail = terminal.visibleTailNonEmptyText(limit: 5)
        XCTAssertTrue(tail.contains { $0.contains("RELAY_OK") }, "Expected final line, got \(tail)")
    }

    func testLocalProcessDirectWakeSkipsRedundantDisplayLinkTicks() throws {
        let (window, terminal) = try makeMetalTerminal(windowed: true)
        defer { window?.orderOut(nil) }

        // Prove FrameDriver is genuinely bound to a live display link on this window
        // (window attach produces an initial FrameDriver tick), then wait for idle pause.
        let attachDeadline = Date().addingTimeInterval(1.0)
        while Date() < attachDeadline && terminal.diagnostics.ticks == 0 {
            pumpMainRunLoop(0.01)
        }
        XCTAssertGreaterThan(terminal.diagnostics.ticks, 0, "Expected real display-link tick on window attach")
        let pauseDeadline = Date().addingTimeInterval(2.5)
        while Date() < pauseDeadline && terminal.diagnostics.pauses == 0 {
            pumpMainRunLoop(0.02)
        }
        XCTAssertGreaterThan(terminal.diagnostics.pauses, 0, "Expected FrameDriver to pause before PTY test")

        terminal.resetDiagnostics()

        let exitExp = expectation(description: "local process finished")
        let delegate = ProcessFinishDelegate { exitExp.fulfill() }
        terminal.processDelegate = delegate
        terminal.startProcess(
            executable: "/bin/sh",
            args: ["-c", "for i in $(seq 1 600); do printf 'row-%03d\\r' \"$i\"; done; printf 'DIRECT_WAKE_OK\\r'"]
        )
        wait(for: [exitExp], timeout: 15)
        pumpMainRunLoop(0.1)

        let diag = terminal.diagnostics
        XCTAssertGreaterThan(diag.batches, 0)
        XCTAssertGreaterThan(diag.renderLoopFrames + diag.renderLoopCoalesced, 0)
        // Direct wake from PTY parse thread must avoid waking the live display link.
        XCTAssertEqual(diag.ticks, 0, "Expected direct Metal RenderLoop wake without FrameDriver ticks, got \(diag.ticks)")
        let tail = terminal.visibleTailNonEmptyText(limit: 5)
        XCTAssertTrue(tail.contains { $0.contains("DIRECT_WAKE_OK") }, "Expected marker, got \(tail)")
    }

    func testMarkedTextReuseAndTailSamplingBoundaries() throws {
        let (window, terminal) = try makeMetalTerminal(windowed: true)
        defer { window?.orderOut(nil) }

        XCTAssertTrue(terminal.visibleTailNonEmptyText(limit: -1).isEmpty)
        XCTAssertTrue(terminal.visibleTailNonEmptyText(limit: 0).isEmpty)
        XCTAssertTrue(terminal.visibleTailNonEmptyText(limit: 8).isEmpty)

        var actualRange = NSRange(location: 0, length: 0)
        let baselineRect = terminal.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: &actualRange)
        var subviewCountAfterFirstCompose: Int?

        for i in 0..<25 {
            terminal.setMarkedText("测试\(i)", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertTrue(terminal.hasMarkedText())
            if let expectedCount = subviewCountAfterFirstCompose {
                XCTAssertEqual(terminal.subviews.count, expectedCount, "Marked text overlay should be reused without adding subviews")
            } else {
                subviewCountAfterFirstCompose = terminal.subviews.count
            }
            if i == 12 {
                // Changing font must remain safe with reused overlay and advance cache.
                terminal.font = .monospacedSystemFont(ofSize: 16, weight: .medium)
            }
            if i % 2 == 0 {
                terminal.insertText("测试\(i)", replacementRange: NSRange(location: NSNotFound, length: 0))
            } else {
                terminal.unmarkText()
            }
            XCTAssertFalse(terminal.hasMarkedText())
            let afterClearRect = terminal.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: &actualRange)
            if i < 12 {
                XCTAssertEqual(afterClearRect.origin.y, baselineRect.origin.y, accuracy: 2.0)
            }
        }

        terminal.feed(text: "line-1\r\n   \r\nline-2\r\n\r\nline-3\r\n")
        let tail2 = terminal.visibleTailNonEmptyText(limit: 2)
        XCTAssertEqual(tail2.map { $0.trimmingCharacters(in: .whitespaces) }, ["line-2", "line-3"])
    }

    func testClosedMetalTerminalReleasesWithoutRetainCycle() throws {
        func findStoredObject(named target: String, on instance: Any) -> AnyObject? {
            var current: Mirror? = Mirror(reflecting: instance)
            while let mirror = current {
                for child in mirror.children where child.label == target {
                    return child.value as AnyObject
                }
                current = mirror.superclassMirror
            }
            return nil
        }

        weak var weakView: RelayTerminal?
        weak var weakRenderOwner: AnyObject?
        weak var weakModel: AnyObject?
        try autoreleasepool {
            let (window, terminal) = try makeMetalTerminal(windowed: true)
            weakView = terminal
            weakRenderOwner = findStoredObject(named: "renderOwner", on: terminal)
            weakModel = findStoredObject(named: "terminal", on: terminal)
            XCTAssertNotNil(weakRenderOwner, "Expected TerminalRenderOwner stored property")
            XCTAssertNotNil(weakModel, "Expected Terminal stored property")
            terminal.feed(text: "release-check\r\n")
            pumpMainRunLoop(0.05)
            window?.contentView = nil
            window?.orderOut(nil)
        }
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline && (weakView != nil || weakRenderOwner != nil || weakModel != nil) {
            pumpMainRunLoop(0.02)
        }
        XCTAssertNil(weakView, "RelayTerminal must deallocate after detach without retain cycles")
        XCTAssertNil(weakRenderOwner, "TerminalRenderOwner must deallocate without renderer.requestRedraw retain cycle")
        XCTAssertNil(weakModel, "Terminal model must deallocate with its RenderOwner and MetalRenderer")
    }

    func testConsoleToolbarAndUploadUpdatesDoNotResizeTerminalOrReapplyPanel() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let suite = "dev.lyq.relay.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        let model = Workspace(store: store)
        let host = Host(id: "jitter-host", name: "Jitter", group: "test", address: "192.0.2.20")
        model.hosts = [host]
        model.selected = host

        let active = model.makeConsole(host, RemoteSession(kind: .tmux, name: "main", instance: "1-1-$0"), create: false, codex: false)
        let bg = model.makeConsole(host, RemoteSession(kind: .tmux, name: "bg", instance: "1-2-$1"), create: false, codex: false)
        active.started = true
        active.connected = true
        model.consoles = [active, bg]
        model.activate(active)
        defer {
            active.stop()
            bg.stop()
        }

        // Verify TerminalPanel.applyUpdate is a strict zero-op when configuration is unchanged.
        let panel = TerminalPanel(
            console: active,
            size: model.fontSize,
            fontFamily: model.fontFamily,
            lineHeight: model.lineHeight,
            backgroundRGB: model.theme.bg,
            opacity: model.effectiveTerminalOpacity,
            padding: model.terminalPadding,
            back: {}
        )
        let coordinator = panel.makeCoordinator()
        let probeSurround = TerminalSurround(frame: NSRect(x: 0, y: 0, width: 760, height: 500))
        probeSurround.console = active
        active.surround = probeSurround
        probeSurround.addSubview(active.terminal)
        coordinator.applied = panel.config
        panel.applyUpdate(to: probeSurround, coordinator: coordinator)
        panel.applyUpdate(to: probeSurround, coordinator: coordinator)
        XCTAssertEqual(coordinator.applyCount, 0, "Unchanged TerminalPanel config must be a pure no-op")

        // Switching TerminalPanel to a different Console must rebind subviews, surround links, and fit the new terminal.
        let switchedPanel = TerminalPanel(
            console: bg,
            size: model.fontSize,
            fontFamily: model.fontFamily,
            lineHeight: model.lineHeight,
            backgroundRGB: model.theme.bg,
            opacity: model.effectiveTerminalOpacity,
            padding: model.terminalPadding,
            back: {}
        )
        bg.started = true
        switchedPanel.applyUpdate(to: probeSurround, coordinator: coordinator)
        XCTAssertEqual(coordinator.applyCount, 1)
        XCTAssertTrue(probeSurround.console === bg)
        XCTAssertTrue(bg.surround === probeSurround)
        XCTAssertNil(active.surround)
        XCTAssertNil(active.terminal.superview)
        XCTAssertTrue(bg.terminal.superview === probeSurround)
        XCTAssertEqual(bg.terminal.autoresizingMask, [])
        let expectedInset = model.terminalPadding.inset
        XCTAssertEqual(bg.terminal.frame.width, 760 - expectedInset.width * 2, accuracy: 1.0)
        XCTAssertEqual(bg.terminal.frame.height, 500 - expectedInset.height * 2, accuracy: 1.0)
        // Clean up probeSurround before mounting real ConsoleScreen.
        bg.terminal.removeFromSuperview()
        bg.surround = nil
        probeSurround.console = nil

        // Mount full ConsoleScreen in a real window and verify terminal frame never shifts during paste/upload & toolbar changes.
        let rootView = ConsoleScreen(c: active)
            .environmentObject(model)
            .environment(\.chrome, model.chrome)
        let hosting = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 920, height: 620),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        window.contentView = hosting
        window.orderFrontRegardless()
        pumpMainRunLoop(0.12)

        let baselineFrame = active.terminal.frame
        let baselineSurround = try XCTUnwrap(active.surround)
        XCTAssertGreaterThan(baselineFrame.width, 400)
        XCTAssertGreaterThan(baselineFrame.height, 300)
        XCTAssertTrue(active.terminal.superview === baselineSurround)

        // Simulate a prompt border in the terminal and run a full attachment upload + toolbar state storm.
        let rule = String(repeating: "─", count: 48)
        active.terminal.feed(text: "\u{1b}[2J\u{1b}[18;1H\(rule)\r\n> draft\r\n\(rule)\r\n")
        let progress = active.uploadMeter.begin()
        active.sending = true
        active.info = ""
        active.pendingPaths = nil
        pumpMainRunLoop(0.22)
        for pct in stride(from: 10, through: 95, by: 15) {
            progress(pct)
            pumpMainRunLoop(0.02)
            XCTAssertEqual(active.terminal.frame, baselineFrame, "Upload progress \(pct)% must not resize TerminalPanel")
        }
        active.uploadMeter.finish(success: true)
        active.sending = false
        active.pendingPaths = "/tmp/pasted-image.png "
        active.info = "Uploaded. Waiting to insert paths."
        active.question = true
        active.frameSelected = true
        active.activity = .running
        // Background console changes simultaneously.
        bg.setTerminalTitle(source: bg.terminal, title: "Background Build | codex")
        bg.updateActivity(running: true)
        bg.finishActivity(exited: false)
        bg.onChange?()
        pumpMainRunLoop(0.08)

        XCTAssertEqual(active.terminal.frame, baselineFrame, "Toolbar/upload/background updates must not resize terminal")
        XCTAssertTrue(active.terminal.superview === baselineSurround, "Terminal must not be remounted during updates")

        active.pendingPaths = nil
        active.info = ""
        active.question = false
        active.frameSelected = false
        active.activity = .idle
        pumpMainRunLoop(0.45)

        XCTAssertEqual(active.terminal.frame, baselineFrame, "Clearing toolbar & upload overlay must keep exact terminal frame")
        XCTAssertTrue(active.terminal.superview === baselineSurround)
    }

    func testOverviewRefreshKeepsStableHostingLayout() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()

        let suite = "dev.lyq.relay.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        let model = Workspace(store: store)
        let host = Host(id: "ov-host", name: "Server A", group: "test", address: "192.0.2.21")
        model.hosts = [host]
        model.selected = host
        var inv = Inventory()
        inv.platform = "linux-x86_64"
        inv.tmux = true
        inv.entries = [
            RemoteSession(kind: .tmux, name: "alpha", program: "codex", connected: true, instance: "1-1-$0"),
            RemoteSession(kind: .tmux, name: "beta", program: "zsh", connected: false, instance: "1-2-$1")
        ]
        model.inventory = inv

        let hosting = NSHostingView(
            rootView: Overview(host: host)
                .environmentObject(model)
                .environment(\.chrome, model.chrome)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 960, height: 640),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        window.contentView = hosting
        window.orderFrontRegardless()
        pumpMainRunLoop(0.08)

        let baselineSize = hosting.frame.size
        // Toggle busy state repeatedly as happens on manual/auto refresh and drive preview updates.
        let key = FeedKey(host: host, items: inv.entries, revision: 0)
        model.previewFeed.prepare(key)
        for i in 0..<4 {
            model.busy = (i % 2 == 0)
            model.previewFeed.receive([
                inv.entries[0].id: ScreenPreview(i % 2 == 0 ? "Working (12s • esc to interrupt)\n下载 \(25 * (i + 1))%" : "idle prompt"),
                inv.entries[1].id: ScreenPreview("line 1\nline 2\nline 3")
            ], at: Date())
            pumpMainRunLoop(0.03)
            XCTAssertEqual(hosting.frame.size, baselineSize)
        }
        model.busy = false
        pumpMainRunLoop(0.05)
        XCTAssertEqual(hosting.frame.size, baselineSize)
    }
}

private final class ProcessFinishDelegate: NSObject, LocalProcessTerminalViewDelegate {
    private let onDone: () -> Void
    init(onDone: @escaping () -> Void) { self.onDone = onDone }
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) { onDone() }
}
