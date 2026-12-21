import SwiftUI
import AppKit

@main enum Entry {
    @MainActor static func main() {
        if let id=ProcessInfo.processInfo.environment["RELAY_ASK_ID"] {LoginStore.askPass(id)}
        RelayApp.main()
    }
}
@MainActor enum WindowShortcutGuard {
    static func isFileWindow(_ window:NSWindow?)->Bool {
        window?.delegate is FileWindow
    }
    static func allowsMainWindowCommand(sheet:Sheet?,keyWindow:NSWindow?)->Bool {
        sheet == nil && !isFileWindow(keyWindow)
    }
}

struct RelayApp: App {
    @StateObject var model = Workspace()
    @ObservedObject private var updates=RelayUpdates.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    private func runMainCommand(_ action:()->Void) {
        guard WindowShortcutGuard.allowsMainWindowCommand(sheet:model.sheet,keyWindow:NSApp?.keyWindow) else {return}
        action()
    }
    var body:some Scene {
        Window("Relay",id:"relay") {
            Root().environmentObject(model)
                .navigationTitle(Text(verbatim:model.active?.displayName ?? "Relay"))
                .environment(\.chrome,model.chrome)
                .environment(\.locale,Locale(identifier:LanguageSettings.shared.current.rawValue))
                .preferredColorScheme(model.theme.dark ? .dark:.light)
                .onAppear { delegate.model=model }
        }
        .defaultSize(width:1120,height:742)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after:.appInfo) {
                Button(tr("Check for Updates…")){updates.check()}.disabled(!updates.ready || model.sheet != nil)
            }
            CommandGroup(replacing:.appSettings) {
                Button(tr("Settings…")){runMainCommand{model.sheet = .prefs}}.keyboardShortcut(",").disabled(model.sheet != nil)
            }
            CommandGroup(replacing:.newItem) {
                Button(tr("New Local Terminal")){runMainCommand{model.openLocal()}}.keyboardShortcut("t",modifiers:[.command,.shift]).disabled(model.sheet != nil)
                Button(tr("Add Server…")){runMainCommand{model.sheet = .add}}.keyboardShortcut("n").disabled(model.sheet != nil)
                Button(tr("New Session…")){runMainCommand{model.sheet = .create}}.keyboardShortcut("t").disabled(model.sheet != nil || model.active?.isLocal==true || model.inventory == nil || model.busy)
                Button(tr("Connect Directly")){runMainCommand{model.direct()}}.keyboardShortcut("d",modifiers:[.command,.shift]).disabled(model.sheet != nil || model.selected == nil || model.active?.isLocal==true)
            }
            CommandMenu(tr("Terminal")) {
                Button(tr("Find…")){runMainCommand{model.active?.find(.showFindInterface)}}.keyboardShortcut("f")
                    .disabled(model.active==nil || model.sheet != nil)
                Button(tr("Use Selection for Find")){runMainCommand{model.active?.find(.setSearchString)}}.keyboardShortcut("e")
                    .disabled(model.active==nil || model.sheet != nil)
                Button(tr("Find Next")){runMainCommand{model.active?.find(.nextMatch)}}.keyboardShortcut("g")
                    .disabled(model.active==nil || model.sheet != nil)
                Button(tr("Find Previous")){runMainCommand{model.active?.find(.previousMatch)}}.keyboardShortcut("g",modifiers:[.command,.shift])
                    .disabled(model.active==nil || model.sheet != nil)
                Button(tr("Close Find")){runMainCommand{model.active?.find(.hideFindInterface)}}.keyboardShortcut("f",modifiers:[.command,.shift])
                    .disabled(model.active==nil || model.sheet != nil)
            }
            CommandMenu(tr("Workspace")) {
                Button(tr("Keyboard Shortcuts…")){runMainCommand{model.sheet = .shortcuts}}.keyboardShortcut("/").disabled(model.sheet != nil)
                Button(tr("Refresh Sessions")){runMainCommand{model.refresh()}}.keyboardShortcut("r").disabled(model.sheet != nil || model.active != nil || model.selected == nil || model.busy)
                Button(tr("Select Server")){runMainCommand{model.showServers()}}.keyboardShortcut("k").disabled(model.sheet != nil)
                Button(tr("Toggle Sidebar")){runMainCommand{model.sidebar.toggle()}}.keyboardShortcut("s",modifiers:[.command,.control]).disabled(model.sheet != nil)
                Button(tr("Back to Sessions")){runMainCommand{model.back()}}.keyboardShortcut("[").disabled(model.sheet != nil)
                Button(model.active?.isLocal==true ? tr("Close Local Terminal"):tr("Disconnect Current Session")){runMainCommand{if let c=model.active {model.close(c)}}}.keyboardShortcut("w",modifiers:[.command,.shift]).disabled(model.sheet != nil || model.active==nil)
                Divider()
                Button(tr("Previous Terminal")){runMainCommand{model.navigate(-1)}}.keyboardShortcut("[",modifiers:[.command,.shift]).disabled(model.sheet != nil)
                Button(tr("Next Terminal")){runMainCommand{model.navigate(1)}}.keyboardShortcut("]",modifiers:[.command,.shift]).disabled(model.sheet != nil)
                Divider()
                Button(tr("Next Terminal Tab")){runMainCommand{model.navigate(1)}}.keyboardShortcut(.tab,modifiers:.control).disabled(model.sheet != nil)
                Button(tr("Previous Terminal Tab")){runMainCommand{model.navigate(-1)}}.keyboardShortcut(.tab,modifiers:[.control,.shift]).disabled(model.sheet != nil)
                Menu(tr("Switch to Terminal")) {
                    ForEach(1...9,id:\.self) { number in
                        Button(number==9 ? tr("Last Terminal"):tr("Terminal {0}", number)){runMainCommand{model.jump(number)}}
                            .keyboardShortcut(KeyEquivalent(Character(String(number))))
                            .disabled(model.sheet != nil || (number==9 ? model.consoles.isEmpty:model.consoles.count<number))
                    }
                }
                Divider()
                Button(tr("Increase Text Size")){runMainCommand{model.zoom(1)}}.keyboardShortcut("=").disabled(model.sheet != nil)
                Button(tr("Decrease Text Size")){runMainCommand{model.zoom(-1)}}.keyboardShortcut("-").disabled(model.sheet != nil)
                Button(tr("Actual Size")){runMainCommand{model.fontSize=14}}.keyboardShortcut("0").disabled(model.sheet != nil)
            }
        }
    }
}

