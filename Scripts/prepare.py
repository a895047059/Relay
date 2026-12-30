from pathlib import Path
import hashlib, os, subprocess as sp, shutil, re, tempfile
base=Path(__file__).resolve().parents[1]
folder=base/'.build/downloads'
folder.mkdir(exist_ok=True,parents=True)
def get(url,name,digest):
    dest=folder/name
    if dest.exists():
        if hashlib.sha256(dest.read_bytes()).hexdigest()==digest:
            return dest
        dest.unlink()
    fd,tmp_name=tempfile.mkstemp(prefix=name+'.',suffix='.tmp',dir=str(folder))
    os.close(fd)
    tmp=Path(tmp_name)
    try:
        sp.run(['curl','-fLSs','--max-time','100',url,'-o',str(tmp)],check=True)
        if hashlib.sha256(tmp.read_bytes()).hexdigest()!=digest:
            raise SystemExit('checksum mismatch: '+name)
        os.replace(tmp,dest)
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise
    return dest
sparkle=get("https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip","Sparkle-2.11.0.zip","f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15")
sparkle_dir=base/".build/Sparkle"
if not (sparkle_dir/"Sparkle.xcframework").exists() or not (sparkle_dir/"VERSION").exists() or (sparkle_dir/"VERSION").read_text().strip()!="2.11.0":
    if sparkle_dir.exists(): shutil.rmtree(sparkle_dir)
    sp.run(["ditto","-x","-k",sparkle,sparkle_dir],check=True)
    (sparkle_dir/"VERSION").write_text("2.11.0")
term=get('https://codeload.github.com/migueldeicaza/SwiftTerm/tar.gz/a3dd7830c17fb03bb81f21d1f4b3bc8781a965ef','term.tgz','aafffef9bef7eff5a037c336e219786ec611dff1f45e18df345f3831fd20c945')
d=base/'.build/SwiftTerm'
patch_version='v11-selection-singlecell-xtmodkeys-reset'
marker=d/'.relay-patch-version'
if d.exists() and (not marker.exists() or marker.read_text().strip()!=patch_version):
    shutil.rmtree(d)
d.mkdir(exist_ok=True)
if not (d/'Sources').exists():
    sp.run(['tar','xzf',str(term),'-C',str(d),'--strip-components=1'],check=True)
def write(path,data):
    if not path.exists() or path.read_bytes()!=data: path.write_bytes(data)
write(d/'Package.swift',(base/'Scripts/Term.package').read_bytes())
# Disable remote OSC 52 in the embedded target. User-initiated Cmd+C/V stay local.
p=d/'Sources/SwiftTerm/Mac/MacLocalTerminalView.swift'
s=p.read_text()
a=s.index('    public func clipboardCopy(source: TerminalView, content: Data)')
b=s.index('    /**',s.index('    public func clipboardRead(source: TerminalView)',a))
write(p,(s[:a]+'''    public func clipboardCopy(source: TerminalView, content: Data) {}
    public func clipboardRead(source: TerminalView) -> Data? { nil }

'''+s[b:]).encode())
hashes={
'linux-x86_64':'2b749b04da1f09a60d08b296b0cb530408f45673bd1e26d6c004b7d96d36f4dd',
'linux-aarch64':'630c47a1ff93112df5a323e4cee8bfe9abaec0d16501f7f160c33093b914ee7c',
'macos-aarch64':'340732b4c4251162487e7865af05b29c45b5ebb667647452916f37253c5e6565',
'macos-x86_64':'9c892d925f02de960ad29e81a8cd1d0ecab68d81178b7179bf8e8648cac12199'}
for k,v in hashes.items():
    get('https://zmx.sh/a/zmx-1.0.2-'+k+'.tar.gz',k+'.tar.gz',v)
# Remote tmux may still count Unicode 16 trigrams as one cell. Adapt both
# UTF-8 insert paths per terminal, without touching the SSH byte stream.
def patch_width(name,changes):
    source=d/'Sources/SwiftTerm'/name
    text=source.read_text()
    for old,new in changes:
        if new in text: continue
        if text.count(old)!=1: raise RuntimeError('Unexpected SwiftTerm source: '+name)
        text=text.replace(old,new)
    write(source,text.encode())
patch_width("TerminalOptions.swift",[
    ("public var regionalIndicatorWidth: RegionalIndicatorWidth", """public var regionalIndicatorWidth: RegionalIndicatorWidth
    public var legacyTrigramWidth = false
    @inline(__always) func narrowTrigram(_ v: UInt32) -> Bool {
        legacyTrigramWidth && ((0x2630...0x2637).contains(v) || (0x268A...0x268F).contains(v))
    }""")])
