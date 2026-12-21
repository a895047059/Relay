import Foundation
import Darwin

/// A shared lock pins the preview during transfer and display, including across app launches.
final class PreviewLease:Sendable {
    let url:URL
    let handle:FileHandle
    init(_ url:URL,create:Bool) throws {
        self.url=url
        let fd=Darwin.open(url.path,(create ? O_CREAT|O_EXCL|O_RDWR : O_RDONLY)|O_SHLOCK|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else {throw RemoteFailure(tr("Cannot read the preview cache. Reopen the file."))}
        handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
}

enum PreviewCache {
    static let directory=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("dev.lyq.relay.ssh/Previews",isDirectory:true)
    static let lifetime:TimeInterval=6*3600
    static let limit:Int64=512*1024*1024
    private static let worker=DispatchQueue(label:"relay.preview.cleanup",qos:.utility)
    private static let timer:DispatchSourceTimer = {
        let t=DispatchSource.makeTimerSource(queue:worker)
        t.setEventHandler {clean()}
        t.schedule(deadline:.now(),repeating:1800,leeway:.seconds(60))
        t.resume()
        return t
    }()
    static func start() {_ = timer}
    static func trim() {worker.async {clean()}}
    static func create(path:String,root:URL=directory) throws -> PreviewLease {
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let ext=(path as NSString).pathExtension.lowercased()
        let suffix=ext.count<=12 && ext.allSatisfy{$0.isASCII && ($0.isNumber || $0.isLetter)} && !ext.isEmpty ? "."+ext:".dat"
        return try PreviewLease(root.appendingPathComponent(UUID().uuidString+suffix,isDirectory:false),create:true)
    }
    static func clean(root:URL=directory,now:Date=Date(),budget:Int64=limit) {
        let fm=FileManager.default
        guard let files=try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) else {return}
        var entries=[(URL,Int64,TimeInterval)]()
        for url in files where UUID(uuidString:url.deletingPathExtension().lastPathComponent) != nil {
            var s=stat()
            guard lstat(url.path,&s)==0,s.st_mode & S_IFMT == S_IFREG else {continue}
            entries.append((url,s.st_size,Double(s.st_mtimespec.tv_sec)))
        }
        var remaining=budget
        for (url,size,time) in entries.sorted(by:{$0.2>$1.2}) {
            if budget>0 && now.timeIntervalSince1970-time<lifetime && size<=remaining {remaining-=size;continue}
            let fd=Darwin.open(url.path,O_RDONLY|O_NONBLOCK|O_EXLOCK|O_NOFOLLOW|O_CLOEXEC)
            guard fd>=0 else {continue}
            defer {close(fd)}
            var current=stat(),locked=stat()
            guard fstat(fd,&locked)==0,lstat(url.path,&current)==0,current.st_ino==locked.st_ino,
                  current.st_mode & S_IFMT==S_IFREG else {continue}
            _=unlink(url.path)
        }
    }
}

struct PreviewReference {
    let url:URL
    let temporary:Bool
    let version:String
    let size:Int64
    private let inode:ino_t
    private let seconds:Int
    private let nanos:Int
    init(_ url:URL,temporary:Bool=false,version:String="") throws {
        var s=stat()
        guard url.isFileURL,lstat(url.path,&s)==0,s.st_mode & S_IFMT==S_IFREG else {
            throw RemoteFailure(tr("File moved or unavailable."))
        }
        self.url=url;self.temporary=temporary;self.version=version
        inode=s.st_ino;size=s.st_size;seconds=s.st_mtimespec.tv_sec;nanos=s.st_mtimespec.tv_nsec
    }
    func valid()->Bool {
        guard let latest=try? PreviewReference(url) else {return false}
        return latest.inode==inode && latest.seconds==seconds && latest.nanos==nanos && latest.size==size
    }
    func acquire()->PreviewLease? {
        guard temporary,Date().timeIntervalSince1970-Double(seconds)<PreviewCache.lifetime,valid() else {return nil}
        return try? PreviewLease(url,create:false)
    }
}
