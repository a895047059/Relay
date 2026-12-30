import AppKit
import SwiftTerm

enum TerminalClipboard {
    static let imageTypes:[NSPasteboard.PasteboardType]=[.png,.tiff,.init("public.jpeg"),.init("public.heic"),.init("com.compuserve.gif"),.init("org.webmproject.webp")]
    @MainActor static func read(_ board:NSPasteboard,preferImage:Bool)->PastePayload? {
        if board.types?.contains(.fileURL)==true,
           let urls=board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!urls.isEmpty {
            return .files(urls)
        }
        guard let type=board.availableType(from:imageTypes) else {return nil}
        if !preferImage,let text=board.string(forType:.string),!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return nil}
        guard let data=board.data(forType:type) else {return nil}
        return .image(data,png:type == .png)
    }
    static func joinNames(_ names:[String],language:RelayLanguage = LanguageSettings.shared.current)->String {
        switch language {
        case .simplified,.traditional,.japanese:
            return names.joined(separator:"、")
        default:
            return names.joined(separator:", ")
        }
    }
    // Only used with the explicit “upload local path” shortcut. Ordinary text
    // is never interpreted as permission to read a file from this Mac.
    static func localFiles(_ text:String)->[URL]? {
        guard text.utf8.count<16384 else {return nil}
        let lines=text.split(whereSeparator:{$0.isNewline})
        guard (1...50).contains(lines.count) else {return nil}
        var urls=[URL]()
        for line in lines {
            var path=String(line)
            if path.hasPrefix("'"),path.hasSuffix("'"),path.count>=2 {path=String(path.dropFirst().dropLast())}
            guard path.hasPrefix("/") || path.hasPrefix("~/") else {return nil}
            urls.append(URL(fileURLWithPath:(path as NSString).expandingTildeInPath))
        }
        return urls
    }
}