patch_width("Terminal.swift",[
    ("let width = value >= 0x20 && value < 0x7F ? 1 : UnicodeWidthData.columnWidth(value)",
     "let width = (value >= 0x20 && value < 0x7F) || options.narrowTrigram(value) ? 1 : UnicodeWidthData.columnWidth(value)"),
    ("chWidth = UnicodeUtil.columnWidth(rune: decoded)",
     "chWidth = options.narrowTrigram(decoded.value) ? 1 : UnicodeUtil.columnWidth(rune: decoded)")])
# Give the host the real pointer point. Hover only reads explicit links and one row.
patch_width("Mac/MacTerminalView.swift",[
    ("    func pointerCursor(at point: NSPoint, modifiers:", "    open func pointerCursor(at point: NSPoint, modifiers:")])
# Wake the dedicated Metal RenderLoop directly from the PTY parse thread using
# a concrete weak reference box (never a closure inside generic Locked<Value>,
# which accumulates Swift inout reabstraction thunks until stack overflow).
# When RenderLoop is already active with a published FrameViewState, skip the
# redundant CADisplayLink/FrameDriver wakeup to avoid duplicate GPU draws and
# idle display-link spin after every keystroke.
patch_width("Apple/RenderLoop.swift",[
    ("""    /// Asks for one frame. Safe from any thread, including the render thread.
    func signal () {""",
     """    /// Asks for one frame only if the loop thread is actively running and unpaused.
    /// Returns true when the render loop accepted the wake so callers can skip a
    /// redundant display-link tick.
    @discardableResult
    func signalIfActive () -> Bool {
        let outcome = control.withLock { state -> (active: Bool, shouldWake: Bool) in
            guard !state.stopped, !state.paused, state.thread != nil else {
                return (false, false)
            }
            state.counters.signals += 1
            let wasPending = state.pending
            state.pending = true
            if wasPending {
                state.counters.coalesced += 1
            }
            return (true, !wasPending)
        }
        if outcome.shouldWake {
            semaphore.signal()
        }
        return outcome.active
    }

    /// Asks for one frame. Safe from any thread, including the render thread.
    func signal () {""")])
patch_width("Apple/TerminalRenderOwner.swift",[
    ("""    func publish (_ viewState: FrameViewState) {
        state.withLock { $0.latestViewState = viewState }
    }""",
     """    func publish (_ viewState: FrameViewState) {
        state.withLock { $0.latestViewState = viewState }
    }

    var hasViewState: Bool {
        state.withLock { $0.latestViewState != nil }
    }"""),
    ("    private let publishedVisibility = Locked(TerminalVisibility.potentiallyVisible)",
     """    private struct WeakRenderLoopBox {
        weak var loop: RenderLoop?
    }
    private let publishedVisibility = Locked(TerminalVisibility.potentiallyVisible)
    private let renderLoopWake = Locked(WeakRenderLoopBox())
    func setRenderLoopWake(_ loop: RenderLoop?) {
        renderLoopWake.withLock { $0.loop = loop }
    }
    @discardableResult
    func wakeRenderLoopIfReady() -> Bool {
        guard publishedVisibility.withLock({ $0 != .notVisible }),
              mailbox.hasViewState,
              let loop = renderLoopWake.withLock({ $0.loop }) else {
            return false
        }
        return loop.signalIfActive()
    }"""),
    ("""    func feed (bytes: ArraySlice<UInt8>) -> Bool? {
        feedTransaction { terminal in
            terminal.feed(buffer: bytes)
        }
    }

    /// Feeds one borrowed parser batch. The parse finishes before this method
    /// returns, so the caller can release the source storage after the call.
    func feed(borrowedBytes: Span<UInt8>) -> Bool? {
        feedTransaction { terminal in
            terminal.feedBorrowed(borrowedBytes)
        }
    }

    /// Text variant of ``feed(bytes:)``.
    func feed (text: String) -> Bool? {
        feedTransaction { terminal in
            terminal.feed(text: text)
        }
    }

    private func feedTransaction(_ body: (Terminal) -> Void) -> Bool? {""",
     """    func feed (bytes: ArraySlice<UInt8>) -> Bool? {
        feedTransaction { terminal in
            terminal.feed(buffer: bytes)
        }?.active
    }

    /// Feeds one borrowed parser batch. The parse finishes before this method
    /// returns, so the caller can release the source storage after the call.
    func feed(borrowedBytes: Span<UInt8>) -> Bool? {
        feedTransaction { terminal in
            terminal.feedBorrowed(borrowedBytes)
        }?.active
    }

    /// Feeds one parser batch and reports whether the dedicated Metal RenderLoop
    /// was woken directly (so the caller can skip a redundant FrameDriver tick).
    func feedAndWake (bytes: ArraySlice<UInt8>) -> Bool {
        feedTransaction { terminal in
            terminal.feed(buffer: bytes)
        }?.woke == true
    }

    /// Borrowed-span variant of ``feedAndWake(bytes:)``.
    func feedAndWake(borrowedBytes: Span<UInt8>) -> Bool {
        feedTransaction { terminal in
            terminal.feedBorrowed(borrowedBytes)
        }?.woke == true
    }

    /// Text variant of ``feed(bytes:)``.
    func feed (text: String) -> Bool? {
        feedTransaction { terminal in
            terminal.feed(text: text)
        }?.active
    }

    private func feedTransaction(_ body: (Terminal) -> Void) -> (active: Bool, woke: Bool)? {"""),
    ("        applySynchronizedOutputWatchdogUpdate(result.update, timeout: result.timeout)\n        return result.active",
     """        applySynchronizedOutputWatchdogUpdate(result.update, timeout: result.timeout)
        let woke = !result.active && wakeRenderLoopIfReady()
        return (result.active, woke)"""),
    ("""    func visibleRowsText(_ rows: Range<Int>) -> [String] {
        guard let terminal = currentSession()?.terminal else { return [] }""",
     """    func visibleTailNonEmptyText(limit: Int) -> [String] {
        guard limit > 0, let terminal = currentSession()?.terminal else { return [] }
        return terminal.terminalLock.withLock {
            let buffer = terminal.displayBuffer
            let rowCount = max(0, terminal.rows)
            var out: [String] = []
            out.reserveCapacity(min(limit, rowCount))
            for row in stride(from: rowCount - 1, through: 0, by: -1) {
                let lineIndex = buffer.yDisp + row
                guard lineIndex >= 0, lineIndex < buffer.lines.count else { continue }
                let text = terminal.displayText(buffer: buffer, line: lineIndex, columns: terminal.cols)
                if text.allSatisfy(\\.isWhitespace) { continue }
                out.append(text)
                if out.count >= limit { break }
            }
            out.reverse()
            return out
        }
    }

    func visibleRowsText(_ rows: Range<Int>) -> [String] {
        guard let terminal = currentSession()?.terminal else { return [] }""")])
