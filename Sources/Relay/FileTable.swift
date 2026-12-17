import SwiftUI
import UniformTypeIdentifiers

@MainActor final class RemotePromise:NSObject,NSFilePromiseProviderDelegate {
    weak var model:FileBrowser?
    let item:TransferRow
    init(_ item:TransferRow,_ model:FileBrowser) {self.item=item;self.model=model}
    func provider()->NSFilePromiseProvider {
        let type=UTType(filenameExtension:item.folder ? "zip":(item.name as NSString).pathExtension) ?? .data
        let p=NSFilePromiseProvider(fileType:(type.conforms(to:.data) ? type:UTType.data).identifier,delegate:self)
        p.userInfo=self
        return p
    }
    func filePromiseProvider(_ filePromiseProvider:NSFilePromiseProvider,fileNameForType fileType:String)->String {
        item.name+(item.folder ? ".zip":"")
    }
    nonisolated func filePromiseProvider(_ filePromiseProvider:NSFilePromiseProvider,writePromiseTo url:URL,
                                         completionHandler:@escaping (Error?)->Void) {
        Task { @MainActor [self] in
            guard let model,url.isFileURL else {completionHandler(CocoaError(.userCancelled));return}
            NSApp.activate(ignoringOtherApps:true)
            model.ask(item.path,folder:item.folder,directory:url.deletingLastPathComponent(),promised:url,completion:completionHandler)
        }
    }
}

struct FileTable:NSViewRepresentable {
    let model:FileBrowser
    let remote:Bool
    let rows:[TransferRow]
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView()
        scroll.drawsBackground=false
        scroll.hasVerticalScroller=true
        scroll.autohidesScrollers=true
        scroll.documentView=TransferTable(model,remote:remote)
        return scroll
    }
    func updateNSView(_ view:NSScrollView,context:Context) {
        (view.documentView as? TransferTable)?.display(rows)
    }
}

private final class TransferCell:NSTableCellView {
    let icon=NSImageView(),action=NSImageView()
    let title=NSTextField(labelWithString:""),size=NSTextField(labelWithString:"")
    override init(frame:NSRect) {
        super.init(frame:frame)
        for v in [icon,action,title,size] {addSubview(v)}
        title.font = .systemFont(ofSize:12)
        title.lineBreakMode = .byTruncatingMiddle
        size.font = .systemFont(ofSize:10)
        size.textColor = .secondaryLabelColor
        size.alignment = .right
        action.contentTintColor = .controlAccentColor
        textField=title;imageView=icon
    }
    required init?(coder:NSCoder) {fatalError()}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    override func layout() {
        super.layout()
        let x=bounds.width-33,w=size.stringValue.isEmpty ? 0:min(69,size.intrinsicContentSize.width+3)
        icon.frame=NSRect(x:10,y:6,width:17,height:17)
        title.frame=NSRect(x:32,y:6,width:max(0,x-w-34),height:17)
        size.frame=NSRect(x:x-w,y:7,width:w,height:15)
        action.frame=NSRect(x:x+6,y:7,width:15,height:15)
    }
    func configure(_ r:TransferRow,remote:Bool) {
        title.stringValue=r.name
        let symbol = !r.enabled ? "link":r.folder ? "folder.fill":RemotePreview.image(r.name) ? "photo":RemotePreview.html(r.name) ? "globe":"doc"
        icon.image=NSImage(systemSymbolName:symbol,accessibilityDescription:r.folder ? tr("Folder"):tr("File"))
        icon.contentTintColor=r.folder ? .systemBlue:.secondaryLabelColor
        action.image=NSImage(systemSymbolName:remote ? "arrow.down.to.line":"arrow.up.to.line",accessibilityDescription:remote ? tr("Download"):tr("Upload"))
        action.isHidden = !r.enabled
        size.stringValue=r.folder || !r.enabled ? "":ByteCountFormatter.string(fromByteCount:r.size,countStyle:.file)
        alphaValue=r.enabled ? 1:0.48
        toolTip=r.name+" · "+(!r.enabled ? tr("Links and special files cannot be transferred"):remote ? (r.folder ? tr("Download as ZIP"):tr("Download to Mac")):tr("Upload to the folder on the right"))
        needsLayout=true
    }
}

