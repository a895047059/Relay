import AppKit
import SwiftTerm
import os

/// Created only by the local terminal action, never inferred from a host name or SSH profile.
struct LocalShell: Sendable {
    static let group=Host(id:"@relay/local",name:"本机",group:"本地终端")
    static let zmxInstallLock=OSAllocatedUnfairLock()
    struct ZmxEntry: Equatable, Sendable {
        let session:RemoteSession
        let ended:Bool
        let cwd:String?
    }
    let executable:String
    let home:URL
    let zmxPath:String?
    let zmxDir:String?
    var supportsPersistence:Bool { zmxPath != nil && zmxDir != nil }
    var name:String {(executable as NSString).lastPathComponent}
    var safeSessionPrefix:String {
        RemoteSession.validName(name,for:.zmx) ? name : "local"
    }

    private static var runningUnderXCTest:Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private static var bundledPlatform:String {
        #if arch(arm64)
        "macos-aarch64"
        #else
        "macos-x86_64"
        #endif
    }

    static func validatedZmxDir(_ path:String)->String? {
        // macOS sockaddr_un.sun_path is limited to 104 bytes; leave room for session name.
        guard !path.isEmpty,path.hasPrefix("/"),path.utf8.count <= 80 else {return nil}
        var st=stat()
        if lstat(path,&st) != 0 {
            guard errno == ENOENT else {return nil}
            do {
                try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            } catch {
                return nil
            }
            guard lstat(path,&st) == 0 else {return nil}
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR,st.st_uid == getuid() else {return nil}
        if (st.st_mode & 0o077) != 0 {
            guard chmod(path,0o700) == 0,lstat(path,&st) == 0,(st.st_mode & S_IFMT) == S_IFDIR,
                  st.st_uid == getuid(),(st.st_mode & 0o077) == 0 else {return nil}
        }
        return path
    }

    static func defaultZmxDir()->String? {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("relay-local-zmx",isDirectory:true)
        return validatedZmxDir(dir.path)
    }

    static func resolveZmxExecutable(home:URL = FileManager.default.homeDirectoryForCurrentUser,
                                     bundle:Bundle = .main)->String? {
        let binDir=home.appendingPathComponent(".local/share/relay/bin",isDirectory:true)
        let dest=binDir.appendingPathComponent("zmx",isDirectory:false)
        if FileManager.default.isExecutableFile(atPath:dest.path) {return dest.path}
        guard let archive=bundle.url(forResource:bundledPlatform,withExtension:"tar.gz") else {return nil}
        return zmxInstallLock.withLock {
            let fm=FileManager.default
            if fm.isExecutableFile(atPath:dest.path) {return dest.path}
            do {
                try fm.createDirectory(at:binDir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let tmpDir=binDir.appendingPathComponent(".setup-"+UUID().uuidString,isDirectory:true)
                try fm.createDirectory(at:tmpDir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                defer { try? FileManager.default.removeItem(at:tmpDir) }
                let extract=Process()
                extract.executableURL=URL(fileURLWithPath:"/usr/bin/tar")
                extract.arguments=["-xzf",archive.path,"-C",tmpDir.path,"zmx"]
                extract.standardInput=FileHandle.nullDevice
                extract.standardOutput=FileHandle.nullDevice
                extract.standardError=FileHandle.nullDevice
                try extract.run()
                extract.waitUntilExit()
                guard extract.terminationStatus==0 else {return nil}
                let candidate=tmpDir.appendingPathComponent("zmx",isDirectory:false)
                try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:candidate.path)
                if !fm.isExecutableFile(atPath:dest.path) {
                    if fm.fileExists(atPath:dest.path) {
                        try? fm.removeItem(at:dest)
                    }
                    do {
                        try fm.moveItem(at:candidate,to:dest)
                    } catch {
                        if !fm.isExecutableFile(atPath:dest.path) {return nil}
                    }
                }
                return fm.isExecutableFile(atPath:dest.path) ? dest.path:nil
            } catch {
                return nil
            }
        }
    }

    init(zmxPath:String?=nil,zmxDir:String?=nil,useBundledZmx:Bool?=nil) {
        let configured=getpwuid(getuid())?.pointee.pw_shell.map {String(cString:$0)}
        let env=ProcessInfo.processInfo.environment
        executable=[configured,env["SHELL"]].compactMap{$0}.first {
            $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath:$0)
        } ?? "/bin/zsh"
        home=FileManager.default.homeDirectoryForCurrentUser
        if let zmxPath {
            let validDir = zmxDir.flatMap { Self.validatedZmxDir($0) } ?? (zmxDir == nil ? Self.defaultZmxDir() : nil)
            if let validDir {
                self.zmxPath=zmxPath
                self.zmxDir=validDir
            } else {
                self.zmxPath=nil
                self.zmxDir=nil
            }
        } else {
            let allowAuto = useBundledZmx ?? !Self.runningUnderXCTest
            let resolved = allowAuto ? Self.resolveZmxExecutable(home:home) : nil
            let validDir = resolved != nil ? (zmxDir.flatMap { Self.validatedZmxDir($0) } ?? (zmxDir == nil ? Self.defaultZmxDir() : nil)) : nil
            if let resolved,let validDir {
                self.zmxPath=resolved
                self.zmxDir=validDir
            } else {
                self.zmxPath=nil
                self.zmxDir=nil
            }
        }
    }

    private func zmxEnvironment(base:[String:String]=ProcessInfo.processInfo.environment)->[String:String]? {
        guard let zmxDir,let verified=Self.validatedZmxDir(zmxDir) else {return nil}
        var env=base
        env["HOME"]=home.path;env["PWD"]=home.path;env["SHELL"]=executable
        env["USER"]=NSUserName();env["LOGNAME"]=NSUserName()
        if env["PATH"]?.isEmpty != false {env["PATH"]="/usr/bin:/bin:/usr/sbin:/sbin"}
        env["ZMX_DIR"]=verified
        return env
    }

    @discardableResult
    private func runZmx(_ args:[String],timeout:TimeInterval=2.0)->(Int32,String) {
        guard let zmxPath,let env=zmxEnvironment() else {return (-1,"")}
        let p=Process()
        let pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:zmxPath)
        p.arguments=args
        p.environment=env
        p.standardInput=FileHandle.nullDevice
        p.standardOutput=pipe
        p.standardError=FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            return (-1,"")
        }
        let timer=DispatchWorkItem { [weak p] in
            guard let p,p.isRunning else {return}
            p.terminate()
            let pid=p.processIdentifier
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+0.3) {
                if p.isRunning && pid > 1 { kill(pid,SIGKILL) }
            }
        }
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+timeout,execute:timer)
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timer.cancel()
        return (p.terminationStatus,String(decoding:data,as:UTF8.self))
    }

    static func parseZmxList(_ raw:String)->[ZmxEntry] {
        var result=[ZmxEntry]()
        for rawLine in raw.components(separatedBy:.newlines) {
            let line=rawLine.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !line.isEmpty else {continue}
            let fields=line.components(separatedBy:"\t")
            var name=""
            var pid=""
            var clients=""
            var created=""
            var ended=false
            var cwd:String?
            for field in fields {
                let token=field.trimmingCharacters(in:.whitespaces)
                if token.hasPrefix("name=") { name=String(token.dropFirst(5)) }
                else if token.hasPrefix("pid=") { pid=String(token.dropFirst(4)) }
                else if token.hasPrefix("clients=") { clients=String(token.dropFirst(8)) }
                else if token.hasPrefix("created=") { created=String(token.dropFirst(8)) }
                else if token.hasPrefix("ended=") { ended=true }
                else if token.hasPrefix("cwd=") {
                    let rawCwd=String(token.dropFirst(4))
                    if rawCwd.hasPrefix("file://"),let path=URL(string:rawCwd)?.path,path.hasPrefix("/") {
                        cwd=path
                    } else if rawCwd.hasPrefix("/") {
                        cwd=rawCwd
                    }
                }
            }
            guard RemoteSession.validName(name,for:.zmx) else {continue}
            let instance=(!pid.isEmpty && !created.isEmpty && pid.allSatisfy(\.isNumber) && created.allSatisfy(\.isNumber))
                ? "\(pid)-\(created)" : ""
            let session=RemoteSession(kind:.zmx,name:name,connected:!clients.isEmpty && clients != "0",legacySymbols:false,instance:instance)
            result.append(ZmxEntry(session:session,ended:ended,cwd:cwd))
        }
        return result
    }

    func listZmxSessions()->[ZmxEntry] {
        guard supportsPersistence else {return []}
        let (status,output)=runZmx(["list"])
        guard status==0 else {return []}
        return Self.parseZmxList(output)
    }

    func listLiveZmxSessions()->[RemoteSession] {
        listZmxSessions().filter { !$0.ended }.map(\.session)
    }

    func killZmxSession(name:String) {
        guard supportsPersistence,RemoteSession.validName(name,for:.zmx) else {return}
        _ = runZmx(["kill",name,"--force"])
    }

    func cleanupEndedZmxSession(name:String,instance:String="") {
        guard supportsPersistence,RemoteSession.validName(name,for:.zmx) else {return}
        guard let entry=listZmxSessions().first(where:{$0.session.name==name}),entry.ended else {return}
        if !instance.isEmpty && !entry.session.instance.isEmpty && entry.session.instance != instance {
            return
        }
        killZmxSession(name:name)
    }

    @MainActor func start(_ terminal:RelayTerminal,environment:[String:String],sessionName:String?=nil) {
        if let zmxPath,let sessionName,RemoteSession.validName(sessionName,for:.zmx),
           let env=zmxEnvironment(base:environment) {
            cleanupEndedZmxSession(name:sessionName)
            terminal.startProcess(executable:zmxPath,args:["attach",sessionName],
                                  environment:env.map{$0.key+"="+$0.value},
                                  execName:"zmx",currentDirectory:home.path)
            return
        }
        var directEnv=environment
        directEnv["HOME"]=home.path;directEnv["PWD"]=home.path;directEnv["SHELL"]=executable
        directEnv["USER"]=NSUserName();directEnv["LOGNAME"]=NSUserName()
        if directEnv["PATH"]?.isEmpty != false {directEnv["PATH"]="/usr/bin:/bin:/usr/sbin:/sbin"}
        terminal.startProcess(executable:executable,args:[],environment:directEnv.map{$0.key+"="+$0.value},
                              execName:"-"+name,currentDirectory:home.path)
    }

    // Interactive shells may ignore SIGTERM. Signal only our own PTY session leader.
    static func hangUp(pid:pid_t) {
        var info=proc_bsdinfo()
        let size=Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid>1,proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,size)==size,
              info.pbi_ppid==UInt32(getpid()),getsid(pid)==pid else {return}
        kill(pid,SIGHUP)
    }

    // Query the shell only when opening a path. Do not inject pwd or poll the terminal.
    func directory(pid:pid_t)->URL {
        var info=proc_vnodepathinfo()
        let size=Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard pid>0,proc_pidinfo(pid,PROC_PIDVNODEPATHINFO,0,&info,size)==size else {return home}
        let path=withUnsafeBytes(of:&info.pvi_cdir.vip_path) {
            String(decoding:$0.prefix(while:{$0 != 0}),as:UTF8.self)
        }
        return path.hasPrefix("/") ? URL(fileURLWithPath:path,isDirectory:true):home
    }

    func workingDirectory(pid:pid_t,sessionName:String?,reportedDirectory:String)->URL {
        if reportedDirectory.hasPrefix("/") {
            return URL(fileURLWithPath:reportedDirectory,isDirectory:true)
        }
        if supportsPersistence,let sessionName,
           let cwd=listZmxSessions().first(where:{$0.session.name==sessionName && !$0.ended})?.cwd,
           cwd.hasPrefix("/") {
            return URL(fileURLWithPath:cwd,isDirectory:true)
        }
        return directory(pid:pid)
    }

    static func paths(_ files:[URL]) throws ->[String] {
        guard !files.isEmpty,files.allSatisfy({$0.isFileURL && $0.path.hasPrefix("/") &&
            $0.path.rangeOfCharacter(from:.controlCharacters)==nil}) else {
            throw RemoteFailure(tr("Cannot insert a path with control characters in its filename."))
        }
        return files.map{SSH.quote($0.path)}
    }
    static func attachment(_ payload:PastePayload) throws ->[String] {
        switch payload {
        case .files(let files):return try paths(files)
        case let .image(data,png):
            let image=try TransferBatch.pngData(data,alreadyPNG:png)
            let file=try PreviewCache.create(path:"screenshot.png")
            do {
                try file.handle.write(contentsOf:image)
                let result=try paths([file.url])
                PreviewCache.trim()
                return result
            } catch {
                try? FileManager.default.removeItem(at:file.url)
                throw error
            }
        }
    }
}