patch_width("Apple/AppleTerminalView.swift",[
    ("""    func startRenderLoopIfNeeded () {
        guard usesMetalLayerSurfaceSetting, metalView?.needsExternalDrawCall == true,
              renderLoop == nil else {
            return
        }""",
     """    func startRenderLoopIfNeeded () {
        guard usesMetalLayerSurfaceSetting, metalView?.needsExternalDrawCall == true,
              renderLoop == nil else {
            return
        }
#if os(macOS)
        guard window != nil || !suspendsRenderingWhenNotVisible else {
            return
        }
#endif"""),
    ("        renderLoopStorage = loop\n        viewStateLock.unlock()\n        loop.start()",
     "        renderLoopStorage = loop\n        viewStateLock.unlock()\n        if let initialViewState = captureFrameViewState() {\n            publishFrameViewState(initialViewState)\n        }\n        renderOwner.setRenderLoopWake(loop)\n        loop.start()"),
    ("        renderLoopStorage = nil\n        viewStateLock.unlock()\n        loop?.invalidate()",
     "        renderLoopStorage = nil\n        viewStateLock.unlock()\n        renderOwner.setRenderLoopWake(nil)\n        loop?.invalidate()"),
    ("    public nonisolated func visibleRowsText(_ rows: Range<Int>) -> [String] {\n        renderOwner.visibleRowsText(rows)\n    }",
     "    public nonisolated func visibleTailNonEmptyText(limit: Int) -> [String] {\n        renderOwner.visibleTailNonEmptyText(limit: limit)\n    }\n\n    public nonisolated func visibleRowsText(_ rows: Range<Int>) -> [String] {\n        renderOwner.visibleRowsText(rows)\n    }")])
patch_width("Mac/MacLocalTerminalView.swift",[
    ("""    func dataReceived(slice: ArraySlice<UInt8>) {
        frameSignal.markDirty()
        let parse = Profiling.begin(.ioParse, "bytes=%d", slice.count)
        _ = renderOwner.feed(bytes: slice)
        parse.end()
        diagnosticsState.withLock { diagnostics in
            diagnostics.bytesFed += slice.count
            diagnostics.batches += 1
        }
        outputHandler.call()
        frameSignal.markDirty()
    }

    func dataReceivedBorrowed(_ bytes: Span<UInt8>) {
        frameSignal.markDirty()
        let parse = Profiling.begin(.ioParse, "bytes=%d", bytes.count)
        _ = renderOwner.feed(borrowedBytes: bytes)
        parse.end()
        diagnosticsState.withLock { diagnostics in
            diagnostics.bytesFed += bytes.count
            diagnostics.batches += 1
        }
        outputHandler.call()
        frameSignal.markDirty()
    }""",
     """    func dataReceived(slice: ArraySlice<UInt8>) {
        let parse = Profiling.begin(.ioParse, "bytes=%d", slice.count)
        let woke = renderOwner.feedAndWake(bytes: slice)
        parse.end()
        diagnosticsState.withLock { diagnostics in
            diagnostics.bytesFed += slice.count
            diagnostics.batches += 1
        }
        outputHandler.call()
        if !woke {
            frameSignal.markDirty()
        }
    }

    func dataReceivedBorrowed(_ bytes: Span<UInt8>) {
        let parse = Profiling.begin(.ioParse, "bytes=%d", bytes.count)
        let woke = renderOwner.feedAndWake(borrowedBytes: bytes)
        parse.end()
        diagnosticsState.withLock { diagnostics in
            diagnostics.bytesFed += bytes.count
            diagnostics.batches += 1
        }
        outputHandler.call()
        if !woke {
            frameSignal.markDirty()
        }
    }""")])
