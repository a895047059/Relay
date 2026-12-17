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
    override func pointerCursor(at point:NSPoint,modifiers:NSEvent.ModifierFlags)->NSCursor {
        let normal=super.pointerCursor(at:point,modifiers:modifiers)
        guard normal !== NSCursor.pointingHand,visibleRect.contains(point),owner?.localSelection==false,
              modifiers.intersection([.shift,.option,.control,.command]).isEmpty,NSEvent.pressedMouseButtons==0,
              let hit=relayFileHit(at:point,implicit:false),TerminalFilePath.resolve(hit) != nil else {return normal}
        return .pointingHand
    }
    override func pointerShowsHand(overLink link:String,isExplicit:Bool)->Bool {
        if owner?.localSelection==false,TerminalFilePath.parse(link,explicit:isExplicit) != nil {return true}
        return super.pointerShowsHand(overLink:link,isExplicit:isExplicit)
    }
    private var fileClick:String?
    override func mouseDown(with event:NSEvent) {
        fileClick=nil
        if event.clickCount==1,event.modifierFlags.intersection([.command,.shift,.option,.control]).isEmpty,
           owner?.localSelection==false,let hit=relayFileHit(at:convert(event.locationInWindow,from:nil)) {
            fileClick=TerminalFilePath.resolve(hit)
        }
        super.mouseDown(with:event)
    }
    override func mouseDragged(with event:NSEvent) {
        fileClick=nil
        super.mouseDragged(with:event)
    }
    override func mouseUp(with event:NSEvent) {
        super.mouseUp(with:event)
        defer {fileClick=nil}
        guard let path=fileClick,bounds.contains(convert(event.locationInWindow,from:nil)) else {return}
        owner?.openFiles(path)
    }
    override func requestOpenLink(source:TerminalView, request:TerminalLinkRequest) {
        fileClick=nil
        if let path=TerminalFilePath.parse(request.link,explicit:request.isExplicit) {owner?.openFiles(path)}
        else if let scheme=URL(string:request.link)?.scheme?.lowercased(),["http","https","mailto"].contains(scheme) {
            super.requestOpenLink(source:source,request:request)
        }
    }
    override func scrolled(source:TerminalView,position:Double) {
        super.scrolled(source:source,position:position)
        guard let owner,owner.editor != nil,owner.promptVisible || position==1 || position==0 else {return}
        owner.surround?.syncPrompt()
    }
    func copySelection(to board:NSPasteboard)->Bool {
        guard let text=getSelection(),!text.isEmpty else {return false}
        board.clearContents()
        return board.setString(text,forType:.string)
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
              sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.availableType(from:[.fileURL]+TerminalClipboard.imageTypes) != nil else {return []}
        return .copy
    }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        guard let owner,draggingEntered(sender) == .copy,!hasMarkedText() else {return false}
        if owner.promptVisible,let editor=owner.editor,let payload=TerminalClipboard.read(sender.draggingPasteboard,preferImage:true) {
            editor.attach(payload);return true
        }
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
            info="请复制本机文件的完整路径，每行一个。";return
        }
        receive(.files(urls),confirm:true)
    }
    func receive(_ payload:PastePayload,confirm:Bool=false,draft:DraftFiles?=nil) {
        guard connected,!ended else {info="连接就绪后再粘贴文件。";return}
        guard !sending else {NSSound.beep();return}
        if isLocal {insertLocal(payload,draft:draft);return}
        if case let .files(files)=payload,confirm || files.contains(where:{ $0.hasDirectoryPath || (try? $0.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) != false }) {
            guard let w=terminal.window else {return}
            let alert=NSAlert()
            alert.messageText="上传到「"+host.name+"」？"
            let summary=files.prefix(3).map(\.lastPathComponent).joined(separator:"、")
            alert.informativeText=summary+(files.count>3 ? " 等 \(files.count) 项":"")+"。文件夹将包含其中的隐藏文件。"
            alert.addButton(withTitle:"取消")
            alert.addButton(withTitle:"上传")
            alert.beginSheetModal(for:w){ [weak self] response in
                guard response == .alertSecondButtonReturn,let self,!self.ended else {return}
                if draft==nil {self.focus()}
                self.transfer(payload,allowFolders:true,draft:draft)
            }
            return
        }
        transfer(payload,draft:draft)
    }
    private func transfer(_ payload:PastePayload,allowFolders:Bool=false,draft:DraftFiles?=nil) {
        guard !sending,!ended else {return}
        sending=true
        if draft==nil {pendingPaths=nil}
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
                if let draft {draft.add(paths,payload:payload);return}
                pendingPaths=paths.joined(separator:" ")+" "
                if inputRevision==generation,terminal.window?.isKeyWindow==true,
                   terminal.window?.firstResponder===terminal,terminal.window?.attachedSheet==nil,
                   !frameSelected,!terminal.hasMarkedText() {
                    insertPaths()
                } else {info="上传完成，等待插入路径"}
            } catch {
                self?.uploadMeter.finish(success:false)
                self?.sending=false
                self?.info=(error as? RemoteFailure)?.message ?? "无法上传，请检查文件与读取权限。"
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
