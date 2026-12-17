import SwiftUI
import AppKit

@main enum Entry {
    @MainActor static func main() {
        if let id=ProcessInfo.processInfo.environment["RELAY_ASK_ID"] {LoginStore.askPass(id)}
        RelayApp.main()
    }
}
struct RelayApp: App {
    @StateObject var model = Workspace()
    @ObservedObject private var updates=RelayUpdates.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body:some Scene {
        Window("Relay",id:"relay") {
            Root().environmentObject(model)
                .navigationTitle(Text(verbatim:model.active?.displayName ?? "Relay"))
                .environment(\.chrome,model.chrome)
                .preferredColorScheme(model.theme.dark ? .dark:.light)
                .onAppear { delegate.model=model }
        }
        .defaultSize(width:1120,height:742)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after:.appInfo) {
                Button("检查更新…"){updates.check()}.disabled(!updates.ready || model.sheet != nil)
            }
            CommandGroup(replacing:.appSettings) {
                Button("偏好设置…"){model.sheet = .prefs}.keyboardShortcut(",")
            }
            CommandGroup(replacing:.newItem) {
                Button("新建本地终端"){model.openLocal()}.keyboardShortcut("t",modifiers:[.command,.shift]).disabled(model.sheet != nil)
                Button("添加服务器…"){model.sheet = .add}.keyboardShortcut("n")
                Button("新建会话…"){model.sheet = .create}.keyboardShortcut("t").disabled(model.active?.isLocal==true || model.inventory == nil || model.busy)
                Button("直接连接"){model.direct()}.keyboardShortcut("d",modifiers:[.command,.shift]).disabled(model.selected == nil || model.active?.isLocal==true)
            }
            CommandMenu("终端") {
                Button("查找…"){model.active?.find(.showFindInterface)}.keyboardShortcut("f")
                    .disabled(model.active==nil || model.sheet != nil)
                Button("使用选中文字查找"){model.active?.find(.setSearchString)}.keyboardShortcut("e")
                    .disabled(model.active==nil || model.sheet != nil)
                Button("查找下一处"){model.active?.find(.nextMatch)}.keyboardShortcut("g")
                    .disabled(model.active==nil || model.sheet != nil)
                Button("查找上一处"){model.active?.find(.previousMatch)}.keyboardShortcut("g",modifiers:[.command,.shift])
                    .disabled(model.active==nil || model.sheet != nil)
                Button("关闭查找"){model.active?.find(.hideFindInterface)}.keyboardShortcut("f",modifiers:[.command,.shift])
                    .disabled(model.active==nil || model.sheet != nil)
            }
            CommandMenu("工作区") {
                Button("快捷键速查…"){model.sheet = .shortcuts}.keyboardShortcut("/").disabled(model.sheet != nil)
                Button("刷新会话"){model.refresh()}.keyboardShortcut("r").disabled(model.active != nil || model.selected == nil || model.busy)
                Button("选择服务器"){model.showServers()}.keyboardShortcut("k")
                Button("显示或隐藏侧栏"){model.sidebar.toggle()}.keyboardShortcut("s",modifiers:[.command,.control])
                Button("返回会话"){model.back()}.keyboardShortcut("[")
                Button(model.active?.isLocal==true ? "关闭本地终端":"断开当前连接"){if let c=model.active {model.close(c)}}.keyboardShortcut("w",modifiers:[.command,.shift]).disabled(model.active==nil)
                Divider()
                Button("上一个终端"){model.navigate(-1)}.keyboardShortcut("[",modifiers:[.command,.shift])
                Button("下一个终端"){model.navigate(1)}.keyboardShortcut("]",modifiers:[.command,.shift])
                Divider()
                Button("下一个终端标签"){model.navigate(1)}.keyboardShortcut(.tab,modifiers:.control)
                Button("上一个终端标签"){model.navigate(-1)}.keyboardShortcut(.tab,modifiers:[.control,.shift])
                Menu("切换到终端") {
                    ForEach(1...9,id:\.self) { number in
                        Button(number==9 ? "最后一个终端":"第 \(number) 个终端"){model.jump(number)}
                            .keyboardShortcut(KeyEquivalent(Character(String(number))))
                            .disabled(number==9 ? model.consoles.isEmpty:model.consoles.count<number)
                    }
                }
                Divider()
                Button("放大文字"){model.zoom(1)}.keyboardShortcut("=")
                Button("缩小文字"){model.zoom(-1)}.keyboardShortcut("-")
                Button("实际大小"){model.fontSize=14}.keyboardShortcut("0")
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
            alert.messageText="退出并关闭临时终端？"
            alert.informativeText="本地终端和普通 SSH 中的任务可能随之结束。远端持久会话会保留。"
            alert.addButton(withTitle:"取消");alert.addButton(withTitle:"退出")
            if alert.runModal() != .alertSecondButtonReturn {return .terminateCancel}
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification:Notification) {
        guard let model else {return}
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
                    if !m.sidebar { Tool("sidebar.left","显示侧栏"){m.sidebar=true}.padding(.leading,74) }
                    if let c=m.active {
                        Tool("chevron.left","返回会话  ⌃ Esc"){m.back()}
                        Button(c.isLocal ? c.host.name:m.selected?.name ?? c.host.name){m.back()}.buttonStyle(.plain).foregroundStyle(chrome.quiet)
                        Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Text(verbatim:c.displayName).fontWeight(.medium).help(c.displayName)
                    } else {
                        Image(systemName:"server.rack").foregroundStyle(chrome.quiet)
                        Text("服务器").foregroundStyle(chrome.quiet)
                        if let h=m.selected {
                            Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            Text(h.custom ? h.name:h.id).fontWeight(.medium)
                        }
                    }
                    Spacer()
                    Tool("keyboard","快捷键速查  ⌘ /"){m.sheet = .shortcuts}
                    ThemePicker()
                    if m.active==nil,let h=m.selected {
                        Tool(m.pinned.contains(h.id) ? "pin.fill":"pin",m.pinned.contains(h.id) ? "取消置顶":"置顶服务器"){m.pin(h)}
                        Tool("arrow.clockwise","刷新会话"){m.refresh()}.disabled(m.busy)
                        Tool("pencil","编辑服务器"){m.edit(h)}
                    }
                }.lineLimit(1).foregroundStyle(chrome.ink).padding(.horizontal,18).frame(height:54)
                if m.active != nil || m.selected != nil {
                    ZStack {
                        if let c=m.active {
                            ConsoleScreen(c:c).id(c.id)
                                .transition(.opacity)
                        } else if let host=m.selected {
                            Overview(host:host).id(host.id).transition(.opacity)
                        }
                    }.animation(reduced ? nil:.easeOut(duration:0.16),value:m.active?.id)
                } else {
                    Spacer()
                    ContentUnavailableView("打开终端",systemImage:"terminal",description:Text("可直接使用本机，或添加服务器进行远程连接。"))
                    HStack {
                        Button("新建本地终端"){m.openLocal()}.buttonStyle(ActionStyle(primary:true))
                        Button("添加服务器"){m.sheet = .add}.buttonStyle(ActionStyle())
                    }
                    Spacer()
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).foregroundStyle(chrome.ink).background(chrome.surface)
        }.frame(minWidth:870,minHeight:570).ignoresSafeArea(.container,edges:.top)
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
        .alert(m.closing?.isLocal==true ? "关闭本地终端？":"断开普通 SSH 连接？",isPresented:Binding(get:{m.closing != nil},set:{if !$0 {m.closing=nil}}),presenting:m.closing){ c in
            Button("取消",role:.cancel){}
            Button(c.isLocal ? "关闭":"断开",role:.destructive){m.close(c,force:true)}
        } message:{ c in Text(c.isLocal ? "本机正在运行的任务可能结束，关闭后无法恢复。":"这条连接没有保活，直接断开可能使远端程序退出。") }
        .alert("移除这台服务器？",isPresented:Binding(get:{m.removal != nil},set:{if !$0 {m.removal=nil}}),presenting:m.removal){ h in
            Button("取消",role:.cancel){}
            Button("移除",role:.destructive){m.delete(h)}
        } message:{_ in Text("只从 Relay 移除，服务器和已打开的连接不受影响。")}
    }
}
