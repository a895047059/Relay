import SwiftUI


struct CreateForm:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @Environment(\.dismiss) var dismiss
    @State var name=""
    @State var kind:Kind = .zmx
    @State var codex=false
    @State var pending=false
    @State var message=""
    @State var consent=false
    @FocusState var focus:Bool
    var clean:String {name.trimmingCharacters(in:.whitespacesAndNewlines)}
    var duplicate:Bool {m.inventory?.entries.contains(where:{$0.kind==kind && $0.name==clean}) ?? false}
    var needsInstall:Bool {kind == .zmx && m.inventory?.zmx != true}
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            Text("新建持久会话").font(.title2.weight(.semibold))
            Text(m.selected?.name ?? "").foregroundStyle(chrome.quiet)
            TextField("会话名称",text:$name).textFieldStyle(.roundedBorder).focused($focus)
            if duplicate { Text("已有同名会话，请从列表中打开。").foregroundStyle(.red) }
            else if !clean.isEmpty && !RemoteSession.validName(clean) { Text("使用 1–64 字节的中英文、数字、下划线或短横线，以文字或数字开头。").font(.caption).foregroundStyle(.secondary) }
            if m.inventory?.tmux == true {
                Picker("保活方式",selection:$kind) {
                    Text("ZMX").tag(Kind.zmx)
                    Text("tmux").tag(Kind.tmux)
                }.pickerStyle(.segmented)
            }
            if kind == .zmx {
                Toggle("直接启动 Codex",isOn:$codex)
                Text(codex ? "需要服务器已安装 Codex。退出 Codex 时，这个会话会结束。":"断开连接后程序继续保留，下次从会话列表接回。")
                    .font(.callout).foregroundStyle(chrome.quiet).fixedSize(horizontal:false,vertical:true)
            } else {
                Text("使用服务器上已有的 tmux 配置和快捷键。").foregroundStyle(chrome.quiet)
            }
            if needsInstall {
                Text("首次使用会将 ZMX 1.0.2 安装到当前远端用户的 ~/.local/share/relay/bin，不修改系统设置。")
                    .font(.callout).fixedSize(horizontal:false,vertical:true).foregroundStyle(chrome.quiet)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            HStack {
                if pending {ProgressView().controlSize(.small);Text("正在安装…")}
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button(needsInstall ? "安装并创建":"创建并打开"){submit()}
                    .keyboardShortcut(.defaultAction).disabled(!RemoteSession.validName(clean) || duplicate || m.inventory==nil)
            }
        }.padding(26).frame(width:435).disabled(pending).interactiveDismissDisabled(pending)
        .onAppear {focus=true}
    }
    private func submit() {
        guard let host=m.selected, let inventory=m.inventory,RemoteSession.validName(clean),!duplicate else {return}
        pending=true
        Task {
            do {
                if needsInstall {
                    try await SSH.setup(host,platform:inventory.platform)
                    m.inventory?.zmx=true
                }
                m.pendingCreation=(host,RemoteSession(kind:kind,name:clean),codex)
                dismiss()
            } catch { pending=false;message=error.localizedDescription }
        }
    }
}

struct Preferences:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @Environment(\.dismiss) var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            Text("偏好设置").font(.title2.weight(.semibold))
            HStack {Text("窗口与终端主题");Spacer();Text(m.theme.name).foregroundStyle(chrome.quiet);ThemePicker()}
            HStack {
                Text("终端字号")
                Spacer()
                Text("\(Int(m.fontSize)) pt").monospacedDigit()
                Stepper("字号",value:$m.fontSize,in:10...26,step:1).labelsHidden()
                Button("恢复默认"){m.fontSize=14}
            }
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text("SSH 配置").fontWeight(.medium)
                    Text("共 \(m.hosts.count) 台服务器 · 只读导入").font(.callout).foregroundStyle(chrome.quiet)
                }
                Spacer()
                Button("重新读取"){m.reload();if m.active==nil{m.inventory=nil;m.problem=""};dismiss()}
            }
            Divider()
            UpdatePreferences()
            Button("快捷键速查    ⌘ /"){m.sheet = .shortcuts}.buttonStyle(.link)
            HStack {
                Text(RelayUpdates.version+" · Apple Silicon").font(.caption).foregroundStyle(chrome.quiet)
                Spacer()
                Button("完成"){dismiss()}.keyboardShortcut(.defaultAction)
            }
        }.padding(25).frame(width:440)
    }
}
