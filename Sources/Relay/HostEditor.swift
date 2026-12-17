import SwiftUI
import AppKit

struct HostForm:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @Environment(\.dismiss) var dismiss
    @State var h:Host
    @State var password=""
    @State var unlock:UnlockChoice
    @State var erase=false
    @State var error=""
    let original:Host?
    init(initial:Host?=nil) {
        original=initial
        _unlock=State(initialValue:UnlockChoice(initial))
        _h=State(initialValue:initial ?? Host(id:UUID().uuidString,name:"",group:"我的服务器",port:"22",custom:true))
    }
    private var offersUnlock:Bool {
        UnlockChoice.available(for:h,original:original,isMac:m.supportsMacUnlock(h))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text(original == nil ? "添加服务器":"编辑服务器").font(.title2.weight(.semibold))
                Spacer()
                if !h.custom {Text(h.id).foregroundStyle(chrome.quiet).lineLimit(1)}
            }
            Grid(alignment:.leading,horizontalSpacing:17,verticalSpacing:14) {
                GridRow {Text("名称");TextField("显示名称",text:$h.name)}
                GridRow {Text("主机");TextField(h.custom ? "域名或 IP 地址":h.id,text:$h.address)}
                GridRow {Text("用户名");TextField("使用默认用户名",text:$h.user)}
                GridRow {Text("端口");TextField("22",text:$h.port)}
            }.textFieldStyle(.roundedBorder)
            Divider()
            Picker("登录方式",selection:Binding(get:{h.method},set:{h.login=$0;password="";erase=false;error=""})) {
                ForEach(LoginMethod.allCases,id:\.self){Text($0.rawValue).tag($0)}
            }.pickerStyle(.segmented)
            switch h.method {
            case .automatic:
                Text("沿用系统 SSH 配置、默认密钥和代理。需要密码时可直接连接。").hint()
            case .password:
                SecureField(h.secretID == nil || erase ? "输入登录密码":"已保存，留空不变",text:$password)
                    .textFieldStyle(.roundedBorder).disabled(erase)
                if h.secretID != nil {
                    Toggle("移除已存密码，连接时手动输入",isOn:$erase).onChange(of:erase){_,v in if v {password=""} }
                }
                Text("密码保存在本机登录钥匙串。若系统询问 RelayKeychain 的访问权限，选择“始终允许”可在更新后继续使用。").hint()
            case .key:
                HStack {
                    Text(h.identity.map{($0 as NSString).lastPathComponent} ?? "使用 SSH 配置中的密钥")
                        .font(.system(size:12,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                        .help(h.identity ?? "")
                    Spacer()
                    if h.identity != nil {Button("重置"){h.identity=nil}}
                    Button("选择私钥…"){chooseKey()}
                }
                Text("选择本机私钥，文件保留在原处。加密私钥可配合系统钥匙串或 SSH 代理。").hint()
            }
            if h.method != .password && h.secretID != nil {
                Text("保存后将从钥匙串移除原登录密码。").foregroundStyle(.orange)
            }
            if offersUnlock {
                Divider()
                VStack(alignment:.leading,spacing:9) {
                    Toggle("连接时自动解锁远端 Mac 登录钥匙串",isOn:$unlock.enabled)
                    if unlock.enabled {
                        if h.method == .password && !erase {
                            Toggle("使用已保存的 SSH 登录密码",isOn:$unlock.reuse)
                                .onChange(of:unlock.reuse){_,v in if v {unlock.password=""}}
                        }
                        if !unlock.reuse || h.method != .password || erase {
                            SecureField(h.unlockID == nil ? "远端 Mac 的钥匙串密码":"钥匙串密码已保存，留空不变",text:$unlock.password)
                                .textFieldStyle(.roundedBorder)
                        }
                        Text("仅对信任的 Mac 开启。密码保存在本机钥匙串。远端应用可按原权限读取凭据，已有会话可能需要单独解锁。").hint()
                    } else if h.unlockID != nil {
                        Text("保存后将移除单独保存的钥匙串密码。").hint()
                    }
                }
            } else if original?.unlockReference != nil {
                Text("保存后将关闭此连接的自动解锁。").hint()
            }
            if !h.custom { Text("更改只在 Relay 内生效，原 SSH 配置文件保持不变。").hint() }
            if !error.isEmpty {Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
            HStack {
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("保存"){save()}.keyboardShortcut(.defaultAction).disabled(!h.valid)
            }
        }.padding(26).frame(width:465)
        .onChange(of:h.method){_,_ in error=""}
        .onChange(of:unlock.enabled){_,_ in error=""}
        .onChange(of:h.endpoint){_,_ in error=""}
    }
    private func chooseKey() {
        let panel=NSOpenPanel()
        panel.title="选择 SSH 私钥";panel.prompt="使用此密钥"
        panel.showsHiddenFiles=true
        panel.directoryURL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK,let file=panel.url {h.identity=file.path;error=""}
    }
    private func save() {
        do {
            var choice=unlock
            if !offersUnlock {choice.enabled=false}
            if h.method != .password || erase {choice.reuse=false}
            let value=try h.finalized(from:original,password:password,removePassword:erase,unlock:choice)
            password="";unlock.password=""
            m.saveHost(value);dismiss()
            do {try original?.discardReplacedSecrets(afterSaving:value)}
            catch {m.sessionError="设置已保存，旧密码未能从本机钥匙串移除。"}
        } catch {self.error=error.localizedDescription}
    }
}
extension View {
    func hint() -> some View {
        font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
}
