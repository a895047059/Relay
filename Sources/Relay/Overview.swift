import SwiftUI

struct Overview:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    let host:Host
    @AppStorage("sessionCards") var cards=true
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:16) {
                    Image(systemName:host.id.contains("macmini") ? "macmini":"server.rack")
                        .font(.system(size:27,weight:.medium)).foregroundStyle(chrome.brand)
                        .frame(width:58,height:58).background(chrome.brand.opacity(0.09),in:RoundedRectangle(cornerRadius:16))
                    VStack(alignment:.leading,spacing:6) {
                        Text(host.name).font(.system(size:24,weight:.semibold)).lineLimit(2)
                        HStack(spacing:7) {
                            Text(host.endpoint).font(.system(size:12,design:.monospaced)).textSelection(.enabled)
                            if let inv=m.inventory {
                                Circle().fill(chrome.jade).frame(width:6,height:6)
                                Text(inv.platform.hasPrefix("macos") ? "macOS":inv.platform.hasPrefix("linux") ? "Linux":inv.platform).font(.caption)
                            }
                        }.foregroundStyle(chrome.quiet)
                    }
                    Spacer()
                }
                HStack(spacing:10) {
                    if m.inventory != nil {
                        Button{m.sheet = .create} label:{ Label("新建会话",systemImage:"plus") }.buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
                    } else if !m.busy {
                        Button {m.refresh()}label:{ Label("读取会话",systemImage:"arrow.clockwise") }.buttonStyle(ActionStyle(primary:true))
                    }
                    Button {m.direct()}label:{ Label("直接连接",systemImage:"terminal") }.buttonStyle(ActionStyle())
                }.padding(.top,18)
                HStack {
                    Text("远程会话").font(.system(size:16,weight:.semibold))
                    if let list=m.inventory { Text(String(list.entries.count)).font(.system(size:13)).foregroundStyle(chrome.quiet) }
                    Spacer()
                    if !m.busy,m.inventory != nil,!m.problem.isEmpty {
                        Button("刷新失败，重试"){m.refresh()}.buttonStyle(.plain)
                            .foregroundStyle(.orange).help(m.problem)
                    }
                    if m.busy { ProgressView().controlSize(.small) }
                    Picker("视图",selection:$cards) {
                        Image(systemName:"square.grid.2x2").accessibilityLabel("卡片").tag(true)
                        Image(systemName:"list.bullet").accessibilityLabel("列表").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().frame(width:84)
                }.padding(.top,28).padding(.bottom,12)
                if !cards {Divider()}
                if let list=m.inventory, !list.entries.isEmpty {
                    if cards {
                        CardGrid(host:host,entries:list.entries)
                    } else {
                        ForEach(list.entries) { entry in
                            SessionRow(host:host,entry:entry)
                                .modifier(SessionOptions(target:.init(host:host,entry:entry),card:false))
                            Divider()
                        }
                    }
                } else {
                    let message = m.busy ? "正在读取会话…":(!m.problem.isEmpty ? m.problem:m.inventory == nil ? "读取会话，或直接登录服务器。":"还没有持久会话。新建后，关掉窗口也可以再接回来。")
                    Text(message).foregroundStyle(chrome.quiet).padding(.vertical,28).fixedSize(horizontal:false,vertical:true)
                }
                if m.inventory != nil {
                    HStack(alignment:.top,spacing:7) {
                        Image(systemName:"info.circle")
                        Text("持久会话断开后仍留在服务器上。直接连接适合临时操作。").fixedSize(horizontal:false,vertical:true)
                    }.font(.system(size:12)).foregroundStyle(chrome.quiet).padding(.top,20)
                }
            }.foregroundStyle(chrome.ink).frame(maxWidth:1350,alignment:.leading).padding(.horizontal,32).padding(.top,20).padding(.bottom,42).frame(maxWidth:.infinity)
        }
    }
}
private struct SessionRow:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    let host:Host
    let entry:RemoteSession
    @State private var hover=false
    var body:some View {
        let presented=m.presented(entry,on:host)
        let opened=m.consoles.contains(where:{$0.item.id==entry.id && $0.host.sameDestination(as:host) && !$0.ended})
        Button {m.open(host,entry)} label:{
            HStack(spacing:13) {
                Image(systemName:entry.program=="codex" ? "chevron.left.forwardslash.chevron.right":"terminal")
                    .font(.system(size:15,weight:.medium)).frame(width:35,height:35).background(chrome.fog,in:RoundedRectangle(cornerRadius:9))
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:presented.displayName).help(presented.displayName).font(.system(size:14,weight:.medium)).lineLimit(1)
                    Text(presented.detail).font(.system(size:12)).foregroundStyle(chrome.quiet)
                }
                Spacer()
                if !entry.instance.isEmpty || entry.kind == .tmux || opened {
                    HStack(spacing:6) {
                        Circle().fill(opened || entry.connected ? chrome.jade:chrome.quiet.opacity(0.5)).frame(width:6,height:6)
                        Text(opened ? "本机打开中":entry.connected ? "已有连接":"已分离")
                    }.font(.caption).foregroundStyle(chrome.quiet)
                }
                HStack(spacing:5) {
                    Text(opened ? "切换":entry.connected ? "接入":"打开")
                    Image(systemName:"arrow.up.right").font(.system(size:11,weight:.medium))
                }.frame(width:68,height:29).background(hover ? chrome.brand.opacity(0.085):chrome.fog,in:RoundedRectangle(cornerRadius:8))
                    .foregroundStyle(hover ? chrome.brand:chrome.ink)
            }.padding(.trailing,40).frame(height:72).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}
    }
}

