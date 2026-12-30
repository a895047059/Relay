import RelayCore
import SwiftTerm
import SwiftUI
import UIKit

/// Imperative controller exposed from RelayTerminalRepresentable so the toolbar/accessory bar
/// can send bytes, paste, focus/dismiss keyboard, or insert text into SwiftTerm.
@MainActor
final class TerminalViewControllerProxy {
    weak var terminalView: TerminalView?
    var ctrlState: ModifierLatchState = .off {
        didSet { syncModifiers() }
    }
    var altState: ModifierLatchState = .off {
        didSet { syncModifiers() }
    }

    func focusKeyboard() {
        terminalView?.becomeFirstResponder()
    }

    func dismissKeyboard() {
        terminalView?.resignFirstResponder()
    }

    func pasteClipboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
        terminalView?.pasteText(text)
    }

    func syncModifiers() {
        terminalView?.controlModifier = (ctrlState != .off)
        terminalView?.metaModifier = (altState != .off)
    }
}

struct RelayTerminalRepresentable: UIViewRepresentable {
    let session: MobileSessionInstance
    let theme: RelayThemeSpec
    let fontSize: Double
    let improveContrast: Bool
    let proxy: TerminalViewControllerProxy
    let onSendBytes: (Data) -> Void
    let onResize: (Int, Int) -> Void
    let onPinchFontScale: (Double) -> Void
    let onTapFilePath: (String) -> Void
    let onTitleUpdate: (String) -> Void
    let onDirectoryUpdate: (String?) -> Void
    let onResetTransientModifiers: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> RelayHostTerminalView {
        let view = RelayHostTerminalView(frame: .zero)
        view.isOpaque = false
        view.terminalDelegate = context.coordinator
        view.optionAsMetaKey = true
        view.allowMouseReporting = true
        view.touchLinkActivation = .tap
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no

        // Pinch gesture for smooth font scaling on mobile
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        view.addGestureRecognizer(pinch)

        // Tap gesture for tapping file paths in terminal output (in addition to OSC 8 links)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePathTap(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)

        applyAppearance(to: view)
        proxy.terminalView = view
        proxy.syncModifiers()

        // Attach to session output stream and replay buffered output
        context.coordinator.attach(to: session, terminalView: view)
        return view
    }

    func updateUIView(_ uiView: RelayHostTerminalView, context: Context) {
        context.coordinator.parent = self
        proxy.terminalView = uiView
        applyAppearance(to: uiView)
        if context.coordinator.attachedSessionID != session.id {
            context.coordinator.attach(to: session, terminalView: uiView)
        }
    }

    static func dismantleUIView(_ uiView: RelayHostTerminalView, coordinator: Coordinator) {
        coordinator.detach()
        closeWhenMetalIsIdle(uiView)
    }

    @MainActor
    private static func closeWhenMetalIsIdle(_ view: RelayHostTerminalView) {
        guard !view.updateUiClosed() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { @MainActor in
            closeWhenMetalIsIdle(view)
        }
    }

    private func applyAppearance(to view: TerminalView) {
        let font = UIFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
        if abs(view.font.pointSize - font.pointSize) > 0.2 {
            view.font = font
        }
        let ansiColors: [SwiftTerm.Color] = theme.palette.prefix(16).map { hex in
            let c = RelayThemeSpec.rgbComponents(hex: hex)
            return SwiftTerm.Color(red8: c.r, green8: c.g, blue8: c.b)
        }
        if ansiColors.count == 16 {
            view.installColors(ansiColors)
        }
        view.isOpaque = false
        view.backgroundColor = .clear
        view.nativeForegroundColor = theme.fgUIColor
        view.nativeBackgroundColor = theme.bgUIColor
        view.caretColor = theme.cursorUIColor
        view.caretTextColor = theme.bgUIColor
        view.selectedTextBackgroundColor = theme.selectionUIColor
        view.selectedTextForegroundColor = theme.selectedTextUIColor
        view.minimumContrastRatio = improveContrast ? 4.5 : 1.0
        view.collapseBrightColorsToBase = false
        view.keyboardAppearance = theme.dark ? .dark : .light
    }