# Reuse the IME marked-text overlay view and bounded glyph advance cache instead
# of destroying/recreating an NSTextView on every Chinese commit, and coalesce
# terminal lock reads.
patch_width("Mac/MacTerminalView.swift",[
    ("""            let frameSignal = frameDriver.signal
            renderer.requestRedraw = { frameSignal.markDirty() }""",
     """            let frameSignal = frameDriver.signal
            renderer.requestRedraw = { [weak owner = renderOwner] in
                guard let owner else { return }
                if !owner.wakeRenderLoopIfReady() {
                    frameSignal.markDirty()
                }
            }"""),
    ("""            let frameSignal = frameDriver.signal
            newRenderer.requestRedraw = { frameSignal.markDirty() }""",
     """            let frameSignal = frameDriver.signal
            newRenderer.requestRedraw = { [weak owner = renderOwner] in
                guard let owner else { return }
                if !owner.wakeRenderLoopIfReady() {
                    frameSignal.markDirty()
                }
            }"""),
    ("""        guard let markedTextStorage, markedTextStorage.length > 0 else {
            markedTextOverlay?.removeFromSuperview()
            markedTextOverlay = nil
            markedTextAdvanceCache = nil
            markedTextFirstLineRect = nil
            return
        }

        let overlay: DictationOverlayTextView
        if let existing = markedTextOverlay {
            overlay = existing
        } else {""",
     """        guard let markedTextStorage, markedTextStorage.length > 0 else {
            if let existing = markedTextOverlay, !existing.isHidden {
                existing.isHidden = true
                existing.string = ""
            }
            markedTextFirstLineRect = nil
            return
        }

        let overlay: DictationOverlayTextView
        if let existing = markedTextOverlay {
            if existing.isHidden {
                addSubview(existing, positioned: .above, relativeTo: nil)
                existing.isHidden = false
            }
            overlay = existing
        } else {"""),
    ("""            addSubview(tv, positioned: .above, relativeTo: nil)
            markedTextOverlay = tv
            overlay = tv
        }

        // Match the background of the cell under the caret so the overlay blends
        // in with the row it covers. TUIs such as Codex paint their input line
        // with an explicit background; the terminal's default background would
        // show up there as a dark band. Falls back to `effectiveNativeBackgroundColor`
        // (typically `NSColor.windowBackgroundColor` when the host has called
        // `configureNativeColors()`) when the cell carries no color of its own.
        let caretColors = markedTextColorsAtCaret()
        overlay.overlayBackgroundColor = caretColors.background
        overlay.coverEnd = { [weak self] textEnd in
            self?.markedTextCoverEnd(textEnd: textEnd) ?? textEnd
        }""",
     """            tv.coverEnd = { [weak self] textEnd in
                self?.markedTextCoverEnd(textEnd: textEnd) ?? textEnd
            }
            addSubview(tv, positioned: .above, relativeTo: nil)
            markedTextOverlay = tv
            overlay = tv
        }

        let caretColors = markedTextColorsAtCaret()
        overlay.overlayBackgroundColor = caretColors.background"""),
    ("""                if cacheable {
                    advances[substring] = advance
                }""",
     """                if cacheable {
                    if advances.count >= 256 { advances.removeAll(keepingCapacity: true) }
                    advances[substring] = advance
                }"""),
    ("""        let cols = withTerminal { $0.cols }
        let overlayWidth = CGFloat(max(1, cols)) * cellDimension.width
        // Use `caretFrame`, not `caretView.frame`: Metal draws the cursor
        // itself and does not move `caretView`.
        let caret = caretFrame
        let caretX = max(0, caret.origin.x - overlayX)
        // The terminal moves a wide character that does not fit in the cells
        // left on the caret's row to the next row, so the overlay starts there.
        // After a write that fills the last column, the caret stays on that
        // column with a wrap pending, and with autowrap set any character goes
        // to the next row.
        let wrapPending = withTerminal { $0.wraparound && $0.displayBuffer.pendingWrap }""",
     """        let (cols, wrapPending) = withTerminal { ($0.cols, $0.wraparound && $0.displayBuffer.pendingWrap) }
        let overlayWidth = CGFloat(max(1, cols)) * cellDimension.width
        let caret = caretFrame
        let caretX = max(0, caret.origin.x - overlayX)"""),
    ("        let anchor = markedTextOverlay != nil ? markedTextFirstLineRect ?? caretFrame : caretFrame",
     "        let anchor = (markedTextOverlay?.isHidden == false) ? markedTextFirstLineRect ?? caretFrame : caretFrame")])
