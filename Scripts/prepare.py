from pathlib import Path
import hashlib, subprocess as sp, shutil, re
base=Path(__file__).resolve().parents[1]
folder=base/'.build/downloads'
folder.mkdir(exist_ok=True,parents=True)
def get(url,name,digest):
    dest=folder/name
    if not dest.exists():
        sp.run(['curl','-fLSs','--max-time','100',url,'-o',str(dest)],check=True)
    if hashlib.sha256(dest.read_bytes()).hexdigest()!=digest:
        raise SystemExit('checksum mismatch: '+name)
    return dest
sparkle=get("https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip","Sparkle-2.11.0.zip","f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15")
sparkle_dir=base/".build/Sparkle"
if not (sparkle_dir/"Sparkle.xcframework").exists() or not (sparkle_dir/"VERSION").exists() or (sparkle_dir/"VERSION").read_text().strip()!="2.11.0":
    if sparkle_dir.exists(): shutil.rmtree(sparkle_dir)
    sp.run(["ditto","-x","-k",sparkle,sparkle_dir],check=True)
    (sparkle_dir/"VERSION").write_text("2.11.0")
term=get('https://codeload.github.com/migueldeicaza/SwiftTerm/tar.gz/a3dd7830c17fb03bb81f21d1f4b3bc8781a965ef','term.tgz','aafffef9bef7eff5a037c336e219786ec611dff1f45e18df345f3831fd20c945')
d=base/'.build/SwiftTerm'
d.mkdir(exist_ok=True)
if not (d/'Sources').exists():
    sp.run(['tar','xzf',str(term),'-C',str(d),'--strip-components=1'],check=True)
def write(path,data):
    if path.read_bytes()!=data: path.write_bytes(data)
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
# Provide a bounded cursor sample without copying a screen of styled cells.
prompt=d/'Sources/SwiftTerm/RelayPrompt.swift'
if not prompt.exists(): prompt.touch()
write(prompt,(base/'Scripts/TermPrompt.swift').read_bytes())
patch_width("TerminalOptions.swift",[("public var initialBidiState: BidiPresentationState",
    "public var initialBidiState: BidiPresentationState\n    public var relayPrompts = false\n    public var relayTmux = false")])
patch_width("Apple/TerminalRenderOwner.swift",[("    func stateSnapshot() -> TerminalViewStateSnapshot {","""    func relayPromptState() -> RelayPromptState {
        guard let t = currentSession()?.terminal else {return .absent}
        return t.terminalLock.withLock {
            if t.synchronizedOutputActive {return .refreshing}
            guard let prompt=t.relayPrompt() else {return .absent}
            return .ready(row:prompt.row,rows:prompt.rows)
        }
    }

    func stateSnapshot() -> TerminalViewStateSnapshot {""")])
patch_width("Apple/AppleTerminalView.swift",[("    public nonisolated func terminalStateSnapshot() -> TerminalViewStateSnapshot {","""    public nonisolated func relayPromptState() -> RelayPromptState {
        renderOwner.relayPromptState()
    }

    public nonisolated func relayPromptSample() -> (row:Int, rows:Int)? {
        guard case let .ready(row,rows) = relayPromptState() else {return nil}
        return (row,rows)
    }

    public nonisolated func terminalStateSnapshot() -> TerminalViewStateSnapshot {""")])
patch_width("Apple/TerminalSnapshot.swift",[
    ("        let visibleCount = max(0, min(buffer.rows, buffer.lines.count - firstRow))","""        var relayInputBand: Int?
        let visibleCount = max(0, min(buffer.rows, buffer.lines.count - firstRow))"""),
    ("""                anyContentChanged = true
                destination.line.copyForSnapshot(from: source, arena: snapshotArena)
                destination.recordSource(source)""","""                anyContentChanged = true
                destination.line.copyForSnapshot(from: source, arena: snapshotArena)
                if terminal.options.relayPrompts, source.count > 0, case .trueColor = source[0].attribute.bg {
                    if relayInputBand == nil {
                        relayInputBand = terminal.relayPrompt().map { buffer.yBase + $0.row } ?? -1
                    }
                    if let anchor = relayInputBand, absoluteRow < anchor - 1 {
                        terminal.relayHistory(destination.line, buffer:buffer, at:absoluteRow, anchor:anchor)
                    }
                }
                destination.recordSource(source)""")])
# Give the host the real pointer point. Hover only reads explicit links and one row.
patch_width("Mac/MacTerminalView.swift",[
    ("    func pointerCursor(at point: NSPoint, modifiers:", "    open func pointerCursor(at point: NSPoint, modifiers:")])
# Replace the previous click-only helper in already prepared checkouts.
mac=d/'Sources/SwiftTerm/Mac/MacTerminalView.swift'
text=mac.read_text()
start=text.find("    public func relayFileHit(at point: CGPoint) ->")
if start>=0:
    write(mac,(text[:start]+text[text.index("    func calculateMouseHit (with event: NSEvent)",start):]).encode())
# Use the same display buffer and grid as selection.
patch_width("Mac/MacTerminalView.swift",[("    func calculateMouseHit (with event: NSEvent)", """    public func relayFileHit(at point: CGPoint, implicit:Bool = true) -> (link:String?, explicit:Bool, row:String, offset:Int)? {
        withTerminal { t in
            let pos = calculateMouseHitLocked(at:point).grid
            let b = t.displayBuffer
            guard pos.row >= 0, pos.row < b.lines.count, pos.col >= 0, pos.col < b.lines[pos.row].count else {return nil}
            let match = t.linkMatch(at:.buffer(pos), mode:implicit ? .explicitAndImplicit : .explicitOnly)
            var col = pos.col
            if col > 0 && b.lines[pos.row][col-1].width == 2 {col -= 1}
            let prefix = t.displayText(buffer:b,line:pos.row,columns:col)
            return (match?.text, match?.isExplicit ?? false, t.displayText(buffer:b,line:pos.row,columns:t.cols),prefix.utf16.count)
        }
    }

    func calculateMouseHit (with event: NSEvent)""")])
