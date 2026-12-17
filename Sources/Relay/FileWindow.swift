import SwiftUI

@MainActor final class FileWindow: NSObject, NSWindowDelegate {
    private var localizedTitle:String {tr("Files · ")+(model.localOnly ? tr("This Mac"):model.host.name)}
    @objc private func updateTitle() {window?.title=localizedTitle}
    let model: FileBrowser
    private(set) var window:NSWindow?
    init(host:Host,session:RemoteSession,store:UserDefaults = .standard,localOnly:Bool=false) {
        model=FileBrowser(host:host,session:session,store:store,localOnly:localOnly)
    }
    func show(_ path:String?,session:RemoteSession,cwd:String) {
        model.session=session;model.cwd=cwd
        if window==nil {
            let w=NSWindow(contentRect:NSRect(x:0,y:0,width:636,height:394),
                           styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
            w.title=localizedTitle
            w.subtitle=session.name
            w.isReleasedWhenClosed=false
            w.contentView=NSHostingView(rootView:RemoteFilesView(model:model))
            w.contentMinSize=NSSize(width:530,height:300)
            w.center();w.delegate=self
            window=w
            NotificationCenter.default.addObserver(self,selector:#selector(updateTitle),name:LanguageSettings.changed,object:nil)
            model.openWindow(w)
            if !model.localOnly {model.local.load(model.local.preferred ?? LocalFiles.downloads)}
        }
        window?.makeKeyAndOrderFront(nil)
        if model.localOnly {
            let base=URL(fileURLWithPath:cwd,isDirectory:true)
            if let path {
                let resolved=URL(fileURLWithPath:(path as NSString).expandingTildeInPath,isDirectory:false,relativeTo:base).standardizedFileURL
                model.openLocal(resolved)
            } else {
                if model.busy {model.cancel()}
                model.back();model.local.load(base)
            }
        } else if let path {model.open(path)}
        else if !model.busy {model.browse(".")}
    }
    func windowWillClose(_ notification:Notification) {
        NotificationCenter.default.removeObserver(self,name:LanguageSettings.changed,object:nil)
        window=nil;model.clearWindow()
    }
    func dismiss() {window?.close()}
}

@MainActor final class FileMeter: ObservableObject {
    @Published var sample:(Int64,Int64?)=(0,nil)
}

struct DownloadChoice {
    let path:String
    var folder:Bool
    var directory:URL
    let explicitDestination:Bool
    let browser:Bool
    let promised:URL?
    let completion:((Error?)->Void)?
    var filename:String {(path as NSString).lastPathComponent+(folder ? ".zip":"")}
}

@MainActor final class FileBrowser: ObservableObject {
    let host:Host
    let local:LocalFiles
    let localOnly:Bool
    weak var window:NSWindow?
    var session:RemoteSession
    var cwd=""
    @Published var listing:RemoteListing?
    @Published var address=""
    @Published var filter=""
    @Published var preview:RemotePreview?
    @Published var loadingPreview=false
    @Published var target=""
    private var references=[String:PreviewReference]()
    private func remember(_ ref:PreviewReference,for path:String) {
        if references.count>=64,let key=references.keys.first {references.removeValue(forKey:key)}
        references[path]=ref
    }
    func openLocal(_ url:URL) {
        guard !busy,pending==nil else {return}
        start(url.path,"local")
    }
    func openBrowser(_ url:URL) {
        guard let app=NSWorkspace.shared.urlForApplication(toOpen:URL(string:"https://example.org")!) else {return}
        NSWorkspace.shared.open([url],withApplicationAt:app,configuration:.init()) { [weak self] _,failure in
            if failure != nil {Task { @MainActor in self?.error=tr("Could not open the browser.") }}
        }
    }
    @Published var error=""
    @Published var saved:URL?
    @Published var busy=false
    @Published var downloading=false
    @Published var message=""
    @Published var canSave=false
    @Published var previousPages=[String]()
    @Published var pending:DownloadChoice?
    @Published var remoteRows=[TransferRow]()
    let meter=FileMeter()
    private var job:Task<Void,Never>?
    private var generation=UUID()
    private var activeFilter=""
    private var hidden=false
    init(host:Host,session:RemoteSession,store:UserDefaults = .standard,localOnly:Bool=false) {
        self.localOnly=localOnly;self.host=host;self.session=session;local=LocalFiles(store:store)
    }
    func openWindow(_ w:NSWindow) {
        window=w;hidden=false
    }
    func clearWindow() {
        hidden=true;NotificationCenter.default.removeObserver(self,name:LanguageSettings.changed,object:nil)
        window=nil
        reject()
        if !downloading {cancel()}
        listing=nil;preview=nil;previousPages=[];filter="";address="";remoteRows=[]
        local.clear()
    }
    func cancel() {
        generation=UUID()
        job?.cancel();job=nil;busy=false;downloading=false;loadingPreview=false
        message=tr("Canceled")
    }
    func browse(_ path:String,query:String="",pages:[String]=[]) {
        guard !downloading,pending==nil else {return}
        filter=query
        start(path,"browse",query:query,pages:pages)
    }
    func open(_ path:String,download:Bool=false,browser:Bool=false) {
        guard !downloading,pending==nil else {NSSound.beep();return}
        if download {
            ask(path,folder:listing?.path==path || remoteRows.contains{$0.path==path && $0.folder},browser:browser)
        } else {start(path,"preview")}
    }
    func ask(_ path:String,folder:Bool=false,directory:URL?=nil,browser:Bool=false,
             promised:URL?=nil,completion:((Error?)->Void)?=nil) {
        guard pending==nil,!busy,!hidden else {completion?(CocoaError(.userCancelled));return}
        window?.makeKeyAndOrderFront(nil)
        pending=DownloadChoice(path:path,folder:folder,directory:directory ?? local.preferred ?? LocalFiles.downloads,
                               explicitDestination:directory != nil,browser:browser,promised:promised,completion:completion)
    }
    func confirm() {
        guard let choice=pending else {return}
        pending=nil
        if !choice.explicitDestination {local.remember(choice.directory)}
        start(choice.path,"download",choice:choice)
    }
    func reject() {
        guard let choice=pending else {return}
        pending=nil;choice.completion?(CocoaError(.userCancelled))
        if window != nil,!hidden,listing==nil,preview==nil,choice.path.hasPrefix("/") {
            browse((choice.path as NSString).deletingLastPathComponent)
        }
    }
    func back() {
        if busy {return}
        if localOnly || listing != nil {
            preview=nil;target="";canSave=false;error="";message="";saved=nil
            address=listing?.path ?? ""
        } else {
            let parent=(target as NSString).deletingLastPathComponent
            browse(parent.isEmpty ? ".":parent)
        }
    }
    private func progress(_ id:UUID)->@Sendable (Int64,Int64?)->Void {
        { [weak self] done,total in
            Task { @MainActor in
                guard let self,self.generation==id,self.busy else {return}
                self.meter.sample=(done,total)
            }
        }
    }
    private func start(_ path:String,_ action:String,query:String="",pages:[String]=[],choice:DownloadChoice?=nil) {
        guard !localOnly || action=="local" else {return}
        job?.cancel()
        hidden=false
        let id=UUID()
        generation=id;busy=true;error="";saved=nil;canSave=false
        downloading=action=="download"
        loadingPreview=action=="preview" || action=="local"
        let original: (PreviewReference,PreviewLease)? = downloading && path==target ? preview.flatMap { current in
            current.lease.map{(current.reference,$0)}
        }:nil
        let known=action=="preview" || (downloading && references[path]?.temporary==true && original==nil) ? references[path]:nil
        if original==nil {preview=nil}
        target=path
        let label=(path as NSString).lastPathComponent
        message=action=="browse" ? tr("Reading folder…"):(downloading ? tr("Downloading "):tr("Reading "))+label
        if original != nil {message=tr("Saving to this Mac…")}
        meter.sample=(0,nil)
        let request=FileQuery(session,cwd:cwd,path:path,action:action,filter:query,after:pages.last ?? "")
        job=Task { [self] in
            var failure:Error?=CocoaError(.userCancelled)
            defer {
                if generation==id {busy=false;downloading=false;loadingPreview=false;job=nil}
                choice?.completion?(failure)
            }
            do {
                let result:FileResult
                if action=="local" {
                    result=try await Task.detached(priority:.userInitiated) {
                        let url=URL(fileURLWithPath:path,isDirectory:false)
                        if (try url.resourceValues(forKeys:[.isDirectoryKey])).isDirectory==true {return FileResult.file(path)}
                        let ref=try PreviewReference(url)
                        return FileResult.preview(try RemotePreview.read(ref,path:path))
                    }.value
                } else {
                    result=try await RemoteFileTransfer(promised:choice?.promised).run(request,host:host,destination:choice?.directory,
                                                                    original:original,known:known,progress:progress(id))
                }
                guard generation==id else {return}
                switch result {
                case let .file(absolute):
                    busy=false;message=""
                    if action=="local" {local.load(URL(fileURLWithPath:absolute,isDirectory:true))}
                    else {ask(absolute)}
                case let .listing(page):
                    if hidden {return}
                    display(page);previousPages=pages;target="";preview=nil
                    activeFilter=query;filter=query
                    message=page.fallback ? tr("Session folder unavailable. Opened the home folder."):""
                case let .preview(content):
                    preview=content
                    if localOnly,local.directory.path != content.reference.url.deletingLastPathComponent().path {
                        local.load(content.reference.url.deletingLastPathComponent())
                    }
                    if action=="preview" {
                        remember(content.reference,for:path)
                        if !content.reference.temporary {saved=content.reference.url}
                    }
                    message=content.description
                case let .saved(url),let .moved(url,_):
                    failure=nil
                    saved=url;message=tr("Saved")
                    if case let .moved(_,version)=result {
                        let ref=try await Task.detached(priority:.utility) {
                            try PreviewReference(url,version:version)
                        }.value
                        guard generation==id else {return}
                        remember(ref,for:path)
                        preview?.reference=ref;preview?.lease=nil
                    }
                    if !hidden,url.deletingLastPathComponent().path==local.directory.path {local.load(query:local.filter)}
                    if !hidden,listing==nil,preview==nil,path.hasPrefix("/") {
                        let parent=(path as NSString).deletingLastPathComponent
                        try? await refreshDirectory(parent,id:id)
                    }
                    if choice?.browser==true,RemotePreview.html(url.path),let app=NSWorkspace.shared.urlForApplication(toOpen:URL(string:"https://example.org")!) {
                        try await NSWorkspace.shared.open([url],withApplicationAt:app,configuration:.init())
                    }
                }
            } catch {
                guard generation==id else {return}
                failure=error
                if action=="local" {
                    message=""
                    let url=URL(fileURLWithPath:path,isDirectory:false)
                    if localOnly {local.load(url.deletingLastPathComponent())}
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    return
                }
                self.error=(error as? RemoteFailure)?.message ?? (saved==nil ? tr("Transfer failed. Check your network and disk space."):tr("Downloaded, but the browser could not open."))
                canSave=action=="preview";message=""
            }
        }
    }
    private func refreshDirectory(_ directory:String,id:UUID) async throws {
        let q=FileQuery(session,path:directory,filter:listing==nil ? "":activeFilter,after:previousPages.last ?? "")
        let response=try await RemoteFileTransfer().run(q,host:host,progress:{_,_ in})
        guard case let .listing(page)=response,generation==id,!hidden else {return}
        display(page)
    }
    private func display(_ page:RemoteListing) {
        listing=page;address=page.path
        remoteRows=page.entries.map{TransferRow(path:(page.path=="/" ? "":page.path)+"/"+$0.name,entry:$0)}
    }
    func upload(_ urls:[URL],to directory:String) {
        guard !busy,pending==nil,!urls.isEmpty,let listing else {return}
        guard directory==listing.path || remoteRows.contains(where:{$0.folder && $0.enabled && $0.path==directory}) else {return}
        let id=UUID()
        generation=id;busy=true;downloading=true;error="";saved=nil;canSave=false
        meter.sample=(0,nil)
        message=tr("Uploading ")+(urls.count==1 ? urls[0].lastPathComponent:tr("{0} items", urls.count))
        let update=progress(id)
        job=Task { [self] in
            do {
                let uploaded=try await DirectoryUpload().upload(urls,to:directory,host:host) {update($0,$1)}
                guard generation==id else {return}
                let result=tr("Uploaded ")+(uploaded.count==1 ? uploaded[0]:tr("{0} items", uploaded.count))
                if !hidden,directory==listing.path {
                    try? await refreshDirectory(directory,id:id)
                }
                if generation==id {message=result}
            } catch {
                guard generation==id else {return}
                self.error=(error as? RemoteFailure)?.message ?? tr("Upload failed. Check read access to the file and write access to the destination.")
            }
            if generation==id {busy=false;downloading=false;loadingPreview=false;job=nil}
        }
    }
    func page(_ next:Bool) {
        guard let listing else {return}
        browse(listing.path,query:activeFilter,pages:next ? previousPages+[listing.after] : Array(previousPages.dropLast()))
    }
    func enter() {
        let p=address.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !p.isEmpty else {return}
        if p=="~" || p.hasPrefix("/") || p.hasPrefix("~/") {open(p)}
        else {open((listing?.path ?? ".")+"/"+p)}
    }
}