# Fix selection edge cases: include last column on non-exclusive drag & selectAll,
# align wide-character start/end boundaries, and trim TUI right-padding spaces
# on non-wrapped rows while preserving soft-wrapped lines and intentional spaces.
patch_width("SelectionService.swift",[
    ("""            } else if start.col > end.col {
                lowerColumn = end.col
                upperColumn = start.col
            } else {""",
     """            } else if start.col > end.col {
                lowerColumn = end.col
                upperColumn = start.col + (!exclusiveEnd && start.col == cols - 1 ? 1 : 0)
            } else {"""),
    ("""    public func getSelectedText () -> String {
        if isBlock {
            return blockText ()
        }
        var (min, max) = if Position.compare(start, end) == .before {
            (start, end)
        } else {
            (end, start)
        }
        // A row selection ends in the last column and covers it, so a full
        // last row is copied whole.
        if selectionMode == .row {
            max.col = terminal.cols
        }
        let r = terminal.getDisplayText(start: min, end: max)
        return r
    }""",
     """    public func getSelectedText () -> String {
        if isBlock {
            return blockText ()
        }
        var (min, max) = if Position.compare(start, end) == .before {
            (start, end)
        } else {
            (end, start)
        }
        guard min != max else {
            return ""
        }
        let buffer = terminal.displayBuffer
        if min.row >= 0, min.row < buffer.lines.count {
            let line = buffer.lines [min.row]
            if min.col > 0, min.col < line.count,
               line.packedWidth (at: min.col) == 0, line.packedWidth (at: min.col - 1) == 2 {
                min.col -= 1
            }
        }
        // A row selection, or a non-exclusive drag ending in the last column
        // (matching `selectedColumns`), covers the last column whole.
        if selectionMode == .row || (!exclusiveEnd && max.col == terminal.cols - 1) {
            max.col = terminal.cols
        } else if max.row >= 0, max.row < buffer.lines.count {
            let line = buffer.lines [max.row]
            if max.col > 0, max.col < line.count,
               line.packedWidth (at: max.col) == 0, line.packedWidth (at: max.col - 1) == 2 {
                max.col += 1
            }
        }
        let r = terminal.getDisplayText(start: min, end: max)
        return r
    }""")])
