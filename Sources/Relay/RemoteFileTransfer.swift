import Foundation
import ImageIO
import Darwin

struct RemoteEntry: Decodable, Identifiable {
    let name, kind: String
    let size, modified: Int64
    var id: String {name}
    var folder: Bool {kind=="folder"}
    var supported: Bool {folder || kind=="file"}
}

struct RemoteListing: Decodable {
    let path, after: String
    let fallback: Bool
    let entries: [RemoteEntry]
}

enum FileResult {
    case file(String), listing(RemoteListing), preview(RemotePreview), saved(URL), moved(URL,String)
}

private struct FileHeader: Decodable {
    var size:Int64?
    var zip:Bool?
    var name:String?
    var error:String?
    var path:String?
    var file:String?
    var version:String?
    var reuse:String?
}

final class RemoteFileTransfer: @unchecked Sendable {
    private let promised:URL?
    init(promised:URL?=nil) {self.promised=promised}
    private let process=Process(), lock=NSLock()
    private var cancelled=false
    private var lastRead=ProcessInfo.processInfo.systemUptime
    private var committed=false

    func cancel() {
        lock.withLock {
            guard !committed else {return}
            cancelled=true
            if process.isRunning {process.terminate()}
        }
    }
    private func timer() -> DispatchSourceTimer {
        let task=DispatchSource.makeTimerSource(queue:.global(qos:.utility))
        task.schedule(deadline:.now()+30,repeating:10)
        task.setEventHandler { [weak self] in
            guard let self else {return}
            self.lock.withLock {
                if self.process.isRunning, ProcessInfo.processInfo.systemUptime-self.lastRead>45 {
                    self.process.terminate()
                }
            }
        }
        task.resume()
        return task
    }

    static let maxZipBytes:Int64 = 1024*1024*1024 + 64*1024*1024
    static func safeName(_ name:String) -> Bool {
        !name.isEmpty && name.utf8.count<=240 && name != "." && name != ".." && !name.contains("/") && !name.contains(":") &&
        !name.unicodeScalars.contains { scalar in
            let v=scalar.value
            return CharacterSet.controlCharacters.contains(scalar) ||
                (0x202a...0x202e).contains(v) || (0x2066...0x2069).contains(v) ||
                v==0x200e || v==0x200f || v==0x061c
        }
    }
    static func resolvedDownloadName(headerName:String?,queryPath:String,isZip:Bool) -> String {
        let base=(headerName?.isEmpty == false ? headerName! : (queryPath as NSString).lastPathComponent)
        return base + (isZip ? ".zip" : "")
    }
    static func finish(_ file:URL, in directory:URL, name:String) throws -> URL {
        guard safeName(name) else {throw RemoteFailure(tr("This filename cannot be saved on this Mac."))}
        let ext=(name as NSString).pathExtension
        let base=(name as NSString).deletingPathExtension
        for i in 1...10000 {
            let n=i==1 ? name : base+" (\(i))"+(ext.isEmpty ? "":"."+ext)
            let url=directory.appendingPathComponent(n,isDirectory:false)
            if renamex_np(file.path,url.path,UInt32(RENAME_EXCL))==0 {return url}
            if errno != EEXIST {break}
        }
        throw RemoteFailure(tr("Could not save. Check the filename and download folder permissions."))
    }

