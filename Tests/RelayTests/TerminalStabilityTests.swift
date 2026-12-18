import AppKit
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
}

private final class ProcessFinishDelegate: NSObject, LocalProcessTerminalViewDelegate {
    private let onDone: () -> Void
    init(onDone: @escaping () -> Void) { self.onDone = onDone }
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) { onDone() }
}