# Track xterm XTMODKEYS (modifyOtherKeys: CSI > 4 ; Ps m) for Shift/Option+Enter
# under tmux extended-keys and modern TUIs, and trim TUI right-padding spaces
# on non-wrapped rows during selection extraction.
patch_width("Terminal.swift",[
    ("""        keyboardModeNormal = KeyboardModeState()
        keyboardModeAlt = KeyboardModeState()""",
     """        keyboardModeNormal = KeyboardModeState()
        keyboardModeAlt = KeyboardModeState()
        modifyOtherKeys = 0"""),
    ("""        case 1:
            // Configure Modifier Key Reporting Formats
            // TODO: XTMODKEYS
            if collect[0] == UInt8(ascii: ">") {
                break
            }""",
     """        case 1:
            // Configure Modifier Key Reporting Formats (XTMODKEYS)
            if collect[0] == UInt8(ascii: ">") {
                if pars.count == 0 || (pars.count == 1 && pars[0] == 0) {
                    modifyOtherKeys = 0
                } else if pars[0] == 4 {
                    let value = pars.count > 1 ? pars[1] : 0
                    modifyOtherKeys = max(0, min(2, value))
                }
            } else if collect[0] == UInt8(ascii: "?"), pars.count >= 1, pars[0] == 4 {
                sendResponse(cc.CSI, ">4;\\(modifyOtherKeys)m")
            }"""),
    ("""        // get the first line
        var bufferLine = buf.lines [start.row]
        if bufferLine.hasAnyContent() {
            let str: String = translateBufferLineToString (buffer: buf, line: start.row, start: start.col, end: start.row < end.row ? -1 : end.col)
            
            let fragment = LineFragment (text: str, line: start.row, location: start.col, length: str.count)
            currentLine.add (fragment: fragment)
        }
        
        // get the middle rows
        var line = start.row + 1
        var isWrapped = false
        while line < end.row {
            bufferLine = buffer.lines [line]
            isWrapped = bufferLine.isWrapped
            
            str = translateBufferLineToString (buffer: buf, line: line, start: 0, end: -1)
            
            if bufferLine.hasAnyContent () {""",
     """        func trimTrailingPadding(_ text: String, rowIndex: Int, endCol: Int) -> String {
            let nextWrapped = rowIndex + 1 < buf.lines.count && buf.lines [rowIndex + 1].isWrapped
            guard !nextWrapped, !text.isEmpty else { return text }
            let bLine = buf.lines [rowIndex]
            if endCol != -1 {
                let checkStart = max(0, min(endCol, bLine.count))
                for c in checkStart..<bLine.count {
                    let code = bLine.packedCode(at: c)
                    if code != 0 && code != 32 {
                        return text
                    }
                }
            }
            var trimmed = text
            while trimmed.last == " " { trimmed.removeLast() }
            return trimmed
        }

        // get the first line
        var bufferLine = buf.lines [start.row]
        if bufferLine.hasAnyContent() {
            let firstEnd = start.row < end.row ? -1 : end.col
            let str: String = trimTrailingPadding(
                translateBufferLineToString (buffer: buf, line: start.row, start: start.col, end: firstEnd),
                rowIndex: start.row, endCol: firstEnd)
            
            let fragment = LineFragment (text: str, line: start.row, location: start.col, length: str.count)
            currentLine.add (fragment: fragment)
        }
        
        // get the middle rows
        var line = start.row + 1
        var isWrapped = false
        while line < end.row {
            bufferLine = buffer.lines [line]
            isWrapped = bufferLine.isWrapped
            
            str = trimTrailingPadding(
                translateBufferLineToString (buffer: buf, line: line, start: 0, end: -1),
                rowIndex: line, endCol: -1)
            
            if bufferLine.hasAnyContent () {"""),
    ("""                isWrapped = bufferLine.isWrapped
                str = translateBufferLineToString (buffer: buf, line: end.row, start: 0, end: end.col)
                if !isWrapped {""",
     """                isWrapped = bufferLine.isWrapped
                str = trimTrailingPadding(
                    translateBufferLineToString (buffer: buf, line: end.row, start: 0, end: end.col),
                    rowIndex: end.row, endCol: end.col)
                if !isWrapped {"""),
    ("    /// Whether DEC private mode 5522 is stored as set.\n    public private(set) var kittyPasteEventsEnabled: Bool = false",
     "    /// Whether DEC private mode 5522 is stored as set.\n    public private(set) var kittyPasteEventsEnabled: Bool = false\n\n    /// xterm XTMODKEYS modifyOtherKeys level (0, 1, or 2).\n    public private(set) var modifyOtherKeys: Int = 0")])
