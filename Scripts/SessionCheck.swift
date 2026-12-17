import Foundation
import AppKit
import Security
import SwiftTerm

/// Standalone, isolated from real SSH hosts, existing multiplexers and the ordinary login keychain.
@main struct SessionCheck {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir=URL(fileURLWithPath:"/tmp/relay-"+UUID().uuidString.prefix(10))
        let fm=FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:dir)}
        let target=dir.appendingPathComponent("Library/Keychains")
        try fm.createDirectory(at:target,withIntermediateDirectories:true)
        let path=target.appendingPathComponent("login.keychain-db").path
        let password="测 ' $ "+UUID().uuidString
        var ref:SecKeychain?
        let create=password.withCString {SecKeychainCreate(path,UInt32(password.utf8.count),$0,false,nil,&ref)}
        guard create==0,let ref else {throw RemoteFailure("temporary keychain creation: \(create)")}
        defer {precondition(SecKeychainDelete(ref)==0)}
        var env=["HOME":dir.path,"ZDOTDIR":dir.path,"TMUX_TMPDIR":dir.path,
                 "ZMX_DIR":dir.path+"/z","TERM":"xterm-256color","SHELL":"/bin/zsh","LANG":"en_US.UTF-8",
                 "PATH":fm.currentDirectoryPath+"/.build/downloads/local:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
        env["USER"]=NSUserName()
        func run(_ script:String) throws -> String {
            let p=Process(),out=Pipe()
            p.executableURL=URL(fileURLWithPath:"/bin/zsh")
            p.arguments=["-f","-c",script];p.environment=env
            p.standardOutput=out;p.standardInput=FileHandle.nullDevice
            try p.run()
            let result=String(decoding:out.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
            p.waitUntilExit()
            guard p.terminationStatus==0 else {throw RemoteFailure("fixture command exited \(p.terminationStatus)")}
            return result
        }
        func inventory() throws -> [RemoteSession] { Inventory(try run(SSH.probe)).entries }
        let h=Host(id:"test",name:"测试",group:"测试",address:"localhost",user:NSUserName(),port:"22",custom:true)
        func end(_ item:RemoteSession) throws -> String {
            try run(SessionTarget(host:h,entry:item).terminationCommand()).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        defer {_ = try? run("tmux kill-server 2>/dev/null || :; for n in 2 02 文稿; do zmx kill \"$n\" --force 2>/dev/null || :; done")}
        _=try run("set -e; tmux -f /dev/null new -d -s 2; tmux new -d -s 20; zmx run 2 -d echo hello; zmx run 02 -d echo hello; zmx run 文稿 -d echo ok")
        let list=try inventory()
        guard list.count==5,list.allSatisfy({!$0.instance.isEmpty}) else {throw RemoteFailure("incomplete inventory \(list)")}
        for kind in [Kind.tmux,.zmx] {
            let item=list.first{$0.name=="2" && $0.kind==kind}!
            guard try end(item)=="RELAY_SESSION_ENDED" else {throw RemoteFailure("delete \(kind)")}
            _=try run(kind == .tmux ? "tmux new -d -s 2":"zmx run 2 -d echo replacement")
            guard try end(item)=="RELAY_SESSION_CHANGED",try inventory().count==5 else {throw RemoteFailure("stale item")}
        }
        guard try end(list.first{$0.name=="文稿"}!)=="RELAY_SESSION_ENDED",try inventory().count==4 else {throw RemoteFailure("Unicode deletion")}
        print("ZMX + tmux: exact delete, prefix siblings, Unicode, duplicate names and stale replacement protected")
        let win=NSWindow(contentRect:.init(x:0,y:0,width:920,height:530),styleMask:[.borderless],backing:.buffered,defer:false)
        func check(_ pw:String,expected:Bool,lock:Bool,reuse:Bool=false) throws {
            if lock {precondition(SecKeychainLock(ref)==0)}
            var choice=UnlockChoice(h);choice.enabled=true;choice.reuse=reuse;choice.password=reuse ? "":pw
            var test=h;test.login=reuse ? .password:.key
            let saved=try test.finalized(from:nil,password:reuse ? pw:"",removePassword:false,unlock:choice)
            defer {try? saved.discardReplacedSecrets(afterSaving:h)}
            let config=String(decoding:try JSONEncoder().encode(saved),as:UTF8.self)
            precondition(!config.contains(pw))
            let c=Console(host:saved,item:.init(kind:.plain,name:"SSH"),create:false)
            defer {c.stop()}
            win.contentView=c.terminal
            let args=c.interactiveArguments()
            precondition(args.contains("StrictHostKeyChecking=yes") && !args.joined().contains(pw))
            // Run the exact remote command and native PTY, substituting only the SSH transport.
            c.started=true
            c.terminal.startProcess(executable:"/bin/zsh",args:["-f","-c",args.last!],environment:env.map{$0.key+"="+$0.value})
            func wait(_ condition:()->Bool) throws {
                let limit=Date().addingTimeInterval(10)
                while Date()<limit && !condition() && !c.ended {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
                guard condition() else {throw RemoteFailure("terminal did not finish handshake: "+c.unlockNotice)}
            }
            try wait {c.unlockNotice.contains("已解锁") || c.unlockNotice.contains("未能解锁")}
            var flags:SecKeychainStatus=0
            guard SecKeychainGetStatus(ref,&flags)==0,(flags & 1 != 0)==expected,c.unlockNotice.contains("已解锁")==expected else {throw RemoteFailure("keychain result mismatch: "+c.unlockNotice)}
            c.terminal.send(txt:"printf 'READY-%d\\n' 721\r")
            func text()->String {c.terminal.visibleRowsText(0..<256).joined(separator:"\n")}
            try wait {text().contains("READY-721")}
            precondition(!text().contains(pw))
            print("Mac PTY + disposable keychain: lock=\(lock) reuse=\(reuse) unlocked=\(expected) shell usable, secret absent")
        }
        try check(password,expected:true,lock:true)
        try check("unused-"+UUID().uuidString,expected:true,lock:false)
        try check("bad-"+UUID().uuidString,expected:false,lock:true)
        try check(password,expected:true,lock:true,reuse:true)
    }
}
