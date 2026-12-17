import AppKit
import Security
import Darwin

enum LoginMethod: String, Codable, CaseIterable {
    case automatic = "自动"
    case password = "密码"
    case key = "密钥"
}

enum LoginStore {
    static let service=CredentialRequest.service
    static func insert(_ password:String,for host:Host,unlock:Bool=false) throws -> String {
        guard !password.isEmpty,!password.contains("\n"),!password.contains("\r"),!password.contains("\0") else {
            throw RemoteFailure("密码不能为空或包含换行。")
        }
        let id=(unlock ? "unlock-":"")+UUID().uuidString
        let label=(unlock ? "Relay · 远端钥匙串 · ":"Relay · ")+host.endpoint
        guard CredentialRequest(action:.insert,account:id,label:label,secret:Data(password.utf8)).send() != nil else {
            throw RemoteFailure("无法保存到登录钥匙串，请检查钥匙串是否已解锁。")
        }
        return id
    }
    static func erase(_ id:String?) throws {
        guard let id else {return}
        guard CredentialRequest(action:.erase,account:id).send() != nil else {
            throw RemoteFailure("未能移除旧密码，请检查钥匙串权限。")
        }
    }
    static func password(_ id:String) -> Data? {
        CredentialRequest(action:.read,account:id).send()
    }
    static func configure(_ host:Host,environment:inout [String:String],interactive:Bool) {
        guard host.method == .password,let id=host.secretID,
              let path=Bundle.main.executablePath else {return}
        environment["SSH_ASKPASS"]=path
        environment["SSH_ASKPASS_REQUIRE"]="force"
        environment["RELAY_ASK_ID"]=id
        environment["RELAY_ALLOW_CONFIRM"]=interactive ? "1":"0"
    }
    private static func executable(_ pid:pid_t) -> String {
        var bytes=[CChar](repeating:0,count:4096)
        guard proc_pidpath(pid,&bytes,4096)>0 else {return ""}
        return String(cString:bytes)
    }
    // The only supported helper chain is the same Relay executable → system ssh → this executable.
    static func isOurSSH() -> Bool {
        let parent=getppid()
        var info=proc_bsdinfo()
        let length=Int32(MemoryLayout<proc_bsdinfo>.size)
        guard executable(parent)=="/usr/bin/ssh",
              proc_pidinfo(parent,PROC_PIDTBSDINFO,0,&info,length)==length else {return false}
        let own=executable(getpid())
        return !own.isEmpty && executable(pid_t(info.pbi_ppid))==own
    }
    @MainActor static func askPass(_ id:String) -> Never {
        let env=ProcessInfo.processInfo.environment
        guard isOurSSH(), CommandLine.arguments.count==2,UUID(uuidString:id) != nil else {exit(1)}
        let prompt=CommandLine.arguments[1]
        if prompt.contains("yes/no") || env["SSH_ASKPASS_PROMPT"]=="confirm" {
            guard env["RELAY_ALLOW_CONFIRM"]=="1",prompt.contains("fingerprint") else {exit(1)}
            let app=NSApplication.shared
            app.setActivationPolicy(.accessory);app.activate(ignoringOtherApps:true)
            let panel=NSAlert()
            panel.messageText="确认这台服务器的身份"
            panel.informativeText=prompt
            panel.addButton(withTitle:"取消");panel.addButton(withTitle:"信任并连接")
            guard panel.runModal() == .alertSecondButtonReturn else {exit(1)}
            print("yes");exit(0)
        }
        guard prompt.lowercased().trimmingCharacters(in:.whitespacesAndNewlines).hasSuffix("password:"),
              let data=password(id) else {exit(1)}
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data([10]))
        exit(0)
    }
}

extension Host {
    var method:LoginMethod { login ?? .automatic }
    var usesKeychain:Bool { method == .password && secretID != nil }
    var loginOptions:[String] {
        switch method {
        case .automatic: return []
        case .key:
            var args=["-o","PreferredAuthentications=publickey","-o","IdentitiesOnly=yes","-o","UseKeychain=yes"]
            if let identity,!identity.isEmpty {args += ["-i",identity]}
            return args
        case .password:
            return ["-o","PreferredAuthentications=password","-o","PasswordAuthentication=yes","-o","PubkeyAuthentication=no","-o","NumberOfPasswordPrompts=1"]
        }
    }
    var batchOptions:[String] {
        ["-T","-o",usesKeychain ? "BatchMode=no":"BatchMode=yes","-o","StrictHostKeyChecking=yes",
         "-o","ClearAllForwardings=yes","-o","ControlMaster=no","-o","ControlPath=none"]
    }
    func sameDestination(as other:Host) -> Bool {
        id==other.id && address==other.address && user==other.user && port==other.port
    }
    func finalized(from previous:Host?,password:String,removePassword:Bool,unlock:UnlockChoice?=nil) throws -> Host {
        var h=self
        h.name=name.trimmingCharacters(in:.whitespacesAndNewlines)
        if h.name.isEmpty {h.name=custom ? address:id}
        guard h.valid else {throw RemoteFailure("请检查地址、用户名及端口。")}
        if method == .key,let path=identity,!path.isEmpty,
           (!FileManager.default.isReadableFile(atPath:path) || path.hasSuffix(".pub")) {
            throw RemoteFailure("请选择可读取的私钥文件，公钥不能单独用于登录。")
        }
        let old=previous?.secretID
        let keep=method == .password && !removePassword && password.isEmpty && old != nil
        if keep,let previous,!sameDestination(as:previous) {
            throw RemoteFailure("登录目标已改变，请重新输入密码或移除原密码。")
        }
        h.secretID=keep ? old:nil
        let prior=previous?.unlockID
        h.unlockID=nil;h.reuseLoginForUnlock=nil
        let choice=unlock ?? UnlockChoice(previous)
        if choice.enabled {
            guard !h.address.isEmpty,!h.user.isEmpty else {throw RemoteFailure("自动解锁需要填写远端 Mac 的主机地址和用户名。")}
            if choice.reuse {
                guard method == .password && (keep || !password.isEmpty) else {
                    throw RemoteFailure("请先保存 SSH 登录密码，或单独填写钥匙串密码。")
                }
                h.reuseLoginForUnlock=true
            } else if choice.password.isEmpty {
                guard let previous,let prior,sameDestination(as:previous) else {
                    throw RemoteFailure("请填写这台 Mac 的登录钥匙串密码。")
                }
                h.unlockID=prior
            }
        }
        do {
            if method == .password && !password.isEmpty {
                h.secretID=try LoginStore.insert(password,for:h)
            }
            if choice.enabled && !choice.reuse && !choice.password.isEmpty {
                h.unlockID=try LoginStore.insert(choice.password,for:h,unlock:true)
            }
        } catch {
            if h.secretID != old {try? LoginStore.erase(h.secretID)}
            throw error
        }
        if unlock == nil {try previous?.discardReplacedSecrets(afterSaving:h)}
        return h
    }
    func discardReplacedSecrets(afterSaving new:Host) throws {
        if unlockID != new.unlockID {try LoginStore.erase(unlockID)}
        if secretID != new.secretID {try LoginStore.erase(secretID)}
    }
}

struct UnlockChoice {
    var enabled:Bool
    var reuse:Bool
    var password=""
    static func available(for host:Host,original:Host?,isMac:Bool)->Bool {
        isMac || (original?.unlockReference != nil && original?.sameDestination(as:host)==true)
    }
    init(_ host:Host?) {
        enabled=host?.unlockReference != nil
        reuse=host?.reuseLoginForUnlock ?? (host?.usesKeychain == true && host?.unlockID == nil)
    }
}