# Keep Shift-bypassed local selection drags local even if Shift is released
# before mouseUp, handle single-cell drags (including wide CJK chars), and
# expose modifyOtherKeysMode + enriched relayFileHit (with cell style & context).
patch_width("Mac/MacTerminalView.swift",[
    ("        if didSelectionDrag || optionDragIsLocal {",
     "        if didSelectionDrag || optionDragIsLocal || shiftDragIsLocal {"),
    ("        guard !didSelectionDrag, !optionDragIsLocal,",
     "        guard !didSelectionDrag, !optionDragIsLocal, !shiftDragIsLocal,"),
    ("""    /// Set when an Option press left mouse reporting to select a block. The
    /// rest of the press, the release too, stays in the view.
    private var optionDragIsLocal = false

    /// Starts the selection a drag makes: a block when the press held
    /// Option, else a stream. Callers hold the terminal lock.
    private func beginDragSelectionLocked(to hit: Position) {
        terminal.terminalLock.preconditionLocked()
        let anchor = pointerPressGrid ?? hit
        if pressSelectsBlock {
            selection.startBlockSelection(bufferPosition: anchor)
        } else {
            selection.setSoftStart(bufferPosition: anchor)
            selection.startSelection()
        }
        selection.dragExtend(bufferPosition: hit)
    }""",
     """    /// Set when an Option press left mouse reporting to select a block. The
    /// rest of the press, the release too, stays in the view.
    private var optionDragIsLocal = false
    /// Set when a Shift press bypassed mouse reporting for a local selection.
    /// Keeps the drag and release local even if Shift is lifted before mouseUp.
    private var shiftDragIsLocal = false

    /// Extends a character drag selection while keeping a single-cell (or single
    /// wide-character) drag from collapsing back to an empty range when the pointer
    /// moves within the starting cell.
    private func extendDragSelectionLocked(to hit: Position) {
        terminal.terminalLock.preconditionLocked()
        if !selection.isBlock, selection.selectionMode == .character {
            let buffer = terminal.displayBuffer
            var normalized = hit
            if normalized.row >= 0, normalized.row < buffer.lines.count {
                let line = buffer.lines [normalized.row]
                if normalized.col > 0, normalized.col < line.count,
                   line.packedWidth (at: normalized.col) == 0, line.packedWidth (at: normalized.col - 1) == 2 {
                    normalized.col -= 1
                }
                if normalized == selection.start {
                    let w = normalized.col < line.count ? max(1, Int(line.packedWidth (at: normalized.col))) : 1
                    selection.dragExtend(bufferPosition: Position(col: min(terminal.cols, normalized.col + w), row: normalized.row))
                    return
                }
            }
        }
        selection.dragExtend(bufferPosition: hit)
    }

    /// Starts the selection a drag makes: a block when the press held
    /// Option, else a stream. Callers hold the terminal lock.
    private func beginDragSelectionLocked(to hit: Position) {
        terminal.terminalLock.preconditionLocked()
        var anchor = pointerPressGrid ?? hit
        if pressSelectsBlock {
            selection.startBlockSelection(bufferPosition: anchor)
            selection.dragExtend(bufferPosition: hit)
            return
        }
        let buffer = terminal.displayBuffer
        if anchor.row >= 0, anchor.row < buffer.lines.count {
            let line = buffer.lines [anchor.row]
            if anchor.col > 0, anchor.col < line.count,
               line.packedWidth (at: anchor.col) == 0, line.packedWidth (at: anchor.col - 1) == 2 {
                anchor.col -= 1
            }
        }
        selection.setSoftStart(bufferPosition: anchor)
        selection.startSelection()
        extendDragSelectionLocked(to: hit)
    }"""),
    ("        return allowMouseReporting && !optionDragIsLocal && !shiftBypassesMouseReportingLocked(for: event)",
     "        return allowMouseReporting && !optionDragIsLocal && !shiftDragIsLocal && !shiftBypassesMouseReportingLocked(for: event)"),
    ("""        let hadDragState = didSelectionDrag || optionDragIsLocal || pressSelectsBlock || heldOptionPress != nil
        guard hadDragState else { return }
        let wasSelectionDrag = didSelectionDrag || optionDragIsLocal
        didSelectionDrag = false
        optionDragIsLocal = false""",
     """        let hadDragState = didSelectionDrag || optionDragIsLocal || shiftDragIsLocal || pressSelectsBlock || heldOptionPress != nil
        guard hadDragState else { return }
        let wasSelectionDrag = didSelectionDrag || optionDragIsLocal || shiftDragIsLocal
        didSelectionDrag = false
        optionDragIsLocal = false
        shiftDragIsLocal = false"""),
    ("""        let wasSelectionDrag = didSelectionDrag || optionDragIsLocal
        didSelectionDrag = false
        previousPressureStage = 0
        forceClickHandledForCurrentPress = false
        heldOptionPress = nil
        optionDragIsLocal = false""",
     """        let wasSelectionDrag = didSelectionDrag || optionDragIsLocal || shiftDragIsLocal
        didSelectionDrag = false
        previousPressureStage = 0
        forceClickHandledForCurrentPress = false
        heldOptionPress = nil
        optionDragIsLocal = false
        shiftDragIsLocal = false"""),
    ("""            pointerPressSnapshot.pressWasSemanticEligible = true
            let hit = pressLocation""",
     """            if allowMouseReporting && terminal.mouseMode != .off && shiftBypassesMouseReportingLocked(for: event) {
                shiftDragIsLocal = true
            }
            pointerPressSnapshot.pressWasSemanticEligible = true
            let hit = pressLocation"""),
    ("""            let pressWasLocal = pointerPressSnapshot.pressWasSemanticEligible || optionDragIsLocal
            let wasSelectionDrag = didSelectionDrag || optionDragIsLocal
            ignoredPrimaryPointerPress = false
            didSelectionDrag = false
            pointerPressSnapshot.pressWasSemanticEligible = false
            pointerPressPoint = nil
            pointerPressGrid = nil
            pointerPressScreenGrid = nil
            forceClickHandledForCurrentPress = false
            heldOptionPress = nil
            optionDragIsLocal = false""",
     """            let pressWasLocal = pointerPressSnapshot.pressWasSemanticEligible || optionDragIsLocal || shiftDragIsLocal
            let wasSelectionDrag = didSelectionDrag || optionDragIsLocal || shiftDragIsLocal
            ignoredPrimaryPointerPress = false
            didSelectionDrag = false
            pointerPressSnapshot.pressWasSemanticEligible = false
            pointerPressPoint = nil
            pointerPressGrid = nil
            pointerPressScreenGrid = nil
            forceClickHandledForCurrentPress = false
            heldOptionPress = nil
            optionDragIsLocal = false
            shiftDragIsLocal = false"""),
    ("""        let (hit, startedDrag) = withTerminal { terminal -> (Position, Bool) in
            let hit = calculateMouseHitLocked(at: releasePoint).grid
            let leftReporting = releaseHeldOptionPressForDragLocked(to: releasePoint, hit: hit)
            guard !didSelectionDrag, !forceClickHandledForCurrentPress,
                  heldOptionPress == nil,
                  !(reportsMouseLocked(for: event) && terminal.mouseMode != .off),
                  isSelectionDrag(to: releasePoint, hit: hit,
                                  yDisp: terminal.displayBuffer.yDisp) else {
                return (hit, false)
            }
            if selection.active && !leftReporting {
                selection.dragExtend(bufferPosition: hit)
            } else if pointerPressGrid != nil {
                beginDragSelectionLocked(to: hit)
            }
            return (hit, true)
        }""",
     """        let (hit, startedDrag) = withTerminal { terminal -> (Position, Bool) in
            let hit = calculateMouseHitLocked(at: releasePoint).grid
            let leftReporting = releaseHeldOptionPressForDragLocked(to: releasePoint, hit: hit)
            if didSelectionDrag, !forceClickHandledForCurrentPress, selection.active {
                extendDragSelectionLocked(to: hit)
                return (hit, false)
            }
            guard !didSelectionDrag, !forceClickHandledForCurrentPress,
                  heldOptionPress == nil,
                  !(reportsMouseLocked(for: event) && terminal.mouseMode != .off),
                  isSelectionDrag(to: releasePoint, hit: hit,
                                  yDisp: terminal.displayBuffer.yDisp) else {
                return (hit, false)
            }
            if selection.active && !leftReporting {
                extendDragSelectionLocked(to: hit)
            } else if pointerPressGrid != nil {
                beginDragSelectionLocked(to: hit)
            }
            return (hit, true)
        }"""),
    ("""            if selection.active && !leftReporting {
                selection.dragExtend(bufferPosition: Position(col: hit.col, row: hit.row))
            } else {
                beginDragSelectionLocked(to: hit)
            }""",
     """            if selection.active && !leftReporting {
                extendDragSelectionLocked(to: Position(col: hit.col, row: hit.row))
            } else {
                beginDragSelectionLocked(to: hit)
            }""")])
