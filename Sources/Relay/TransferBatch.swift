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
            throw RemoteFailure("图片过大或无法读取，请改用原文件。")
        }
        if alreadyPNG && CGImageSourceGetType(src) as String? == UTType.png.identifier {return data}
        let output=NSMutableData()
        guard let image=CGImageSourceCreateImageAtIndex(src,0,nil),
              let writer=CGImageDestinationCreateWithData(output,UTType.png.identifier as CFString,1,nil)
        else {throw RemoteFailure("无法读取图片。")}
        CGImageDestinationAddImage(writer,image,nil)
        guard CGImageDestinationFinalize(writer) else {throw RemoteFailure("无法转换图片。")}
        return output as Data
    }

    // Copy only regular files and directories. Do not follow aliases, symbolic
    // links, devices or FIFOs, even in a directory explicitly selected for transfer.
    private struct Staging {
        let allowFolders:Bool
        var size:Int64=0
        var items=0
        let fm=FileManager.default
        mutating func copy(_ url:URL,to dest:URL) throws {
            try Task.checkCancellation()
            items+=1
            guard items<=10000 else {throw RemoteFailure("文件过多，请先压缩再上传。")}
            let attrs=try fm.attributesOfItem(atPath:url.path)
            switch attrs[.type] as? FileAttributeType {
            case .typeDirectory:
                guard allowFolders else {throw RemoteFailure("请确认后再上传文件夹。")}
                try fm.createDirectory(at:dest,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                for file in try fm.contentsOfDirectory(at:url,includingPropertiesForKeys:nil) {
                    try copy(file,to:dest.appendingPathComponent(file.lastPathComponent))
                }
            case .typeRegular:
                guard let length=(attrs[.size] as? NSNumber)?.int64Value,length>=0,length<=limit-size else {
                    throw RemoteFailure("本次粘贴超过 100 MB，请分批上传。")
                }
                size+=length
                try fm.copyItem(at:url,to:dest)
                let actual=try fm.attributesOfItem(atPath:dest.path)
                guard actual[.type] as? FileAttributeType == .typeRegular,
                      (actual[.size] as? NSNumber)?.int64Value==length else {throw RemoteFailure("文件已变化，请重新复制。")}
            default:throw RemoteFailure("请直接选择原文件，不支持符号链接或特殊文件。")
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
                throw RemoteFailure("未收到上传结果，请检查远端目录。")
            }
            let path=String(line.dropFirst(marker.count))
            guard path.hasPrefix("/"),path.hasSuffix("/"+marker),
                  path.unicodeScalars.allSatisfy({CharacterSet.alphanumerics.union(.init(charactersIn:"/._-")).contains($0)}),
                  !path.split(separator:"/").contains("..") else {
                throw RemoteFailure("远端路径包含特殊字符，未插入终端。")
            }
            return names.map {path+"/"+$0}
        }
    }

    static func prepare(_ payload:PastePayload,at temp:URL,allowFolders:Bool=false) throws -> Prepared {
        guard (1...50).contains(payload.count) else {throw RemoteFailure("每次可粘贴 1 至 50 个文件或文件夹。")}
        let fm=FileManager.default
        let files=temp.appendingPathComponent("files")
        try fm.createDirectory(at:files,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        var names=[String]()
        switch payload {
        case .image(let data,let png):
            let image=try pngData(data,alreadyPNG:png)
            guard image.count<=limit else {throw RemoteFailure("图片超过 100 MB。")}
            names=["screenshot.png"]
            try image.write(to:files.appendingPathComponent(names[0]))
        case .files(let urls):
            var staging=Staging(allowFolders:allowFolders)
            let home=fm.homeDirectoryForCurrentUser.path
            let blocked:Set<String>=["/","/System","/Library","/Users","/Applications",home,home+"/.ssh",home+"/.gnupg"]
            for (index,url) in urls.enumerated() {
                guard url.isFileURL,!blocked.contains(url.resolvingSymlinksInPath().standardizedFileURL.path),
                      !temp.path.hasPrefix(url.resolvingSymlinksInPath().standardizedFileURL.path+"/") else {
                    throw RemoteFailure("请选择需要的具体文件或子文件夹。")
                }
                let base=name(url.lastPathComponent)
                var filename=base
                while fm.fileExists(atPath:files.appendingPathComponent(filename).path) {filename="\(index+1)-"+filename}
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
            try p.run();p.waitUntilExit()
            guard p.terminationStatus==0 else {throw RemoteFailure("无法打包文件，请检查读取权限。")}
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
        try await Task.detached(priority:.userInitiated) {
            let fm=FileManager.default
            let temp=fm.temporaryDirectory.appendingPathComponent("Relay-"+UUID().uuidString)
            try fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            defer {try? fm.removeItem(at:temp)}
            let batch=try prepare(payload,at:temp,allowFolders:allowFolders)
            let result=try await SSH.perform(host,command:batch.command,input:batch.file,progress:progress)
            return try batch.paths(result)
        }.value
    }
}