struct ConsoleScreen:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @ObservedObject var c:Console
    var body:some View {
        VStack(spacing:0) {
            Divider()
            HStack(spacing:10) {
                Circle().fill(c.ended ? Color.gray:c.connected ? chrome.jade:Color.orange).frame(width:7,height:7)
                Text(c.connectionLabel).foregroundStyle(chrome.quiet)
                if !c.info.isEmpty {
                    Text(c.info).foregroundStyle(chrome.quiet).lineLimit(1).truncationMode(.middle).help(c.info)
                    if c.pendingPaths != nil && !c.ended {Button("插入路径"){c.insertPaths()}.fixedSize()}
                    Tool("xmark","收起提示"){c.info="";c.pendingPaths=nil}
                } else if !c.subtitle.isEmpty {
                    Text(verbatim:c.subtitle).foregroundStyle(chrome.quiet).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:5)
                Button {c.frameFocus()} label:{
                    Text(c.frameSelected ? "Esc 返回会话":"选中边框").font(.system(size:12,weight:.medium))
                }.buttonStyle(.plain).foregroundStyle(c.frameSelected ? chrome.brand:chrome.quiet)
                    .help("按 ⌃ Esc 直接返回，或先点边框再按 Esc。直接打字可继续输入。")
                if c.ended || c.waiting && c.item.kind != .plain {
                    Button(c.isLocal ? "重新打开":"重新连接"){m.reconnect(c)}.buttonStyle(.borderedProminent)
                } else {
                    Button{c.answer()}label:{Label(c.question ? "等待回复":"查看提问",systemImage:c.question ? "questionmark.bubble.fill":"questionmark.bubble")}
                        .buttonStyle(.bordered).tint(c.question ? chrome.brand:chrome.quiet)
                        .help("向当前终端发送 Alt + ↑，用于打开 Codex 待答问题")
                    if c.isLocal || c.item.kind != .plain {
                        Tool(c.nativeInput ? "text.bubble":"text.bubble.fill",c.nativeInput ? "启用 Codex 草稿框":"切换到原生终端输入，保留草稿"){
                            c.nativeInput.toggle();c.surround?.syncPrompt();c.focus()
                        }.foregroundStyle(c.promptVisible ? chrome.brand:chrome.quiet)
                    }
                    Tool(c.localSelection ? "selection.pin.in.out":"character.cursor.ibeam",c.localSelection ? "恢复应用鼠标操作":"切换为鼠标选字，也可按住 Shift 拖选"){c.toggleSelect()}
                        .foregroundStyle(c.localSelection ? chrome.brand:chrome.ink)
                    Tool("folder",c.isLocal ? "浏览本机当前目录":"浏览远端文件，点击路径可预览或下载"){c.openFiles()}
                    Tool(c.isLocal ? "paperclip":"square.and.arrow.up",c.isLocal ? "插入本机文件路径":"上传文件并复制远端路径"){c.chooseFile()}.disabled(c.sending)
                    Tool("minus.magnifyingglass","缩小文字"){m.zoom(-1)}
                    Tool("plus.magnifyingglass","放大文字"){m.zoom(1)}
                }
                Tool("xmark.circle",c.isLocal ? "关闭本地终端":c.ended ? "关闭终端":"断开连接"){m.close(c)}
            }.font(.system(size:12)).padding(.horizontal,18).frame(height:44)
                .background(chrome.surface.contentShape(Rectangle()).onTapGesture{c.focus()})
            if !c.unlockNotice.isEmpty && !c.ended {
                HStack(spacing:8) {
                    Image(systemName:"key")
                    Text(c.unlockNotice)
                    Spacer()
                    Tool("xmark","收起钥匙串提示"){c.unlockNotice=""}
                }.font(.caption).foregroundStyle(chrome.quiet).padding(.horizontal,18).background(chrome.fog)
            }
            if c.localSelection {
                HStack {
                    Button("正在选字 · 恢复鼠标交互"){c.toggleSelect()}
                    Spacer()
                }.font(.caption).padding(.horizontal,20).padding(.vertical,5).background(chrome.fog)
            }
            TerminalPanel(console:c,size:m.fontSize,back:{if m.active===c {m.back()}})
                .background(m.theme.background)
                .overlay {
                    if !c.ended && !c.promptVisible {UploadOverlay(meter:c.uploadMeter,terminal:c.terminal)}
                }
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(c.frameSelected ? chrome.brand:chrome.line,lineWidth:c.frameSelected ? 2:1).allowsHitTesting(false))
                .clipShape(RoundedRectangle(cornerRadius:9)).padding(.horizontal,9).padding(.bottom,9)
        }
    }
}