# Replace the previous helper block cleanly on re-runs (idempotent).
mac=d/'Sources/SwiftTerm/Mac/MacTerminalView.swift'
text=mac.read_text()
start=text.find("    public var modifyOtherKeysMode: Int {")
if start<0:
    start=text.find("    public func relayFileHit(at point: CGPoint")
if start>=0:
    write(mac,(text[:start]+text[text.index("    func calculateMouseHit (with event: NSEvent)",start):]).encode())
# Use the same display buffer and grid as selection.
patch_width("Mac/MacTerminalView.swift",[("    func calculateMouseHit (with event: NSEvent)", """    public var modifyOtherKeysMode: Int {
        withTerminal { $0.modifyOtherKeys }
    }

    public func relayFileHit(at point: CGPoint, implicit:Bool = true) -> (link:String?, explicit:Bool, row:String, offset:Int, previousRows:[String], isDimOrItalic:Bool)? {
        withTerminal { t in
            let pos = calculateMouseHitLocked(at:point).grid
            let b = t.displayBuffer
            guard pos.row >= 0, pos.row < b.lines.count, pos.col >= 0, pos.col < b.lines[pos.row].count else {return nil}
            let match = t.linkMatch(at:.buffer(pos), mode:implicit ? .explicitAndImplicit : .explicitOnly)
            var col = pos.col
            if col > 0 && b.lines[pos.row].packedWidth(at: col - 1) == 2 {col -= 1}
            let cellAttr = b.lines[pos.row].packedAttribute(at: col)
            let style = cellAttr.style
            let isMutedGray: Bool = {
                switch cellAttr.fg {
                case .ansi256(let code):
                    return code == 8 || (240...247).contains(code)
                case .trueColor(let r, let g, let b):
                    let lo = min(r, min(g, b))
                    let hi = max(r, max(g, b))
                    return hi - lo <= 18 && lo >= 90 && hi <= 170
                case .defaultColor, .defaultInvertedColor:
                    return false
                }
            }()
            let isDimOrItalic = style.contains(.dim) || style.contains(.italic) || isMutedGray
            let startPrev = max(0, pos.row - 24)
            var previousRows: [String] = []
            if startPrev < pos.row {
                previousRows.reserveCapacity(pos.row - startPrev)
                for r in startPrev..<pos.row {
                    previousRows.append(t.displayText(buffer:b, line:r, columns:t.cols))
                }
            }
            let prefix = t.displayText(buffer:b,line:pos.row,columns:col)
            return (match?.text, match?.isExplicit ?? false, t.displayText(buffer:b,line:pos.row,columns:t.cols), prefix.utf16.count, previousRows, isDimOrItalic)
        }
    }

    func calculateMouseHit (with event: NSEvent)""")])
write(marker,(patch_version+'\n').encode())
