import AppKit
import SwiftTerm

extension TerminalSurround {
    func syncPrompt() {
        guard let c=console,c.surround === self,c.terminal.superview === self else {return}
        let t=c.terminal
        let enabled=(c.isLocal || c.item.kind != .plain) && c.connected && !c.ended && !c.nativeInput &&
            !c.localSelection && window != nil && t.frame.width>230
        let state:RelayPromptState = enabled ? t.relayPromptState():.absent
        // During a synchronized repaint the user still sees the previous frame.
        if case .refreshing=state {return}
        guard case let .ready(row,rows)=state else {
            if let editor=c.editor,editor.superview === self,!editor.isHidden {
                if editor.editing {c.focus()}
                editor.isHidden=true
            }
            if c.promptVisible {c.promptVisible=false}
            return
        }
        let cell=t.getOptimalFrameSize().height/CGFloat(rows)
        let band=NSRect(x:t.frame.minX,y:t.frame.maxY-CGFloat(row+2)*cell,width:t.frame.width,height:cell*3)
        let editor=c.editor ?? PromptEditor(frame:.zero)
        if editor.superview !== self {
            editor.removeFromSuperview()
            addSubview(editor,positioned:.above,relativeTo:t)
            c.editor=editor
            editor.bind(c)
        }
        editor.place(band,theme:c.promptTheme,size:t.font.pointSize)
        if editor.isHidden {editor.isHidden=false}
        if !c.promptVisible {c.promptVisible=true}
    }
    func beginDraft(_ event:NSEvent,_ c:Console)->Bool {
        guard c.promptVisible,!c.frameSelected,!c.terminal.hasMarkedText(),
              let editor=c.editor,!editor.isHidden,editor.superview === self else {return false}
        let mods=event.modifierFlags.intersection([.shift,.control,.command,.option])
        let paste=event.keyCode==9 && (mods == .command || mods == .control || mods == [.command,.shift])
        let printable=mods.isDisjoint(with:[.command,.control]) &&
            (event.characters?.unicodeScalars.first.map{$0.value>=32 && !(0xf700...0xf8ff).contains($0.value) && $0.value != 127} ?? false)
        let send = !editor.isEmpty && (event.keyCode==36 || event.keyCode==76)
        guard paste || printable || send else {return false}
        if printable && editor.isEmpty && ["/","?","!"].contains(event.characters ?? "") {
            editor.isHidden=true;c.promptVisible=false
            return false
        }
        if case .absent=c.terminal.relayPromptState() {syncPrompt();return false}
        guard window?.makeFirstResponder(editor.text)==true else {return false}
        if paste {
            if mods.contains(.shift) {editor.text.pasteAsPlainText(nil)}
            else {editor.text.pasteBoard(.general,preferImage:mods == .control)}
        } else {editor.text.keyDown(with:event)}
        return true
    }
}