final class TransferTable:NSTableView,NSTableViewDataSource,NSTableViewDelegate {
    private weak var model:FileBrowser?
    let remote:Bool
    private var rows=[TransferRow]()
    private var outbound:TransferRow?
    private var area:NSTrackingArea?
    private var hover = -1
    init(_ model:FileBrowser,remote:Bool) {
        self.model=model;self.remote=remote
        super.init(frame:NSRect(x:0,y:0,width:230,height:190))
        headerView=nil;style = .plain;rowHeight=29;intercellSpacing = .zero
        backgroundColor = .clear;autoresizingMask=[.width,.height]
        let column=NSTableColumn(identifier:.init("file"))
        column.resizingMask = .autoresizingMask
        addTableColumn(column);columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        delegate=self;dataSource=self;target=self;action=#selector(activateRow)
        setDraggingSourceOperationMask(.copy,forLocal:true)
        setDraggingSourceOperationMask(.copy,forLocal:false)
        registerForDraggedTypes(remote ? [.fileURL]:NSFilePromiseReceiver.readableDraggedTypes.map{NSPasteboard.PasteboardType($0)})
        setAccessibilityLabel(remote ? tr("Remote Files"):tr("Local Files"))
    }
    required init?(coder:NSCoder) {fatalError()}
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area {removeTrackingArea(area)}
        let tracking=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited,.cursorUpdate],owner:self)
        area=tracking;addTrackingArea(tracking)
    }
    private func highlight(_ row:Int) {
        if hover==row {return}
        if rows.indices.contains(hover) {rowView(atRow:hover,makeIfNecessary:false)?.backgroundColor = .clear}
        hover=row
        if row>=0 {rowView(atRow:row,makeIfNecessary:false)?.backgroundColor=NSColor.controlAccentColor.withAlphaComponent(0.10)}
    }
    override func mouseMoved(with event:NSEvent) {
        let r=row(at:convert(event.locationInWindow,from:nil))
        let active=rows.indices.contains(r) && rows[r].enabled
        highlight(active ? r:-1)
        (active ? NSCursor.pointingHand:NSCursor.arrow).set()
    }
    override func cursorUpdate(with event:NSEvent) {mouseMoved(with:event)}
    override func mouseExited(with event:NSEvent) {highlight(-1);NSCursor.arrow.set()}
    func display(_ items:[TransferRow]) {
        guard items != rows else {return}
        highlight(-1);deselectAll(nil);rows=items;reloadData();scroll(.zero)
    }
    func numberOfRows(in tableView:NSTableView)->Int {rows.count}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
        let id=NSUserInterfaceItemIdentifier("item")
        let cell=makeView(withIdentifier:id,owner:self) as? TransferCell ?? TransferCell(frame:.zero)
        cell.identifier=id;cell.configure(rows[row],remote:remote)
        if model?.localOnly==true {
            cell.action.isHidden=true
            cell.toolTip=rows[row].name
        }
        return cell
    }
    func tableView(_ tableView:NSTableView,shouldSelectRow row:Int)->Bool {rows[row].enabled}
    @objc private func activateRow() {
        guard let model,!model.busy,model.pending==nil,rows.indices.contains(clickedRow) else {return}
        let r=rows[clickedRow]
        guard r.enabled else {return}
        let button=convert(window?.mouseLocationOutsideOfEventStream ?? .zero,from:nil).x>=bounds.width-33
        if remote {
            if button {model.ask(r.path,folder:r.folder)}
            else if r.folder {model.browse(r.path)}
            else {model.open(r.path)}
        } else if !model.local.loading {
            let url=URL(fileURLWithPath:r.path,isDirectory:r.folder)
            if button && !model.localOnly {
                if let path=model.listing?.path {model.upload([url],to:path)}
                else {model.browse(".")}
            }
            else if r.folder {model.local.load(url)}
            else {model.openLocal(url)}
        }
    }
    func tableView(_ tableView:NSTableView,pasteboardWriterForRow row:Int)->NSPasteboardWriting? {
        guard let model,!model.busy,model.pending==nil,rows.indices.contains(row),rows[row].enabled else {return nil}
        let r=rows[row]
        outbound=r
        if remote {
            guard RemoteFileTransfer.safeName(r.name) else {outbound=nil;return nil}
            return RemotePromise(r,model).provider()
        }
        return URL(fileURLWithPath:r.path,isDirectory:r.folder) as NSURL
    }
    func tableView(_ tableView:NSTableView,draggingSession session:NSDraggingSession,endedAt screenPoint:NSPoint,operation:NSDragOperation) {
        outbound=nil;highlight(-1)
    }
    private func folder(at index:Int)->String? {
        guard let model else {return nil}
        if rows.indices.contains(index),rows[index].enabled,rows[index].folder {return rows[index].path}
        return remote ? model.listing?.path:model.local.directory.path
    }
    private func permits(_ source:TransferTable?)->Bool {
        guard let model,!model.busy,model.pending==nil,model.listing != nil else {return false}
        if let source {return source.model===model && source.remote != remote && source.outbound != nil}
        return remote
    }
    func tableView(_ tableView:NSTableView,validateDrop info:NSDraggingInfo,proposedRow row:Int,
                   proposedDropOperation dropOperation:NSTableView.DropOperation)->NSDragOperation {
        guard let model,permits(info.draggingSource as? TransferTable),remote || !model.local.loading else {return []}
        let i=self.row(at:convert(info.draggingLocation,from:nil))
        setDropRow(rows.indices.contains(i) && rows[i].enabled && rows[i].folder ? i:-1,dropOperation:.on)
        return .copy
    }
    func tableView(_ tableView:NSTableView,acceptDrop info:NSDraggingInfo,row:Int,dropOperation:NSTableView.DropOperation)->Bool {
        accept(info.draggingPasteboard,from:info.draggingSource as? TransferTable,row:row)
    }
    func accept(_ board:NSPasteboard,from source:TransferTable?,row:Int)->Bool {
        guard let model,permits(source),let directory=folder(at:row) else {return false}
        if remote {
            guard let urls=board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL],!urls.isEmpty else {return false}
            model.upload(urls,to:directory)
        } else {
            guard let r=source?.outbound,!model.local.loading else {return false}
            model.ask(r.path,folder:r.folder,directory:URL(fileURLWithPath:directory,isDirectory:true))
        }
        return true
    }
}
