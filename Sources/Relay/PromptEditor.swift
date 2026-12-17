import AppKit
import Combine
import SwiftTerm

enum PromptMessage {
    static func packet(_ input:String, paths:[String]) -> String? {
        let normalized = input.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        let body = (paths + [normalized]).joined(separator:" ")
        guard !body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              body.unicodeScalars.allSatisfy({$0 == "\n" || $0 == "\t" || ($0.value >= 32 && !(127...159).contains($0.value))}) else {return nil}
        return "\u{1b}[200~" + body + "\u{1b}[201~\r"
    }
}

// The text system owns the draft, including composition, selection and undo.
// There is no binding from an individual edit to the console or SwiftUI.
final class PromptText:NSTextView {
    weak var box:PromptEditor?
    override func didChangeText() {
        super.didChangeText()
        box?.changed()
    }
    override func becomeFirstResponder() -> Bool {
        let ok=super.becomeFirstResponder()
        if ok {box?.highlight(true)}
        return ok
    }
    override func resignFirstResponder() -> Bool {
        let ok=super.resignFirstResponder()
        if ok {box?.highlight(false)}
        return ok
    }
    override func keyDown(with event:NSEvent) {
        let flags=event.modifierFlags.intersection([.command,.option,.control,.shift])
        if !hasMarkedText() {
            if event.keyCode==36 || event.keyCode==76 {
                if flags == .shift || flags == .option {insertNewlineIgnoringFieldEditor(nil)}
                else if !event.isARepeat && (flags.isEmpty || flags == .command) {box?.submit()}
                return
            }
            if flags == .control && event.keyCode==9 {pasteBoard(.general,preferImage:true);return}
            if flags == .control && event.keyCode==8 && selectedRange().length>0 {copy(nil);return}
            if event.keyCode==53 || (flags == .control && event.keyCode==8) ||
                (textStorage?.length==0 && flags.isEmpty && ["/","?","!","\u{f700}","\u{f701}","\t"].contains(event.characters ?? "")) {
                if !event.isARepeat {box?.native(event)}
                return
            }
        }
        super.keyDown(with:event)
    }
    override func paste(_ sender:Any?) {pasteBoard(.general,preferImage:false)}
    func pasteBoard(_ board:NSPasteboard,preferImage:Bool) {
        if let payload=TerminalClipboard.read(board,preferImage:preferImage) {
            box?.attach(payload)
        } else if let s=board.string(forType:.string) {insertText(s,replacementRange:selectedRange())}
    }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        if sender.draggingPasteboard.availableType(from:[.fileURL]+TerminalClipboard.imageTypes) != nil {return .copy}
        return super.draggingEntered(sender)
    }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        if let payload=TerminalClipboard.read(sender.draggingPasteboard,preferImage:true) {
            box?.attach(payload);return true
        }
        return super.performDragOperation(sender)
    }
}