    @MainActor
    final class Coordinator: NSObject, TerminalViewDelegate {
        var parent: RelayTerminalRepresentable
        var attachedSessionID: String?
        private weak var attachedSession: MobileSessionInstance?
        private var pinchBaseFontSize: Double = 14

        init(parent: RelayTerminalRepresentable) {
            self.parent = parent
        }

        func attach(to session: MobileSessionInstance, terminalView: TerminalView) {
            detach()
            attachedSessionID = session.id
            attachedSession = session
            // Clear screen before replaying session buffer when switching sessions
            terminalView.feed(text: "\u{1B}[2J\u{1B}[H")
            if !session.scrollbackBuffer.isEmpty {
                let bytes = [UInt8](session.scrollbackBuffer)
                terminalView.feed(byteArray: bytes[...])
            }
            session.onOutputChunk = { [weak terminalView] data in
                guard let terminalView, !data.isEmpty else { return }
                let bytes = [UInt8](data)
                terminalView.feed(byteArray: bytes[...])
            }
        }

        func detach() {
            attachedSession?.onOutputChunk = nil
            attachedSession = nil
            attachedSessionID = nil
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began:
                pinchBaseFontSize = parent.fontSize
            case .changed:
                let scaled = min(max(9.0, pinchBaseFontSize * Double(recognizer.scale)), 24.0)
                parent.onPinchFontScale((scaled * 2).rounded() / 2)
            default:
                break
            }
        }

        @objc func handlePathTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let view = recognizer.view as? TerminalView else { return }
            // Do not open file previews while dismissing or interacting with an active text selection.
            if view.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil) {
                return
            }
            let location = recognizer.location(in: view)

            // Compute viewport-relative row/column and resolve against scrollback using scrollPosition
            let dims = view.terminalDimensions
            guard dims.rows > 0, dims.cols > 0, view.bounds.height > 0, view.bounds.width > 0 else { return }
            let rowHeight = view.bounds.height / CGFloat(dims.rows)
            let colWidth = view.bounds.width / CGFloat(dims.cols)
            let viewportY = location.y - view.bounds.minY
            let viewportX = location.x - view.bounds.minX
            let viewportRow = max(0, min(dims.rows - 1, Int(viewportY / max(1, rowHeight))))
            let viewportCol = max(0, min(dims.cols - 1, Int(viewportX / max(1, colWidth))))

            let rawBuffer = view.getBufferAsData(kind: .active, encoding: .utf8)
            let bufferText = String(decoding: rawBuffer, as: UTF8.self)
            let rowContext = RelayHostTerminalView.resolveBufferRowContext(
                bufferText: bufferText,
                visibleRows: dims.rows,
                viewportRow: viewportRow,
                scrollPosition: view.scrollPosition
            )
            let rowText = rowContext?.rowText ?? ""
            let previousRows = rowContext?.previousRows ?? []

            // 1. Check SwiftTerm native link hit first (still excluding thinking-layer file paths)
            if let req = view.linkRequest(at: location),
               let parsed = TerminalFilePath.resolve(
                link: req.link,
                explicit: req.isExplicit,
                row: rowText,
                offset: min(viewportCol, max(0, rowText.count - 1)),
                previousRows: previousRows
               ) {
                parent.onTapFilePath(parsed)
                return
            }

            // 2. Fallback: inspect the tapped visible row in the active terminal buffer for file paths
            guard rowContext != nil else { return }
            if let resolved = TerminalFilePath.resolve(
                link: nil,
                explicit: false,
                row: rowText,
                offset: min(viewportCol, max(0, rowText.count - 1)),
                previousRows: previousRows
            ) {
                parent.onTapFilePath(resolved)
            }
        }

        // MARK: - TerminalViewDelegate

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            parent.onResize(newCols, newRows)
        }

        func setTerminalTitle(source: TerminalView, title: String) {
            parent.onTitleUpdate(title)
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
            parent.onDirectoryUpdate(directory)
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            var bytes = Array(data)
            // Apply sticky/locked Ctrl or Alt if SwiftTerm did not already transform it
            if parent.proxy.ctrlState != .off, bytes.count == 1 {
                let b = bytes[0]
                if b >= 0x61 && b <= 0x7A {
                    bytes[0] = b - 0x60 // a-z -> Ctrl-A..Ctrl-Z
                } else if b >= 0x41 && b <= 0x5A {
                    bytes[0] = b - 0x40
                }
            }
            if parent.proxy.altState != .off, !bytes.isEmpty, bytes[0] != 0x1B {
                bytes.insert(0x1B, at: 0)
            }
            parent.onSendBytes(Data(bytes))
            parent.onResetTransientModifiers()
        }

        func scrolled(source: TerminalView, position: Double) {}

        func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
            // File paths are handled by `handlePathTap` so thinking-context & active-selection
            // guards are applied uniformly without double-firing.
            if TerminalFilePath.parse(request.link, explicit: request.isExplicit) != nil {
                return
            }
            if let url = URL(string: request.link),
               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
            }
        }

        func bell(source: TerminalView) {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }

        func clipboardCopy(source: TerminalView, content: Data) {
            if let str = String(data: content, encoding: .utf8) {
                UIPasteboard.general.string = str
            }
        }

        func clipboardRead(source: TerminalView) -> Data? {
            UIPasteboard.general.string.map { Data($0.utf8) }
        }

        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}

