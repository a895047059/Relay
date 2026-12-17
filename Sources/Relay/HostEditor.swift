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
                Text(original == nil ? tr("Add Server"):tr("Edit Server")).font(.title2.weight(.semibold))
                Spacer()
                if !h.custom {Text(h.id).foregroundStyle(chrome.quiet).lineLimit(1)}
            }
            Grid(alignment:.leading,horizontalSpacing:17,verticalSpacing:14) {
                GridRow {Text(tr("Name"));TextField(tr("Display name"),text:$h.name)}
                GridRow {Text(tr("Host"));TextField(h.custom ? tr("Hostname or IP address"):h.id,text:$h.address)}
                GridRow {Text(tr("Username"));TextField(tr("Use default username"),text:$h.user)}
                GridRow {Text(tr("Port"));TextField("22",text:$h.port)}
            }.textFieldStyle(.roundedBorder)
            Divider()
            Picker(tr("Authentication"),selection:Binding(get:{h.method},set:{h.login=$0;password="";erase=false;error=""})) {
                ForEach(LoginMethod.allCases,id:\.self){Text($0.localizedName).tag($0)}
            }.pickerStyle(.segmented)
            switch h.method {
            case .automatic:
                Text(tr("Use your SSH configuration, default keys and agent. Connect directly to enter a password.")).hint()
            case .password:
                SecureField(h.secretID == nil || erase ? tr("Login password"):tr("Saved. Leave blank to keep it."),text:$password)
                    .textFieldStyle(.roundedBorder).disabled(erase)
                if h.secretID != nil {
                    Toggle(tr("Remove saved password and ask when connecting"),isOn:$erase).onChange(of:erase){_,v in if v {password=""} }
                }
                Text(tr("Passwords stay in your Mac’s login keychain. If prompted for RelayKeychain access, choose “Always Allow” to retain access after updates.")).hint()
            case .key:
                HStack {
                    Text(h.identity.map{($0 as NSString).lastPathComponent} ?? tr("Use the key from SSH configuration"))
                        .font(.system(size:12,design:.monospaced)).lineLimit(1).truncationMode(.middle)
                        .help(h.identity ?? "")
                    Spacer()
                    if h.identity != nil {Button(tr("Reset")){h.identity=nil}}
                    Button(tr("Choose Private Key…")){chooseKey()}
                }
                Text(tr("The key stays in its original location. Encrypted keys work with Keychain or an SSH agent.")).hint()
            }
            if h.method != .password && h.secretID != nil {
                Text(tr("Saving removes the previous login password from Keychain.")).foregroundStyle(.orange)
            }
            if offersUnlock {
                Divider()
                VStack(alignment:.leading,spacing:9) {
                    Toggle(tr("Unlock the remote Mac’s login keychain on connection"),isOn:$unlock.enabled)
                    if unlock.enabled {
                        if h.method == .password && !erase {
                            Toggle(tr("Use saved SSH password"),isOn:$unlock.reuse)
                                .onChange(of:unlock.reuse){_,v in if v {unlock.password=""}}
                        }
                        if !unlock.reuse || h.method != .password || erase {
                            SecureField(h.unlockID == nil ? tr("Remote Mac keychain password"):tr("Keychain password saved. Leave blank to keep it."),text:$unlock.password)
                                .textFieldStyle(.roundedBorder)
                        }
                        Text(tr("Enable only for trusted Macs. The password stays in your local keychain. Remote apps retain their existing access. Older sessions may need a separate unlock.")).hint()
                    } else if h.unlockID != nil {
                        Text(tr("Saving removes the separate keychain password.")).hint()
                    }
                }
            } else if original?.unlockReference != nil {
                Text(tr("Saving turns off automatic unlock for this connection.")).hint()
            }
            if !h.custom { Text(tr("Changes apply only to Relay. Your SSH configuration file stays unchanged.")).hint() }
            if !error.isEmpty {Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
            HStack {
                Spacer()
                Button(tr("Cancel")){dismiss()}.keyboardShortcut(.cancelAction)
                Button(tr("Save")){save()}.keyboardShortcut(.defaultAction).disabled(!h.valid)
            }
        }.padding(26).frame(width:465)
        .onChange(of:h.method){_,_ in error=""}
        .onChange(of:unlock.enabled){_,_ in error=""}
        .onChange(of:h.endpoint){_,_ in error=""}
    }
    private func chooseKey() {
        let panel=NSOpenPanel()
        panel.title=tr("Choose SSH Private Key");panel.prompt=tr("Use This Key")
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
            catch {m.sessionError=tr("Settings saved. The old password could not be removed from Keychain.")}
        } catch {self.error=error.localizedDescription}
    }
}
extension View {
    func hint() -> some View {
        font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
}
