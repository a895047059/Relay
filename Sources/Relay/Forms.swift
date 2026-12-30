import SwiftUI


struct CreateForm:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @Environment(\.dismiss) var dismiss
    @State var name=""
    @State var suggestedName=""
    @State var kind:Kind = .zmx
    @State var codex=false
    @State var pending=false
    @State var message=""
    @State var consent=false
    @FocusState var focus:Bool
    var clean:String {name.trimmingCharacters(in:.whitespacesAndNewlines)}
    var effectiveName:String {Self.resolvedName(raw:name,fallback:suggestedName)}
    var duplicate:Bool {
        let target=effectiveName
        return !target.isEmpty && (m.inventory?.entries.contains(where:{$0.kind==kind && $0.name==target}) ?? false)
    }
    var needsInstall:Bool {kind == .zmx && m.inventory?.zmx != true}
    var canSubmit:Bool {RemoteSession.validName(effectiveName,for:kind) && !duplicate && m.inventory != nil}
    static func resolvedName(raw:String,fallback:String)->String {
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
    static func isValidName(_ raw:String,kind:Kind)->Bool {
        RemoteSession.validName(raw.trimmingCharacters(in:.whitespacesAndNewlines),for:kind)
    }
    static func nameError(for raw:String,kind:Kind)->String? {
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty,!RemoteSession.validName(trimmed,for:kind) else {return nil}
        if kind == .tmux && trimmed.contains(".") && RemoteSession.validName(trimmed) {
            return tr("tmux session names cannot contain periods (.).")
        }
        return tr("Use 1–64 bytes of letters, numbers, underscores or hyphens. Start with a letter or number.")
    }
    private func existingNames()->Set<String> {
        var used=Set(m.inventory?.entries.map(\.name) ?? [])
        if let host=m.selected {
            for c in m.consoles where !c.isLocal && c.host.sameDestination(as:host) {
                used.insert(c.item.name)
            }
        }
        return used
    }
    private func assignRandomName(overwrite:Bool) {
        let next=RemoteSession.randomName(excluding:existingNames())
        suggestedName=next
        if overwrite || clean.isEmpty { name=next }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            Text(tr("New Persistent Session")).font(.title2.weight(.semibold))
            Text(m.selected?.name ?? "").foregroundStyle(chrome.quiet)
            HStack(spacing:8) {
                TextField(tr("Session name"),text:$name,prompt:Text(verbatim:suggestedName.isEmpty ? tr("Session name"):suggestedName))
                    .textFieldStyle(.roundedBorder).focused($focus)
                Button { assignRandomName(overwrite:true) } label: {
                    Image(systemName:"arrow.clockwise")
                        .font(.system(size:12,weight:.medium))
                        .frame(width:24,height:24)
                }.buttonStyle(.borderless).foregroundStyle(chrome.quiet)
                    .accessibilityLabel(tr("Refresh")).help(tr("Refresh"))
            }
            if duplicate { Text(tr("A session with this name already exists. Open it from the list.")).foregroundStyle(.red) }
            else if let error=Self.nameError(for:name,kind:kind) { Text(error).font(.caption).foregroundStyle(.secondary) }
            if m.inventory?.tmux == true {
                Picker(tr("Session type"),selection:$kind) {
                    Text("ZMX").tag(Kind.zmx)
                    Text("tmux").tag(Kind.tmux)
                }.pickerStyle(.segmented)
            }
            if kind == .zmx {
                Toggle(tr("Start Codex directly"),isOn:$codex)
                Text(codex ? tr("Requires Codex on the server. Quitting Codex ends this session."):tr("Programs keep running when you disconnect. Rejoin from the session list."))
                    .font(.callout).foregroundStyle(chrome.quiet).fixedSize(horizontal:false,vertical:true)
            } else {
                Text(tr("Use the server’s tmux configuration and shortcuts.")).foregroundStyle(chrome.quiet)
            }
            if needsInstall {
                Text(tr("On first use, Relay installs ZMX 1.0.2 in ~/.local/share/relay/bin on the server without changing system settings."))
                    .font(.callout).fixedSize(horizontal:false,vertical:true).foregroundStyle(chrome.quiet)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true) }
            HStack {
                if pending {ProgressView().controlSize(.small);Text(tr("Installing…"))}
                Spacer()
                Button(tr("Cancel")){dismiss()}.keyboardShortcut(.cancelAction)
                Button(needsInstall ? tr("Install and Create"):tr("Create and Open")){submit()}
                    .keyboardShortcut(.defaultAction).disabled(!canSubmit)
            }
        }.padding(26).frame(width:435).disabled(pending).interactiveDismissDisabled(pending)
        .onAppear {
            if suggestedName.isEmpty { assignRandomName(overwrite:false) }
            focus=true
        }
    }
    private func submit() {
        let targetName=effectiveName
        guard let host=m.selected, let inventory=m.inventory,RemoteSession.validName(targetName,for:kind),!duplicate else {return}
        pending=true
        Task {
            do {
                if needsInstall {
                    try await SSH.setup(host,platform:inventory.platform)
                    m.inventory?.zmx=true
                }
                m.pendingCreation=(host,RemoteSession(kind:kind,name:targetName),codex)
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
            Text(tr("Settings")).font(.title2.weight(.semibold))
            LanguagePicker()
            HStack {
                Text(tr("Appearance"))
                Spacer()
                Text("\(m.theme.localizedName) · \(m.fontDisplayName)").foregroundStyle(chrome.quiet)
                ThemePicker()
            }
            HStack {
                Text(tr("Frosted glass"))
                Spacer()
                Picker(tr("Frosted glass"),selection:$m.glass) {
                    ForEach(GlassStyle.allCases) { style in Text(style.localizedName).tag(style) }
                }.labelsHidden().pickerStyle(.segmented).frame(width:240)
                Text("\(Int((m.effectiveTerminalOpacity * 100).rounded()))%").font(.system(size:12).monospacedDigit()).foregroundStyle(chrome.quiet).frame(width:36,alignment:.trailing)
            }
            HStack {
                Text(tr("Terminal font size"))
                Spacer()
                Text("\(Int(m.fontSize)) pt").monospacedDigit()
                Stepper(tr("Font size"),value:$m.fontSize,in:10...26,step:1).labelsHidden()
                Button(tr("Reset to Default")){m.fontSize=14}
            }
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text(tr("SSH configuration")).fontWeight(.medium)
                    Text(tr("Servers: {0} · Read-only import", m.hosts.count)).font(.callout).foregroundStyle(chrome.quiet)
                }
                Spacer()
                Button(tr("Reload")){m.reload();if m.active==nil{m.inventory=nil;m.problem=""};dismiss()}
            }
            Divider()
            UpdatePreferences()
            Button(tr("Keyboard Shortcuts    ⌘ /")){m.sheet = .shortcuts}.buttonStyle(.link)
            HStack {
                Text(RelayUpdates.version+" · Apple Silicon").font(.caption).foregroundStyle(chrome.quiet)
                Spacer()
                Button(tr("Done")){dismiss()}.keyboardShortcut(.defaultAction)
            }
        }.padding(25).frame(width:540)
    }
}