    private func createOutput(_ destination:URL?) throws -> (URL,FileHandle) {
        let dir=try destination ?? FileManager.default.url(for:.downloadsDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let temp=dir.appendingPathComponent(".relay-"+UUID().uuidString+".part",isDirectory:false)
        let fd=open(temp.path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0o600)
        guard fd>=0 else {throw RemoteFailure(tr("Cannot write to the local download folder."))}
        return (temp,FileHandle(fileDescriptor:fd,closeOnDealloc:true))
    }
    private func commit(_ output:FileHandle,_ scratch:URL,name:String) throws -> FileResult {
        let stamp="0081;"+String(Int(Date().timeIntervalSince1970),radix:16)+";Relay;"+UUID().uuidString
        guard stamp.withCString({fsetxattr(output.fileDescriptor,"com.apple.quarantine",$0,stamp.utf8.count,0,0)})==0
            else {throw RemoteFailure(tr("Could not apply the system security flag to this download."))}
        try output.close()
        return try lock.withLock {
            guard !cancelled else {throw CancellationError()}
            let result:URL
            if let promised {
                guard promised.isFileURL,Self.safeName(promised.lastPathComponent),
                      promised.deletingLastPathComponent().path==scratch.deletingLastPathComponent().path,
                      renamex_np(scratch.path,promised.path,UInt32(RENAME_EXCL))==0 else {
                    throw RemoteFailure(tr("Cannot save here. Check write access and filename conflicts."))
                }
                result=promised
            } else {result=try Self.finish(scratch,in:scratch.deletingLastPathComponent(),name:name)}
            committed=true
            return .saved(result)
        }
    }
    private func savePreview(_ ref:PreviewReference,lease:PreviewLease,query:FileQuery,destination:URL?) throws -> FileResult {
        guard let dest=destination,ref.temporary,ref.url==lease.url,ref.valid(),dest.standardizedFileURL.path != PreviewCache.directory.path else {
            throw RemoteFailure(tr("Preview file changed. Reopen it."))
        }
        let name=(query.path as NSString).lastPathComponent
        guard Self.safeName(name) else {throw RemoteFailure(tr("This filename cannot be saved on this Mac."))}
        var src=stat(),dst=stat()
        guard fstat(lease.handle.fileDescriptor,&src)==0,stat(dest.path,&dst)==0 else {
            throw RemoteFailure(tr("Cannot access the download folder. Choose another location."))
        }
        if src.st_dev==dst.st_dev {
            return try lock.withLock {
                guard !cancelled else {throw CancellationError()}
                let result:URL
                if let promised {
                    guard promised.isFileURL,Self.safeName(promised.lastPathComponent),
                          promised.deletingLastPathComponent().path==dest.path,
                          renamex_np(lease.url.path,promised.path,UInt32(RENAME_EXCL))==0 else {
                        throw RemoteFailure(tr("Cannot save here. Check filename conflicts and folder permissions."))
                    }
                    result=promised
                } else {result=try Self.finish(lease.url,in:dest,name:name)}
                committed=true
                return .moved(result,ref.version)
            }
        }
        let (scratch,output)=try createOutput(dest)
        defer {try? output.close();try? FileManager.default.removeItem(at:scratch)}
        try lease.handle.seek(toOffset:0)
        var count:Int64=0
        while let chunk=try lease.handle.read(upToCount:262144),!chunk.isEmpty {
            if lock.withLock({cancelled}) {throw CancellationError()}
            try output.write(contentsOf:chunk);count+=Int64(chunk.count)
        }
        guard count==ref.size,ref.valid() else {throw RemoteFailure(tr("File changed. Preview it again."))}
        let result=try commit(output,scratch,name:name)
        try? FileManager.default.removeItem(at:lease.url)
        if case let .saved(url)=result {return .moved(url,ref.version)}
        return result
    }

    func run(_ query:FileQuery, host:Host, destination:URL?=nil,original:(PreviewReference,PreviewLease)?=nil,known:PreviewReference?=nil,
             progress:@escaping @Sendable (Int64,Int64?)->Void) async throws -> FileResult {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos:.utility).async {
                    continuation.resume(with:Result {
                        if let original {return try self.savePreview(original.0,lease:original.1,query:query,destination:destination)}
                        var request=query
                        let pin=known?.acquire()
                        if let known,pin != nil || (!known.temporary && known.valid()) {request.known=known.version}
                        return try self.read(request,host:host,destination:destination,known:known,pin:pin,progress:progress)
                    })
                }
            }
        } onCancel: {self.cancel()}
    }

    private func read(_ query:FileQuery,host:Host,destination:URL?,known:PreviewReference?,pin:PreviewLease?,progress:(Int64,Int64?)->Void) throws -> FileResult {
        let fm=FileManager.default, pipe=Pipe()
        let failed=RemoteFailure(tr("Read interrupted. Check SSH, remote Python 3 and file permissions."))
        process.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
        process.arguments=host.batchOptions + SSH.options + host.arguments + [try query.command()]
        var env=ProcessInfo.processInfo.environment
        LoginStore.configure(host,environment:&env,interactive:false)
        process.environment=env
        process.standardInput=FileHandle.nullDevice
        process.standardOutput=pipe
        process.standardError=FileHandle.nullDevice
        try lock.withLock {
            guard !cancelled else {throw CancellationError()}
            try process.run()
        }
        let watchdog=timer(), input=pipe.fileHandleForReading
        var scratch:URL?, output:FileHandle?
        defer {
            watchdog.cancel()
            try? input.close()
            if process.isRunning {process.terminate()}
            try? output?.close()
            if let scratch {try? fm.removeItem(at:scratch)}
        }
        var lease:PreviewLease?
        var ready=false
        defer {if !ready,let lease {try? fm.removeItem(at:lease.url)}}
        var head=Data(), header:FileHeader?, listing:RemoteListing?
        var downloadName:String?
        var total:Int64=0, nextUpdate=0.0
        while let chunk=try input.read(upToCount:262144),!chunk.isEmpty {
            let now=ProcessInfo.processInfo.systemUptime
            try lock.withLock {
                guard !cancelled else {throw CancellationError()}
                lastRead=now
            }
            var part=chunk[...]
            if header==nil {
                let split=part.firstIndex(of:10)
                head.append(part[..<(split ?? part.endIndex)])
                guard head.count<=1048576 else {throw failed}
                guard let split else {continue}
                part=part[(split+1)...]
                guard let h=try? JSONDecoder().decode(FileHeader.self,from:head) else {throw failed}
                if let error=h.error {
                    throw RemoteFailure(["missing":tr("File or folder not found."),"denied":tr("You do not have permission to read this item."),
                        "large":tr("File exceeds 32 MB. Download to view."),"cwd":tr("Current folder unavailable. Enter a full path."),
                        "unsupported":tr("Select a regular file or folder. Symbolic links are not followed.")][error] ?? failed.message)
                }
                header=h
                if let token=h.reuse {
                    guard ["preview","download"].contains(query.action),!token.isEmpty,token==query.known else {throw failed}
                } else if h.file != nil {
                    guard ["preview","inspect"].contains(query.action) else {throw failed}
                } else if h.path != nil {
                    guard let page=try? JSONDecoder().decode(RemoteListing.self,from:head),
                          page.path.hasPrefix("/"),page.entries.count<=200 else {throw failed}
                    listing=page
                } else {
                    guard ["download","preview","open"].contains(query.action), (h.size ?? -1)>=0 || (h.zip==true && query.action=="download") else {throw failed}
                    if query.action=="preview" {
                        guard let size=h.size,size<=33554432,h.version != nil else {throw failed}
                        lease=try PreviewCache.create(path:query.path)
                    } else {
                        let candidate=Self.resolvedDownloadName(headerName:h.name,queryPath:query.path,isZip:h.zip==true)
                        if promised==nil {
                            guard Self.safeName(candidate) else {throw RemoteFailure(tr("This filename cannot be saved on this Mac."))}
                        }
                        downloadName=candidate
                        (scratch,output)=try createOutput(destination)
                    }
                }
            }
            guard !part.isEmpty else {continue}
            total+=Int64(part.count)
            let cap=header?.size ?? (header?.zip==true ? Self.maxZipBytes : Int64.max)
            guard listing==nil,header?.file==nil,total <= cap else {throw failed}
            if let output {try output.write(contentsOf:part)}
            else if let lease,total<=33554432 {try lease.handle.write(contentsOf:part)}
            else {throw failed}
            if now>=nextUpdate {progress(total,header?.size);nextUpdate=now+0.12}
        }
        process.waitUntilExit()
        guard process.terminationStatus==0, let header,header.size==nil || header.size==total else {throw failed}
        if let path=header.file,path.hasPrefix("/") {return .file(path)}
        if let listing {return .listing(listing)}
        if let scratch,let output {
            let name=downloadName ?? Self.resolvedDownloadName(headerName:header.name,queryPath:query.path,isZip:header.zip==true)
            return try commit(output,scratch,name:name)
        }
        if header.reuse != nil,let known,known.valid() {
            if query.action=="download",let pin {
                return try savePreview(known,lease:pin,query:query,destination:destination)
            }
            return .preview(try RemotePreview.read(known,path:query.path,lease:pin))
        }
        guard let lease,let token=header.version else {throw failed}
        let stamp="0081;"+String(Int(Date().timeIntervalSince1970),radix:16)+";Relay;"+UUID().uuidString
        guard stamp.withCString({fsetxattr(lease.handle.fileDescriptor,"com.apple.quarantine",$0,stamp.utf8.count,0,0)})==0 else {throw failed}
        let ref=try PreviewReference(lease.url,temporary:true,version:token)
        guard ref.size==total,!lock.withLock({cancelled}) else {throw failed}
        let preview=try RemotePreview.read(ref,path:query.path,lease:lease)
        ready=true
        PreviewCache.trim()
        return .preview(preview)
    }
}