final class RelayHostTerminalView: TerminalView {
    /// Bytes sent for hardware-keyboard Shift+Enter when Kitty keyboard reporting
    /// is not enabled, matching macOS Relay's ESC+CR (`\u{1b}\r`) fallback so TUI/shell
    /// inputs insert a newline instead of submitting.
    static let shiftEnterBytes: [UInt8] = [0x1B, 0x0D]

    static func shouldSendShiftEnterNewline(
        keyCode: UIKeyboardHIDUsage,
        modifierFlags: UIKeyModifierFlags,
        hasMarkedText: Bool = false
    ) -> Bool {
        guard !hasMarkedText else { return false }
        guard keyCode == .keyboardReturnOrEnter || keyCode == .keypadEnter else {
            return false
        }
        return modifierFlags.contains(.shift)
            && !modifierFlags.contains(.command)
            && !modifierFlags.contains(.control)
            && !modifierFlags.contains(.alternate)
    }

    /// Maps a viewport-relative row (`0..<visibleRows`) to the actual buffer line and
    /// preceding `lookback` rows, accounting for SwiftTerm's scrollback offset (`scrollPosition`).
    static func resolveBufferRowContext(
        bufferText: String,
        visibleRows: Int,
        viewportRow: Int,
        scrollPosition: Double,
        lookback: Int = 24
    ) -> (rowText: String, previousRows: [String])? {
        guard visibleRows > 0 else { return nil }
        var lines = bufferText.components(separatedBy: "\n")
        if lines.last == "" && lines.count > 1 {
            lines.removeLast()
        }
        guard !lines.isEmpty else { return nil }
        let clampedViewportRow = max(0, min(visibleRows - 1, viewportRow))
        let maxScrollback = max(0, lines.count - visibleRows)
        let clampedPos = min(max(scrollPosition, 0.0), 1.0)
        let topVisibleRow = Int((Double(maxScrollback) * clampedPos).rounded())
        let bufferRow = topVisibleRow + clampedViewportRow
        guard bufferRow >= 0 && bufferRow < lines.count else { return nil }
        let prevStart = max(0, bufferRow - max(0, lookback))
        let previousRows = bufferRow > prevStart ? Array(lines[prevStart..<bufferRow]) : []
        return (lines[bufferRow], previousRows)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard markedTextRange == nil else {
            super.pressesBegan(presses, with: event)
            return
        }
        var remaining: Set<UIPress> = []
        var interceptedShiftEnter = false
        for press in presses {
            if let key = press.key,
               Self.shouldSendShiftEnterNewline(
                keyCode: key.keyCode,
                modifierFlags: key.modifierFlags,
                hasMarkedText: false
               ) {
                interceptedShiftEnter = true
                send(data: Self.shiftEnterBytes[...])
            } else {
                remaining.insert(press)
            }
        }
        if !remaining.isEmpty || !interceptedShiftEnter {
            super.pressesBegan(remaining.isEmpty ? presses : remaining, with: event)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
    }
}