final class AppDelegate:NSObject,NSApplicationDelegate {
    var model:Workspace?
    func applicationDidFinishLaunching(_ notification:Notification) {
        PreviewCache.start()
        NSApp.appearance=NSAppearance(named:TerminalTheme.saved().dark ? .darkAqua:.aqua)
        RelayUpdates.shared.start()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if model?.consoles.contains(where:{$0.item.kind == .plain && !$0.ended}) == true {
            let alert=NSAlert()
            alert.messageText=tr("Quit and close temporary terminals?")
            alert.informativeText=tr("Local and direct SSH tasks may stop. Persistent remote sessions will remain.")
            alert.addButton(withTitle:tr("Cancel"));alert.addButton(withTitle:tr("Quit"))
            if alert.runModal() != .alertSecondButtonReturn {return .terminateCancel}
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification:Notification) {
        AskPassBroker.shared.stop()
        guard let model else {return}
        model.previewFeed.stop()
        model.recovery?.shutdown()
        for c in model.consoles {c.stop()}
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool {true}
}

struct ActionStyle: ButtonStyle {
    @Environment(\.chrome) private var chrome
    var primary=false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.medium)).padding(.horizontal,14).frame(height:34)
            .foregroundStyle(primary ? chrome.surface:chrome.ink)
            .background(primary ? chrome.ink:chrome.card,in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(chrome.ink.opacity(primary ? 0:0.15)))
            .opacity(configuration.isPressed ? 0.66:1)
    }
}
struct Tool:View {
    @Environment(\.chrome) private var chrome
    var icon:String
    var label:String
    var action:()->Void
    @State private var hover=false
    init(_ icon:String,_ label:String,_ action:@escaping ()->Void) {
        self.icon=icon;self.label=label;self.action=action
    }
    var body:some View {
        Button(action:action) { Image(systemName:icon).font(.system(size:14,weight:.medium)).frame(width:29,height:29)
            .background(chrome.ink.opacity(hover ? 0.06:0),in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label).help(label).onHover{hover=$0}
    }
}

struct Root:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @State private var initial=true
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        HStack(spacing:0) {
            if m.sidebar { Sidebar().frame(width:248)
                Rectangle().fill(chrome.line).frame(width:1)
            }
            VStack(spacing:0) {
                HStack(spacing:8) {
                    if !m.sidebar { Tool("sidebar.left",tr("Show Sidebar")){m.sidebar=true}.padding(.leading,74) }
                    if let c=m.active {
                        Tool("chevron.left",tr("Back to Sessions  ⌃ Esc")){m.back()}
                        Button(c.isLocal ? tr("This Mac"):m.selected?.name ?? c.host.name){m.back()}.buttonStyle(.plain).foregroundStyle(chrome.quiet)
                        Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Text(verbatim:c.displayName).fontWeight(.medium).help(c.displayName)
                    } else {
                        Image(systemName:"server.rack").foregroundStyle(chrome.quiet)
                        Text(tr("Servers")).foregroundStyle(chrome.quiet)
                        if let h=m.selected {
                            Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            Text(h.custom ? h.name:h.id).fontWeight(.medium)
                        }
                    }
                    Spacer()
                    Tool("keyboard",tr("Keyboard Shortcuts  ⌘ /")){m.sheet = .shortcuts}
                    ThemePicker()
                    if m.active==nil,let h=m.selected {
                        Tool(m.pinned.contains(h.id) ? "pin.fill":"pin",m.pinned.contains(h.id) ? tr("Unpin"):tr("Pin Server")){m.pin(h)}
                        Tool("arrow.clockwise",tr("Refresh Sessions")){m.refresh()}.disabled(m.busy)
                        Tool("pencil",tr("Edit Server")){m.edit(h)}
                    }
                }.lineLimit(1).foregroundStyle(chrome.ink).padding(.horizontal,18).frame(height:54)
                    .background(chrome.surface.opacity(m.chromeAlpha))
                if m.active != nil || m.selected != nil {
                    ZStack {
                        if let c=m.active {
                            ConsoleScreen(c:c).id(c.id)
                                .transition(.opacity)
                        } else if let host=m.selected {
                            Overview(host:host).id(host.id).transition(.opacity)
                                .background(chrome.surface.opacity(m.chromeAlpha))
                        }
                    }.animation(reduced ? nil:.easeOut(duration:0.16),value:m.active?.id)
                } else {
                    VStack {
                        Spacer()
                        ContentUnavailableView(tr("Open Terminal"),systemImage:"terminal",description:Text(tr("Start a local terminal or add a server to connect remotely.")))
                        HStack {
                            Button(tr("New Local Terminal")){m.openLocal()}.buttonStyle(ActionStyle(primary:true))
                            Button(tr("Add Server")){m.sheet = .add}.buttonStyle(ActionStyle())
                        }
                        Spacer()
                    }.frame(maxWidth:.infinity,maxHeight:.infinity).background(chrome.surface.opacity(m.chromeAlpha))
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).foregroundStyle(chrome.ink)
        }.background(WindowBackdrop(glass:m.glass,opacity:m.backgroundOpacity,dark:m.theme.dark,solidColor:TerminalTheme.rgb(m.chrome.surfaceRGB)).ignoresSafeArea())
        .frame(minWidth:870,minHeight:570).ignoresSafeArea(.container,edges:.top)
        .tint(chrome.brand)
        .modifier(SessionAlerts())
        .onAppear {
            guard initial else {return}
            initial=false
            m.startRecovery()
            if m.active==nil,m.selected != nil {m.refresh()}
        }
        .sheet(item:$m.sheet,onDismiss:m.finishPresentation){ kind in
            Group {
                switch kind {
                case .add: HostForm()
                case .edit: HostForm(initial:m.editor)
                case .prefs: Preferences()
                case .shortcuts: ShortcutGuide()
                case .create: CreateForm()
                }
            }.environmentObject(m).environment(\.chrome,m.chrome)
                .foregroundStyle(m.chrome.ink).background(m.chrome.surface)
                .preferredColorScheme(m.theme.dark ? .dark:.light)
        }
        .alert(m.closing?.isLocal==true ? tr("Close local terminal?"):tr("Disconnect direct SSH session?"),isPresented:Binding(get:{m.closing != nil},set:{if !$0 {m.closing=nil}}),presenting:m.closing){ c in
            Button(tr("Cancel"),role:.cancel){}
            Button(c.isLocal ? tr("Close"):tr("Disconnect"),role:.destructive){m.close(c,force:true)}
        } message:{ c in Text(c.isLocal ? tr("Local tasks may stop and cannot be resumed once closed."):tr("Disconnecting may end remote programs in this temporary session.")) }
        .alert(tr("Remove this server?"),isPresented:Binding(get:{m.removal != nil},set:{if !$0 {m.removal=nil}}),presenting:m.removal){ h in
            Button(tr("Cancel"),role:.cancel){}
            Button(tr("Remove"),role:.destructive){m.delete(h)}
        } message:{_ in Text(tr("Only the Relay entry will be removed. The server and open connections are unaffected."))}
    }
}