extension Workspace {
    func openLocal() {
        guard sheet==nil else {return}
        let shell=localShellProvider()
        var used=Set(consoles.filter(\.isLocal).map{$0.item.name})
        if shell.supportsPersistence {
            for live in shell.listLiveZmxSessions() { used.insert(live.name) }
        }
        let prefix = shell.supportsPersistence ? shell.safeSessionPrefix : shell.name
        let sep = shell.supportsPersistence ? "-" : " "
        var n=1
        while used.contains(prefix+sep+String(n)) {n+=1}
        let sessionName=prefix+sep+String(n)
        let item=RemoteSession(kind:shell.supportsPersistence ? .zmx : .plain,name:sessionName)
        let c=makeConsole(LocalShell.group,item,create:false,codex:false,localShell:shell)
        consoles.append(c)
        activate(c)
    }

    func recoverOrphanLocalSessions() {
        let shell=localShellProvider()
        guard shell.supportsPersistence else {return}
        let live=shell.listLiveZmxSessions()
        guard !live.isEmpty else {return}
        var added=[Console]()
        for entry in live {
            guard !consoles.contains(where:{$0.isLocal && $0.item.name==entry.name}) else {continue}
            let c=makeConsole(LocalShell.group,entry,create:false,codex:false,resuming:true,localShell:shell)
            c.resizeFont(fontSize)
            consoles.append(c)
            added.append(c)
        }
        guard !added.isEmpty else {return}
        launchBackgroundConsoles(added.filter { $0 !== active })
        recovery?.save()
    }
}

extension Console {
    func insertLocal(_ payload:PastePayload) {
        let revision=inputRevision
        sending=true;info="";pendingPaths=nil
        Task { [weak self] in
            do {
                let paths=try await Task.detached(priority:.userInitiated) {try LocalShell.attachment(payload)}.value
                guard let self,!ended else {return}
                sending=false
                pendingPaths=paths.joined(separator:" ")+" "
                if inputRevision==revision,terminal.window?.isKeyWindow==true,terminal.window?.firstResponder===terminal,
                   terminal.window?.attachedSheet==nil,!frameSelected,!terminal.hasMarkedText() {
                    insertPaths()
                } else {info=tr("Local path ready")}
            } catch {
                self?.sending=false
                self?.info=(error as? RemoteFailure)?.message ?? tr("Could not prepare local files.")
            }
        }
    }
}