final class RelayTerminal:LocalProcessTerminalView {
    weak var owner:Console?
    var pressedMouseButtonsProvider: () -> Int = { NSEvent.pressedMouseButtons }
    private var lastCursorCell = (-1, -1)
    private var lastCursorHand = false
    private var lastCursorTime: TimeInterval = 0
    override func pointerCursor(at point:NSPoint,modifiers:NSEvent.ModifierFlags)->NSCursor {
        let normal=super.pointerCursor(at:point,modifiers:modifiers)
        let base=super.pointerCursor(modifiers:modifiers)
        guard visibleRect.contains(point),let owner,owner.localSelection==false,
              pressedMouseButtonsProvider()==0 else {
            lastCursorCell=(-1,-1);lastCursorHand=false;lastCursorTime=0
            return normal
        }
        // Suppress SwiftTerm's pointing hand (e.g. OSC 8 or Cmd-hover) for file paths
        // inside an LLM thinking/dim layer while keeping normal web URLs clickable.
        if normal === NSCursor.pointingHand {
            if let hit=relayFileHit(at:point,implicit:true),
               TerminalFilePath.isThinkingContext(row:hit.row,previousRows:hit.previousRows,isDimOrItalic:hit.isDimOrItalic),
               hit.link.flatMap({ TerminalFilePath.parse($0,explicit:hit.explicit) }) != nil ||
               TerminalFilePath.resolve((hit.link,hit.explicit,hit.row,hit.offset)) != nil {
                return base
            }
            return normal
        }
        guard modifiers.intersection([.shift,.option,.control,.command]).isEmpty else {
            lastCursorCell=(-1,-1);lastCursorHand=false;lastCursorTime=0
            return normal
        }
        // Avoid taking terminalLock on tiny mouse jitter during active typing.
        if Date().timeIntervalSince(owner.lastAction) < 0.25 {return normal}
        let now=ProcessInfo.processInfo.systemUptime
        let cell=(Int(point.x/6),Int(point.y/12))
        if cell == lastCursorCell && now - lastCursorTime < 0.35 {return lastCursorHand ? .pointingHand:normal}
        lastCursorCell=cell;lastCursorTime=now
        let hand = relayFileHit(at:point,implicit:false).flatMap { TerminalFilePath.resolve($0) } != nil
        lastCursorHand=hand
        return hand ? .pointingHand:normal
    }
    override func pointerShowsHand(overLink link:String,isExplicit:Bool)->Bool {
        if owner?.localSelection==false,TerminalFilePath.parse(link,explicit:isExplicit) != nil {return true}
        return super.pointerShowsHand(overLink:link,isExplicit:isExplicit)
    }
    private var fileClick:String?
    private var clickInThinkingContext = false
    override func mouseDown(with event:NSEvent) {
        fileClick=nil
        clickInThinkingContext=false
        if event.clickCount==1,owner?.localSelection==false {
            let point=convert(event.locationInWindow,from:nil)
            if let hit=relayFileHit(at:point) {
                clickInThinkingContext=TerminalFilePath.isThinkingContext(
                    row:hit.row,previousRows:hit.previousRows,isDimOrItalic:hit.isDimOrItalic)
                if !clickInThinkingContext,
                   event.modifierFlags.intersection([.command,.shift,.option,.control]).isEmpty {
                    fileClick=TerminalFilePath.resolve(hit)
                }
            }
        }
        super.mouseDown(with:event)
    }
    override func mouseDragged(with event:NSEvent) {
        fileClick=nil
        clickInThinkingContext=false
        super.mouseDragged(with:event)
    }
    override func mouseUp(with event:NSEvent) {
        super.mouseUp(with:event)
        defer {fileClick=nil;clickInThinkingContext=false}
        guard let path=fileClick,bounds.contains(convert(event.locationInWindow,from:nil)) else {return}
        owner?.openFiles(path)
    }
    override func requestOpenLink(source:TerminalView, request:TerminalLinkRequest) {
        fileClick=nil
        if let path=TerminalFilePath.parse(request.link,explicit:request.isExplicit) {
            guard !clickInThinkingContext else {return}
            owner?.openFiles(path)
        } else if let scheme=URL(string:request.link)?.scheme?.lowercased(),["http","https","mailto"].contains(scheme) {
            super.requestOpenLink(source:source,request:request)
        }
    }
    func copySelection(to board:NSPasteboard)->Bool {
        guard selectionActive,let text=getSelection(),!text.isEmpty else {return false}
        board.clearContents()
        return board.setString(text,forType:.string)
    }
    override func copy(_ sender:Any) {
        if copySelection(to:.general) {selectNone()}
        else {NSSound.beep()}
    }
    override func validateUserInterfaceItem(_ item:NSValidatedUserInterfaceItem)->Bool {
        if item.action == #selector(copy(_:)) {
            return selectionActive && !(getSelection()?.isEmpty ?? true)
        }
        return super.validateUserInterfaceItem(item)
    }
    override func menu(for event:NSEvent)->NSMenu? {
        let menu=NSMenu()
        let copyTitle=Self.standardEditMenuTitle(for:#selector(copy(_:)),fallback:"Copy")
        let pasteTitle=Self.standardEditMenuTitle(for:#selector(paste(_:)),fallback:"Paste")
        let selectAllTitle=Self.standardEditMenuTitle(for:#selector(selectAll(_:)),fallback:"Select All")
        let copyItem=NSMenuItem(title:copyTitle,action:#selector(copy(_:)),keyEquivalent:"")
        copyItem.target=self
        let pasteItem=NSMenuItem(title:pasteTitle,action:#selector(paste(_:)),keyEquivalent:"")
        pasteItem.target=self
        let selectAllItem=NSMenuItem(title:selectAllTitle,action:#selector(selectAll(_:)),keyEquivalent:"")
        selectAllItem.target=self
        menu.addItem(copyItem)
        menu.addItem(pasteItem)
        menu.addItem(.separator())
        menu.addItem(selectAllItem)
        return menu
    }
    private static func standardEditMenuTitle(for action:Selector,fallback:String)->String {
        guard let mainMenu=NSApp?.mainMenu else {return fallback}
        for top in mainMenu.items {
            if let item=top.submenu?.items.first(where:{ $0.action == action }),!item.title.isEmpty {
                return item.title
            }
        }
        return fallback
    }
    override func paste(_ sender:Any) {
        guard let owner,!owner.ended else {return}
        owner.recordAction()
        if !hasMarkedText(),owner.pasteAttachment(.general,preferImage:false) {return}
        super.paste(sender)
    }
    func pasteTextOnly() {super.paste(self)}
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        guard let owner,owner.connected,!owner.sending,!owner.ended,
              window?.attachedSheet == nil,
              sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.availableType(from:[.fileURL]+TerminalClipboard.imageTypes) != nil else {return []}
        return .copy
    }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        guard let owner,draggingEntered(sender) == .copy,!hasMarkedText() else {return false}
        owner.focus()
        owner.recordAction()
        return owner.pasteAttachment(sender.draggingPasteboard,preferImage:true)
    }
}

extension Console {
    func pasteAttachment(_ board:NSPasteboard,preferImage:Bool)->Bool {
        guard let payload=TerminalClipboard.read(board,preferImage:preferImage) else {return false}
        receive(payload)
        return true
    }
    func pasteLocalPath() {
        if pasteAttachment(.general,preferImage:true) {return}
        guard let urls=TerminalClipboard.localFiles(NSPasteboard.general.string(forType:.string) ?? "") else {
            info=tr("Copy full local file paths, one per line.");return
        }
        receive(.files(urls),confirm:true)
    }
    func receive(_ payload:PastePayload,confirm:Bool=false) {
        guard connected,!ended else {info=tr("Wait for the connection before pasting files.");return}
        guard !sending,terminal.window?.attachedSheet == nil else {NSSound.beep();return}
        if isLocal {insertLocal(payload);return}
        if case let .files(files)=payload,confirm || files.contains(where:{ $0.hasDirectoryPath || (try? $0.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) != false }) {
            guard let w=terminal.window else {return}
            let alert=NSAlert()
            alert.messageText=tr("Upload to “{0}”?", host.name)
            let summary=TerminalClipboard.joinNames(files.prefix(3).map(\.lastPathComponent))
            alert.informativeText=summary+(files.count>3 ? tr(" ({0} items total)", files.count):"")+tr(". Folders include hidden files.")
            alert.addButton(withTitle:tr("Cancel"))
            alert.addButton(withTitle:tr("Upload"))
            alert.beginSheetModal(for:w){ [weak self] response in
                guard response == .alertSecondButtonReturn,let self,!self.ended else {return}
                self.focus()
                self.transfer(payload,allowFolders:true)
            }
            return
        }
        transfer(payload)
    }
    private func transfer(_ payload:PastePayload,allowFolders:Bool=false) {
        guard !sending,!ended else {return}
        sending=true
        pendingPaths=nil
        info=""
        let progress=uploadMeter.begin()
        let generation=inputRevision
        let destination=host
        Task { [weak self] in
            do {
                let paths=try await TransferBatch.upload(payload,to:destination,allowFolders:allowFolders,progress:progress)
                guard let self,!ended else {return}
                uploadMeter.finish(success:true)
                sending=false
                pendingPaths=paths.joined(separator:" ")+" "
                if inputRevision==generation,terminal.window?.isKeyWindow==true,
                   terminal.window?.firstResponder===terminal,terminal.window?.attachedSheet==nil,
                   !frameSelected,!terminal.hasMarkedText() {
                    insertPaths()
                } else {info=tr("Uploaded. Waiting to insert paths.")}
            } catch {
                self?.uploadMeter.finish(success:false)
                self?.sending=false
                self?.info=(error as? RemoteFailure)?.message ?? tr("Upload failed. Check files and read permissions.")
            }
        }
    }
    func insertPaths() {
        guard let text=pendingPaths,!ended,!terminal.hasMarkedText() else {return}
        focus()
        pasteLiteral(text)
        pendingPaths=nil;info=""
    }
    func pasteLiteral(_ text:String) {
        let bracketed=terminal.terminalInputStateSnapshot()?.bracketedPasteMode == true
        terminal.send(txt:bracketed ? "\u{1b}[200~"+text+"\u{1b}[201~":text)
    }
}
