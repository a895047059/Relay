import AppKit
import SwiftTerm

/// Created only by the local terminal action, never inferred from a host name or SSH profile.
struct LocalShell {
    static let group=Host(id:"@relay/local",name:"本机",group:"本地终端")
    let executable:String
    let home:URL
    var name:String {(executable as NSString).lastPathComponent}
    init() {
        let configured=getpwuid(getuid())?.pointee.pw_shell.map {String(cString:$0)}
        let env=ProcessInfo.processInfo.environment
        executable=[configured,env["SHELL"]].compactMap{$0}.first {
            $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath:$0)
        } ?? "/bin/zsh"
        home=FileManager.default.homeDirectoryForCurrentUser
    }

    @MainActor func start(_ terminal:RelayTerminal,environment:[String:String]) {
        var env=environment
        env["HOME"]=home.path;env["PWD"]=home.path;env["SHELL"]=executable
        env["USER"]=NSUserName();env["LOGNAME"]=NSUserName()
        if env["PATH"]?.isEmpty != false {env["PATH"]="/usr/bin:/bin:/usr/sbin:/sbin"}
        terminal.startProcess(executable:executable,args:[],environment:env.map{$0.key+"="+$0.value},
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
        let shell=LocalShell()
        let used=Set(consoles.filter(\.isLocal).map{$0.item.name})
        var n=1
        while used.contains(shell.name+" "+String(n)) {n+=1}
        let item=RemoteSession(kind:.plain,name:shell.name+" "+String(n))
        let c=makeConsole(LocalShell.group,item,create:false,codex:false,localShell:shell)
        consoles.append(c)
        activate(c)
    }
}

extension Console {
    func insertLocal(_ payload:PastePayload,draft:DraftFiles?) {
        let revision=inputRevision
        sending=true;info="";pendingPaths=nil
        Task { [weak self] in
            do {
                let paths=try await Task.detached(priority:.userInitiated) {try LocalShell.attachment(payload)}.value
                guard let self,!ended else {return}
                sending=false
                if let draft {
                    draft.add(paths,payload:payload,local:true)
                    return
                }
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
