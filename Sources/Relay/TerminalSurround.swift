import AppKit

/// The border arms Escape without taking the text input client away from SwiftTerm.
final class TerminalSurround:NSView {
    weak var console:Console?
    var back:(()->Void)?
    private var fillColor:CGColor?
    private var currentOpacity:Double = 1.0
    private var currentPadding:TerminalPadding = .standard
    var edgeStripFrames:[CGRect] { edgeLayers.map(\.frame) }
    var edgeStripsVisible:Bool { edgeLayers.allSatisfy { !$0.isHidden } }
    // Four reusable edge strips paint only the padding ring around the Metal terminal
    // when translucent so the terminal interior never double-composites alpha.
    private let edgeLayers:[CALayer] = (0..<4).map { _ in
        let l=CALayer()
        l.actions=["position":NSNull(),"bounds":NSNull(),"backgroundColor":NSNull(),"hidden":NSNull()]
        return l
    }
    override init(frame frameRect:NSRect) {
        super.init(frame:frameRect)
        wantsLayer=true
        layer?.cornerRadius=9
        layer?.cornerCurve = .continuous
        layer?.masksToBounds=true
        if let root=layer {
            for strip in edgeLayers { strip.isHidden=true; root.addSublayer(strip) }
        }
    }
    required init?(coder:NSCoder) {fatalError()}
    func updateBackground(_ color:NSColor,opacity:Double=1.0,padding:TerminalPadding = .standard) {
        let clamped=WindowSurface.clampOpacity(opacity)
        let cg=color.withAlphaComponent(CGFloat(clamped)).cgColor
        let paddingChanged = padding != currentPadding
        let opacityChanged = abs(clamped - currentOpacity) > 0.0005
        let colorChanged = fillColor != cg
        guard colorChanged || opacityChanged || paddingChanged else {return}
        fillColor=cg
        currentOpacity=clamped
        currentPadding=padding
        let translucent = clamped < 0.999
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if translucent {
            layer?.backgroundColor=nil
            for strip in edgeLayers {
                strip.backgroundColor=cg
                strip.isHidden=false
            }
        } else {
            layer?.backgroundColor=cg
            for strip in edgeLayers { strip.isHidden=true }
        }
        CATransaction.commit()
        if paddingChanged { fitTerminal() }
        else if translucent { layoutEdgeStrips() }
    }
    private func layoutEdgeStrips() {
        guard currentOpacity < 0.999,let console,console.terminal.superview === self else {return}
        let b=bounds
        let inner=console.terminal.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Bottom, Top, Left, Right strips framing `inner` with zero overlap over `inner`.
        edgeLayers[0].frame=CGRect(x:0,y:0,width:b.width,height:max(0,inner.minY))
        edgeLayers[1].frame=CGRect(x:0,y:inner.maxY,width:b.width,height:max(0,b.height-inner.maxY))
        edgeLayers[2].frame=CGRect(x:0,y:inner.minY,width:max(0,inner.minX),height:max(0,inner.height))
        edgeLayers[3].frame=CGRect(x:inner.maxX,y:inner.minY,width:max(0,b.width-inner.maxX),height:max(0,inner.height))
        CATransaction.commit()
    }
    // SwiftUI may propose a zero frame while switching panels. Keep the last real PTY size.
    func fitTerminal() {
        guard let console, console.terminal.superview === self,
              bounds.width > 150, bounds.height > 72 else {return}
        let inset=currentPadding.inset
        let inner=backingAlignedRect(bounds.insetBy(dx:inset.width,dy:inset.height),options:.alignAllEdgesNearest)
        if console.terminal.frame != inner { console.terminal.frame=inner }
        if currentOpacity < 0.999 { layoutEdgeStrips() }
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
    func route(_ event:NSEvent)->NSEvent? {
        guard let window,event.window === window,window.attachedSheet == nil,
              let c=console,c.surround === self,c.terminal.superview === self else {return event}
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
        guard window.firstResponder === c.terminal else {return event}
        c.inputRevision &+= 1
        c.acknowledge()
        let flags=event.modifierFlags.intersection([.shift,.command,.option,.control])
        // Always let Cmd+C copy an active terminal selection (including non-QWERTY layouts
        // or while an IME preedit overlay is visible).
        if flags == .command,
           (event.keyCode == 8 || event.charactersIgnoringModifiers?.lowercased() == "c"),
           c.terminal.selectionActive {
            if !event.isARepeat { _ = c.perform(.copy) }
            return nil
        }
        if c.terminal.hasMarkedText() {return event}
        let selected=c.frameSelected
        if selected {c.frameSelected=false}
        if event.keyCode==53 && (flags == .control || (selected && flags.isEmpty)) {
            if !event.isARepeat {back?()}
            return nil
        }
        if (event.keyCode==36 || event.keyCode==76) && c.sending && flags.isEmpty {
            NSSound.beep();return nil
        }
        // The first Ctrl-C clears the selection. Holding it must not interrupt the process.
        if event.isARepeat && event.keyCode==8 && flags == .control {return nil}
        if let action=TerminalKey.match(event.keyCode,flags,composing:false,selected:event.keyCode==8 && c.terminal.selectionActive) {
            if event.isARepeat {
                switch action {
                case .bytes,.newline,.altNewline:break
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