final class PromptEditor:NSView {
    weak var owner:Console?
    let text=PromptText(frame:NSRect(x:0,y:0,width:300,height:20))
    let attachments=DraftFiles()
    private let surface=NSView(), scroll=NSScrollView()
    private let placeholder=NSTextField(labelWithString:tr("Type a message or paste files"))
    private let hint=NSTextField(labelWithString:tr("⇧↩ New line"))
    private let send=NSButton(),clip=NSButton()
    private let bar=CALayer(), percent=NSTextField(labelWithString:"")
    private var observation:AnyCancellable?
    private var accent=NSColor.controlAccentColor
    private var line:CGFloat=18
    private var band=NSRect.zero
    private var measured:CGFloat=0
    private var theme:TerminalTheme?
    private var focused=false
    private var lastEdit=Date.distantPast
    private var lastSend=Date.distantPast
    private let history=UndoManager()
    override var undoManager:UndoManager? {history}
    var editing:Bool {window?.firstResponder === text}
    var isEmpty:Bool {text.textStorage?.length==0 && attachments.paths.isEmpty}
    @objc private func refreshLanguage() {
        placeholder.stringValue=tr("Type a message or paste files")
        hint.stringValue=tr("⇧↩ New line")
        text.setAccessibilityLabel(tr("Codex message"))
        send.toolTip=tr("Send (Return)")
        clip.toolTip=tr("Add Attachment")
        send.setAccessibilityLabel(send.toolTip)
        clip.setAccessibilityLabel(clip.toolTip)
    }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        surface.wantsLayer=true
        surface.layer?.cornerRadius=10
        surface.layer?.cornerCurve = .continuous
        surface.layer?.borderWidth=1
        addSubview(surface)
        for item in [scroll,placeholder,hint,send,clip,attachments,percent] {surface.addSubview(item)}
        scroll.drawsBackground=false
        scroll.hasVerticalScroller=false
        scroll.automaticallyAdjustsContentInsets=false
        text.box=self
        text.drawsBackground=false
        text.isRichText=false
        text.allowsUndo=true
        text.layoutManager?.allowsNonContiguousLayout=true
        text.isAutomaticQuoteSubstitutionEnabled=false
        text.isAutomaticDashSubstitutionEnabled=false
        text.isAutomaticSpellingCorrectionEnabled=false
        text.isAutomaticTextReplacementEnabled=false
        text.isHorizontallyResizable=false
        text.isVerticallyResizable=true
        text.minSize = .zero
        text.maxSize = NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        text.autoresizingMask=[.width]
        text.textContainer?.widthTracksTextView=true
        text.textContainer?.lineFragmentPadding=0
        text.textContainerInset = .zero
        text.setAccessibilityLabel(tr("Codex message"))
        scroll.documentView=text
        text.registerForDraggedTypes(text.registeredDraggedTypes + [.fileURL]+TerminalClipboard.imageTypes)
        func configure(_ button:NSButton,_ icon:String,_ label:String,_ action:Selector) {
            button.isBordered=false
            button.title=""
            button.image=NSImage(systemSymbolName:icon,accessibilityDescription:label)
            button.imagePosition = .imageOnly
            button.target=self;button.action=action;button.toolTip=label
        }
        configure(send,"arrow.up",tr("Send (Return)"),#selector(submit))
        configure(clip,"paperclip",tr("Add Attachment"),#selector(choose))
        send.wantsLayer=true;send.layer?.cornerRadius=8
        NotificationCenter.default.addObserver(self,selector:#selector(refreshLanguage),name:LanguageSettings.changed,object:nil)
        hint.font = .systemFont(ofSize:11)
        percent.font = .monospacedDigitSystemFont(ofSize:10,weight:.medium)
        percent.isHidden=true
        surface.layer?.addSublayer(bar)
        bar.actions=["bounds":NSNull(),"position":NSNull(),"hidden":NSNull()]
        attachments.didChange={ [weak self] in self?.changed() }
        isHidden=true
    }
    required init?(coder:NSCoder) {fatalError()}
    func bind(_ c:Console) {
        guard owner !== c else {return}
        owner=c
        observation=c.uploadMeter.$percent.sink { [weak self] n in self?.progress(n) }
    }
    func place(_ rect:NSRect,theme next:TerminalTheme,size:CGFloat) {
        let fontChanged=text.font?.pointSize != size
        if fontChanged {
            let f=NSFont.systemFont(ofSize:size)
            text.font=f;placeholder.font=f
            line=ceil(text.layoutManager?.defaultLineHeight(for:f) ?? size+4)
        }
        if theme != next {
            theme=next
            let rgb=TerminalTheme.rgb
            appearance=NSAppearance(named:next.dark ? .darkAqua:.aqua)
            layer?.backgroundColor=rgb(next.bg).cgColor
            let fill=TerminalTheme.mix(next.bg,next.dark ? next.fg:0xffffff,next.dark ? 0.055:0.86)
            surface.layer?.backgroundColor=rgb(fill).cgColor
            accent=rgb(TerminalTheme.readable(next.cursor,on:fill,ratio:3.5))
            text.insertionPointColor=accent;text.textColor=rgb(next.fg)
            let quiet=rgb(TerminalTheme.readable(TerminalTheme.mix(fill,next.fg,0.54),on:fill,ratio:4.5))
            placeholder.textColor=quiet;hint.textColor=quiet;clip.contentTintColor=quiet
            send.contentTintColor=rgb(next.bg)
            bar.backgroundColor=accent.cgColor;percent.textColor=accent
            send.layer?.backgroundColor=nil
            highlight(focused)
            updateButton()
        }
        guard rect != band || fontChanged else {return}
        band=rect
        resize(force:true)
    }
    func highlight(_ value:Bool) {
        focused=value
        guard let theme else {return}
        surface.layer?.borderColor=(value ? accent.withAlphaComponent(0.68):TerminalTheme.rgb(theme.fg).withAlphaComponent(0.21)).cgColor
    }
    func changed() {
        if Date().timeIntervalSince(lastEdit)>1 {owner?.recordAction();lastEdit=Date()}
        updateButton()
        resize()
    }
    func updateButton() {
        let blank=isEmpty
        if send.isEnabled == blank || send.layer?.backgroundColor == nil {
            send.isEnabled = !blank
            send.layer?.backgroundColor=accent.withAlphaComponent(blank ? 0.38:1).cgColor
        }
        let hide=text.textStorage?.length != 0
        if placeholder.isHidden != hide {placeholder.isHidden=hide}
    }
    private func resize(force:Bool=false) {
        guard band.width>0 else {return}
        let trailing:CGFloat=band.width>430 ? 121:91
        let width=max(30,band.width-46-trailing)
        if force {
            scroll.frame.size=NSSize(width:width,height:line)
            text.setFrameSize(NSSize(width:width,height:max(line,text.frame.height)))
        }
        // Only ask TextKit for the first six lines. Once full, just scroll.
        var height=line
        if let layout=text.layoutManager,let container=text.textContainer,text.textStorage?.length != 0 {
            layout.ensureLayout(forBoundingRect:CGRect(x:0,y:0,width:width,height:line*6),in:container)
            height=min(line*6,max(line,ceil(max(layout.usedRect(for:container).maxY,layout.extraLineFragmentRect.maxY))))
        }
        let extra:CGFloat=attachments.paths.isEmpty ? 0:34
        let total=min(max(band.height,height+22)+extra,max(band.height,(superview?.bounds.height ?? 600)-band.minY-8))
        if !force && total==measured && attachments.isHidden == (extra==0) {return}
        measured=total
        frame=NSRect(x:band.minX,y:band.minY,width:band.width,height:total)
        surface.frame=bounds.insetBy(dx:0,dy:2)
        let h=surface.bounds.height
        let center=floor((band.height-4)*0.5)
        let visible=max(line,min(height,h-12-extra))
        scroll.frame=CGRect(x:44,y:floor((h-extra-visible)/2),width:width,height:visible)
        placeholder.frame=CGRect(x:42,y:floor((h-extra-line)/2),width:width,height:line)
        clip.frame=CGRect(x:9,y:center-14,width:28,height:28)
        send.frame=CGRect(x:band.width-41,y:center-14,width:28,height:28)
        hint.frame=CGRect(x:band.width-106,y:center-8,width:62,height:16)
        hint.isHidden=trailing<100
        attachments.isHidden=extra==0
        attachments.frame=CGRect(x:14,y:h-37,width:max(60,band.width-28),height:31)
        progress(owner?.uploadMeter.percent)
    }
    func progress(_ n:Int?) {
        percent.isHidden=n==nil;bar.isHidden=n==nil
        guard let n else {hint.isHidden=band.width<=430;return}
        percent.stringValue="\(n)%"
        let w=surface.bounds.width
        percent.frame=CGRect(x:w-88,y:floor((band.height-4)*0.5)-7,width:40,height:14)
        hint.isHidden=true
        bar.frame=CGRect(x:10,y:surface.bounds.height-2,width:max(0,w-20)*CGFloat(n)/100,height:2)
    }
    override func mouseDown(with event:NSEvent) {window?.makeFirstResponder(text)}
    override func hitTest(_ point:NSPoint)->NSView? {
        let hit=super.hitTest(point)
        if hit === placeholder || hit === hint || hit === surface {return self}
        return hit
    }
    func native(_ event:NSEvent) {
        guard let c=owner else {return}
        c.focus()
        if event.keyCode != 53 || isEmpty {
            if event.keyCode != 53 {isHidden=true;c.promptVisible=false}
            c.terminal.keyDown(with:event)
        }
    }
    @objc func choose() {
        guard let window,owner?.sending==false else {return}
        let panel=NSOpenPanel()
        panel.allowsMultipleSelection=true
        panel.beginSheetModal(for:window){ [weak self] response in
            if response == .OK {self?.attach(.files(panel.urls))}
        }
    }
    func attach(_ payload:PastePayload) {owner?.receive(payload,draft:attachments)}
    @objc func submit() {
        guard !text.hasMarkedText(),let c=owner,!c.sending,!isEmpty,
              Date().timeIntervalSince(lastSend)>0.25 else {return}
        guard !isHidden,window != nil,c.connected,!c.ended,c.surround === superview,
              c.terminal.relayPromptSample() != nil else {
            c.info=tr("Terminal unavailable. Your draft is saved.");return
        }
        guard let packet=PromptMessage.packet(text.string,paths:attachments.paths) else {
            c.info=tr("Check for blank text or hidden control characters.");return
        }
        if !c.info.isEmpty && c.pendingPaths==nil {c.info=""}
        lastSend=Date()
        c.terminal.send(txt:packet)
        c.recordAction()
        text.string="";history.removeAllActions()
        attachments.clear()
        changed()
        window?.makeFirstResponder(text)
    }
}
