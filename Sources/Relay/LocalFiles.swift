import AppKit

struct TransferRow:Identifiable,Equatable {
    var id:String {path}
    let path:String
    let name:String
    let folder:Bool
    let enabled:Bool
    let size:Int64
    init(path:String,entry:RemoteEntry) {
        self.path=path;name=entry.name;folder=entry.folder;enabled=entry.supported && RemoteFileTransfer.safeName(entry.name);size=entry.size
    }
    init(url:URL) {
        let values=try? url.resourceValues(forKeys:[.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        path=url.path;name=url.lastPathComponent
        folder=values?.isDirectory==true
        enabled=values?.isSymbolicLink==false && (folder || values?.isRegularFile==true)
        size=Int64(values?.fileSize ?? 0)
    }
}

@MainActor final class LocalFiles:ObservableObject {
    @Published var directory:URL
    @Published var rows=[TransferRow]()
    @Published var filter=""
    @Published var error=""
    @Published var loading=false
    @Published var more=false
    @Published var page=0
    private var revision=UUID()
    private var work:Task<[URL],Error>?
    private var urls=[URL]()
    private let store:UserDefaults
    static let key="fileWindow.downloadDirectory"
    static var downloads:URL {FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask)[0]}
    var preferred:URL? {store.url(forKey:Self.key)}
    init(store:UserDefaults) {
        self.store=store
        directory=store.url(forKey:Self.key) ?? Self.downloads
    }
    func remember(_ url:URL) {store.set(url,forKey:Self.key)}
    func clear() {
        revision=UUID();work?.cancel();work=nil;rows=[];urls=[];loading=false
    }
    func load(_ url:URL?=nil,query:String="") {
        let id=UUID(), dest=url ?? directory
        revision=id;loading=true;error="";filter=query
        work?.cancel()
        let job=Task.detached(priority:.utility) { () throws -> [URL] in
            let contents=try FileManager.default.contentsOfDirectory(at:dest,includingPropertiesForKeys:[.isDirectoryKey],options:.skipsHiddenFiles)
            try Task.checkCancellation()
            let names=contents.filter {query.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(query)}
            return names.map {($0,$0.lastPathComponent)}.sorted {
                if $0.0.hasDirectoryPath != $1.0.hasDirectoryPath {return $0.0.hasDirectoryPath}
                return $0.1.localizedStandardCompare($1.1) == .orderedAscending
            }.map{$0.0}
        }
        work=job
        Task {
            let value=await job.result
            guard revision==id else {return}
            work=nil
            switch value {
            case .success(let files):
                urls=files;directory=dest;show(0)
            case .failure:
                rows=[];urls=[];more=false;page=0;loading=false;error=tr("Cannot read this folder. Choose another location.")
            }
        }
    }
    func show(_ number:Int) {
        let id=UUID();revision=id;loading=true
        let chunk=Array(urls.dropFirst(number*200).prefix(200))
        Task {
            let items=await Task.detached(priority:.utility) {chunk.map(TransferRow.init(url:))}.value
            guard revision==id else {return}
            rows=items;page=number;more=urls.count>(number+1)*200;loading=false
        }
    }
    func choose(start:URL,save:Bool=false,selected:@escaping (URL)->Void) {
        let p=NSOpenPanel()
        p.canChooseFiles=false;p.canChooseDirectories=true;p.canCreateDirectories=true
        p.allowsMultipleSelection=false;p.directoryURL=start
        p.prompt=save ? tr("Set as Default Folder"):tr("Open")
        p.begin { result in
            if result == .OK,let url=p.url {
                if save {self.remember(url)}
                selected(url)
            }
        }
    }
}
