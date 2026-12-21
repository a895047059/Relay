import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PastePayload {
    case files([URL])
    case image(Data, png:Bool)

    var count:Int { if case let .files(files)=self {return files.count};return 1 }
}

enum TransferBatch {
    static let limit:Int64=100*1024*1024
    static func name(_ input:String)->String {
        let allowed=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"._-"))
        var s=""
        for u in input.unicodeScalars {
            let ch=allowed.contains(u) ? String(u):"_"
            if s.utf8.count+ch.utf8.count>180 {break}
            s+=ch
        }
        s=s.trimmingCharacters(in:CharacterSet(charactersIn:"._-"))
        return s.isEmpty ? "file":s
    }

    static func pngData(_ data:Data,alreadyPNG:Bool) throws -> Data {
        guard !data.isEmpty,data.count<=limit,
              let src=CGImageSourceCreateWithData(data as CFData,nil),
              let properties=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              let width=properties[kCGImagePropertyPixelWidth] as? Int,
              let height=properties[kCGImagePropertyPixelHeight] as? Int,
              width>0,height>0,width<=64_000_000/height else {
            throw RemoteFailure(tr("Image too large or unreadable. Use the original file."))
        }
        if alreadyPNG && CGImageSourceGetType(src) as String? == UTType.png.identifier {return data}
        let output=NSMutableData()
        guard let image=CGImageSourceCreateImageAtIndex(src,0,nil),
              let writer=CGImageDestinationCreateWithData(output,UTType.png.identifier as CFString,1,nil)
        else {throw RemoteFailure(tr("Cannot read image."))}
        CGImageDestinationAddImage(writer,image,nil)
        guard CGImageDestinationFinalize(writer) else {throw RemoteFailure(tr("Cannot convert image."))}
        return output as Data
    }

    final class CancelBox:@unchecked Sendable {
        private let lock=NSLock()
        private var cancelled=false
        private var process:Process?
        var isCancelled:Bool {lock.withLock{cancelled}}
        func start(_ p:Process) throws {
            try lock.withLock {
                if cancelled {throw CancellationError()}
                process=p
                do {
                    try p.run()
                } catch {
                    process=nil
                    throw error
                }
            }
        }
        func detach() {lock.withLock{process=nil}}
        func cancel() {
            lock.withLock {
                cancelled=true
                if let p=process,p.isRunning {p.terminate()}
            }
        }
    }

    // Copy only regular files and directories. Do not follow aliases, symbolic
    // links, devices or FIFOs, even in a directory explicitly selected for transfer.
    private struct Staging {
        let allowFolders:Bool
        let cancel:CancelBox?
        var size:Int64=0
        var items=0
        let fm=FileManager.default
        mutating func copy(_ url:URL,to dest:URL) throws {
            if cancel?.isCancelled == true {throw CancellationError()}
            try Task.checkCancellation()
            items+=1
            guard items<=10000 else {throw RemoteFailure(tr("Too many files. Compress them first."))}
            let attrs=try fm.attributesOfItem(atPath:url.path)
            switch attrs[.type] as? FileAttributeType {
            case .typeDirectory:
                guard allowFolders else {throw RemoteFailure(tr("Confirm before uploading folders."))}
                try fm.createDirectory(at:dest,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                for file in try fm.contentsOfDirectory(at:url,includingPropertiesForKeys:nil) {
                    try copy(file,to:dest.appendingPathComponent(file.lastPathComponent))
                }
            case .typeRegular:
                guard let length=(attrs[.size] as? NSNumber)?.int64Value,length>=0,length<=limit-size else {
                    throw RemoteFailure(tr("Paste exceeds 100 MB. Split it into smaller batches."))
                }
                size+=length
                try fm.copyItem(at:url,to:dest)
                let actual=try fm.attributesOfItem(atPath:dest.path)
                guard actual[.type] as? FileAttributeType == .typeRegular,
                      (actual[.size] as? NSNumber)?.int64Value==length else {throw RemoteFailure(tr("File changed. Copy it again."))}
            default:throw RemoteFailure(tr("Select the original file. Links and special files are unsupported."))
            }
        }
    }

    struct Prepared {
        let file:URL
        let names:[String]
        let command:String
        let marker:String
        func paths(_ response:String) throws -> [String] {
            guard let line=response.split(whereSeparator:{$0.isNewline}).last,line.hasPrefix(marker) else {
                throw RemoteFailure(tr("No upload result. Check the remote folder."))
            }
            let path=String(line.dropFirst(marker.count))
            guard path.hasPrefix("/"),path.hasSuffix("/"+marker),
                  path.unicodeScalars.allSatisfy({CharacterSet.alphanumerics.union(.init(charactersIn:"/._-")).contains($0)}),
                  !path.split(separator:"/").contains("..") else {
                throw RemoteFailure(tr("Remote path contains special characters and was not inserted."))
            }
            return names.map {path+"/"+$0}
        }
    }

    static func uniqueName(_ base:String,index:Int,exists:(String)->Bool) -> String {
        var candidate=base
        var attempt=0
        while exists(candidate) {
            attempt+=1
            let tag=attempt==1 ? "\(index+1)-" : "\(index+1)-\(attempt)-"
            let budget=max(1,240-tag.utf8.count)
            var trimmed=""
            for u in base.unicodeScalars {
                let s=String(u)
                if trimmed.utf8.count+s.utf8.count>budget {break}
                trimmed+=s
            }
            candidate=tag+(trimmed.isEmpty ? "file":trimmed)
        }
        return candidate
    }

    static func prepare(_ payload:PastePayload,at temp:URL,allowFolders:Bool=false) throws -> Prepared {
        try prepare(payload,at:temp,allowFolders:allowFolders,cancel:nil)
    }

    static func prepare(_ payload:PastePayload,at temp:URL,allowFolders:Bool=false,cancel:CancelBox?) throws -> Prepared {
        guard (1...50).contains(payload.count) else {throw RemoteFailure(tr("Paste 1 to 50 files or folders at a time."))}
        if cancel?.isCancelled == true {throw CancellationError()}
        let fm=FileManager.default
        let files=temp.appendingPathComponent("files")
        try fm.createDirectory(at:files,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        var names=[String]()
        switch payload {
        case .image(let data,let png):
            let image=try pngData(data,alreadyPNG:png)
            guard image.count<=limit else {throw RemoteFailure(tr("Image exceeds 100 MB."))}
            names=["screenshot.png"]
            try image.write(to:files.appendingPathComponent(names[0]))
        case .files(let urls):
            var staging=Staging(allowFolders:allowFolders,cancel:cancel)
            let home=fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path
            let resolvedTemp=temp.resolvingSymlinksInPath().standardizedFileURL.path
            let blocked:Set<String>=["/","/System","/Library","/Users","/Applications",home,home+"/.ssh",home+"/.gnupg"]
            for (index,url) in urls.enumerated() {
                let resolved=url.resolvingSymlinksInPath().standardizedFileURL.path
                guard url.isFileURL,!blocked.contains(resolved),
                      resolved != resolvedTemp,
                      !resolvedTemp.hasPrefix(resolved+"/") else {
                    throw RemoteFailure(tr("Select specific files or subfolders."))
                }
                let base=name(url.lastPathComponent)
                let filename=uniqueName(base,index:index) {fm.fileExists(atPath:files.appendingPathComponent($0).path)}
                try staging.copy(url,to:files.appendingPathComponent(filename))
                names.append(filename)
            }
        }
        let single=files.appendingPathComponent(names[0])
        let archive=names.count>1 || (try? single.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true
        let input=archive ? temp.appendingPathComponent("batch.tar"):single
        if archive {
            let p=Process()
            p.executableURL=URL(fileURLWithPath:"/usr/bin/tar")
            p.environment=["COPYFILE_DISABLE":"1","LANG":"en_US.UTF-8"]
            p.arguments=["-cf",input.path,"-C",files.path,"--"]+names
            p.standardError=FileHandle.nullDevice
            if let cancel {
                try cancel.start(p)
            } else {
                try p.run()
            }
            defer {cancel?.detach()}
            p.waitUntilExit()
            if cancel?.isCancelled == true {throw CancellationError()}
            guard p.terminationStatus==0 else {throw RemoteFailure(tr("Cannot archive files. Check read permissions."))}
        }
        let length=try input.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? -1
        let marker="relay-"+UUID().uuidString.lowercased()
        let finish=archive ? #"tar -xf "$dst/.batch" -C "$dst" && rm "$dst/.batch""# : #"mv "$dst/.batch" "$dst/\#(names[0])""#
        let cmd = #"""
        set -eu
        umask 077
        root="$HOME/.local/share/relay/uploads"
        mkdir -p "$root"
        dst="$root/\#(marker)"
        mkdir "$dst"
        trap 'rm -f "$dst/.batch"; rmdir "$dst" 2>/dev/null || :' EXIT
        target="$dst/.batch"
        \#(UploadReceipt.receive)
        [ "$(wc -c < "$dst/.batch")" -eq \#(length) ]
        \#(finish) || exit 1
        trap - EXIT
        printf '\n\#(marker)%s\n' "$dst"
        """#
        return Prepared(file:input,names:names,command:cmd,marker:marker)
    }

    static func upload(_ payload:PastePayload,to host:Host,allowFolders:Bool=false,
                       progress:UploadReceipt.Observer?=nil) async throws -> [String] {
        let fm=FileManager.default
        let temp=fm.temporaryDirectory.appendingPathComponent("Relay-"+UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:temp)}
        let cancel=CancelBox()
        let batch=try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { reply in
                DispatchQueue.global(qos:.userInitiated).async {
                    reply.resume(with:Result {try prepare(payload,at:temp,allowFolders:allowFolders,cancel:cancel)})
                }
            }
        } onCancel: {cancel.cancel()}
        try Task.checkCancellation()
        let result=try await SSH.perform(host,command:batch.command,input:batch.file,progress:progress)
        return try batch.paths(result)
    }
}
