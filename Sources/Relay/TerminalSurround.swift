import AppKit

/// The border arms Escape without taking the text input client away from SwiftTerm.
final class TerminalSurround:NSView {
    weak var console:Console?
    var back:(()->Void)?
    // SwiftUI may propose a zero frame while switching panels. Keep the last real PTY size.
    func fitTerminal() {
        guard let console, console.terminal.superview === self,
              bounds.width > 150, bounds.height > 72 else {return}
        let inner=backingAlignedRect(bounds.insetBy(dx:14,dy:12),options:.alignAllEdgesNearest)
        if console.terminal.frame != inner { console.terminal.frame=inner;syncPrompt() }
    }
    private var preparationPending=false
    private var needsFocus=true
    func prepareTerminal() {
        guard !preparationPending,let c=console, !c.ended, !c.started || needsFocus,
              window != nil,bounds.width>150,bounds.height>72 else {return}
        preparationPending=true
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
            self.preparationPending=false
            guard self.window != nil,c.surround === self,c.terminal.superview === self,
                  self.bounds.width>150,self.bounds.height>72,!c.ended else {return}
            self.fitTerminal()
            c.launch()
            self.syncPrompt()
            if self.needsFocus && c.started { self.needsFocus=false; c.focus() }
        }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fitTerminal()
    }
    override func layout() {
        super.layout()
        fitTerminal();prepareTerminal()
    }
    override func resizeSubviews(withOldSize oldSize:NSSize) {
        fitTerminal();prepareTerminal()
    }
    private var monitor:Any?
    override func viewWillMove(toWindow newWindow:NSWindow?) {
        if let monitor {NSEvent.removeMonitor(monitor);self.monitor=nil}
        if newWindow==nil {console?.inputRevision &+= 1}
        super.viewWillMove(toWindow:newWindow)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil,monitor==nil else {return}
        needsFocus=true; prepareTerminal()
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.scrollWheel,.rightMouseDown]) { [weak self] event in
            guard let self else {return event}
            return self.route(event)
        }
    }
    private func route(_ event:NSEvent)->NSEvent? {
        guard let window,event.window === window,window.attachedSheet == nil,
              let c=console,c.surround === self,c.terminal.superview === self else {return event}
        if event.type != .keyDown,let box=c.editor,!box.isHidden,box.superview === self,
           box.frame.contains(convert(event.locationInWindow,from:nil)) {return event}
        if event.type == .scrollWheel || event.type == .rightMouseDown {
            if event.momentumPhase.isEmpty && c.terminal.frame.contains(convert(event.locationInWindow,from:nil)) {
                c.recordAction()
            }
            return event
        }
        if event.type == .leftMouseDown {
            c.inputRevision &+= 1
            let point=convert(event.locationInWindow,from:nil)
            if c.frameSelected {c.frameSelected=false}
            if c.terminal.frame.contains(point) {
                c.acknowledge()
                if window.firstResponder !== c.terminal {c.focus()}
            }
            return event
        }
        if let editor=c.editor,editor.editing,!editor.text.hasMarkedText(),event.keyCode==53,
           event.modifierFlags.intersection([.shift,.command,.option,.control]) == .control {
            if !event.isARepeat {back?()}
            return nil
        }
        guard window.firstResponder === c.terminal else {return event}
        c.inputRevision &+= 1
        c.acknowledge()
        if beginDraft(event,c) {return nil}
        let selected=c.frameSelected
        if selected {c.frameSelected=false}
        let flags=event.modifierFlags.intersection([.shift,.command,.option,.control])
        if event.keyCode==53 && (flags == .control || (selected && flags.isEmpty)) {
            if !event.isARepeat {back?()}
            return nil
        }
        if c.terminal.hasMarkedText() {return event}
        if (event.keyCode==36 || event.keyCode==76) && c.sending && flags.isEmpty {
            NSSound.beep();return nil
        }
        // The first Ctrl-C clears the selection. Holding it must not interrupt the process.
        if event.isARepeat && event.keyCode==8 && flags == .control {return nil}
        if let action=TerminalKey.match(event.keyCode,flags,composing:false,selected:event.keyCode==8 && c.terminal.selectionActive) {
            if event.isARepeat {
                switch action {
                case .bytes,.newline:break
                default:return nil
                }
            }
            if c.perform(action) {return nil}
        }
        // Return just disarms the frame, so it never submits a pending command by accident.
        if selected && flags.isEmpty && (event.keyCode==36 || event.keyCode==76) {return nil}
        return event
    }
    func selectFrame() {
        guard let console else {return}
        console.focus()
        console.frameSelected=true
    }
    override func mouseDown(with event:NSEvent) {selectFrame()}
}
