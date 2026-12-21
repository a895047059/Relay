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
                        Button{m.sheet = .create} label:{ Label(tr("New Session"),systemImage:"plus") }.buttonStyle(ActionStyle(primary:true)).disabled(m.busy)
                    } else if !m.busy {
                        Button {m.refresh()}label:{ Label(tr("Load Sessions"),systemImage:"arrow.clockwise") }.buttonStyle(ActionStyle(primary:true))
                    }
                    Button {m.direct()}label:{ Label(tr("Connect Directly"),systemImage:"terminal") }.buttonStyle(ActionStyle())
                }.padding(.top,18)
                HStack {
                    Text(tr("Remote Sessions")).font(.system(size:16,weight:.semibold))
                    if let list=m.inventory { Text(String(list.entries.count)).font(.system(size:13)).foregroundStyle(chrome.quiet) }
                    Spacer()
                    if !m.busy,m.inventory != nil,!m.problem.isEmpty {
                        Button(tr("Refresh failed. Try again.")){m.refresh()}.buttonStyle(.plain)
                            .foregroundStyle(.orange).help(m.problem)
                    }
                    if m.busy { ProgressView().controlSize(.small) }
                    Picker(tr("View"),selection:$cards) {
                        Image(systemName:"square.grid.2x2").accessibilityLabel(tr("Cards")).tag(true)
                        Image(systemName:"list.bullet").accessibilityLabel(tr("List")).tag(false)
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
                    let message = m.busy ? tr("Loading sessions…"):(!m.problem.isEmpty ? m.problem:m.inventory == nil ? tr("Load sessions or sign in to the server directly."):tr("No persistent sessions yet. Create one to resume work after closing the window."))
                    Text(message).foregroundStyle(chrome.quiet).padding(.vertical,28).fixedSize(horizontal:false,vertical:true)
                }
                if m.inventory != nil {
                    HStack(alignment:.top,spacing:7) {
                        Image(systemName:"info.circle")
                        Text(tr("Persistent sessions stay on the server after disconnection. Use a direct connection for quick tasks.")).fixedSize(horizontal:false,vertical:true)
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
                        Text(opened ? tr("Open here"):entry.connected ? tr("Attached"):tr("Detached"))
                    }.font(.caption).foregroundStyle(chrome.quiet)
                }
                HStack(spacing:5) {
                    Text(opened ? tr("Switch"):entry.connected ? tr("Attach"):tr("Open"))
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
                Text(c.connectionLabel).foregroundStyle(chrome.quiet).lineLimit(1).truncationMode(.tail)
                if !c.info.isEmpty {
                    Text(c.info).foregroundStyle(chrome.quiet).lineLimit(1).truncationMode(.middle).help(c.info)
                    if c.pendingPaths != nil && !c.ended {Button(tr("Insert Path")){c.insertPaths()}.lineLimit(1).fixedSize(horizontal:true,vertical:false)}
                    Tool("xmark",tr("Dismiss")){c.info="";c.pendingPaths=nil}
                } else if !c.subtitle.isEmpty {
                    Text(verbatim:c.subtitle).foregroundStyle(chrome.quiet).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:5)
                Button {c.frameFocus()} label:{
                    Text(c.frameSelected ? tr("Esc to return"):tr("Select border")).font(.system(size:12,weight:.medium)).lineLimit(1)
                }.buttonStyle(.plain).foregroundStyle(c.frameSelected ? chrome.brand:chrome.quiet)
                    .fixedSize(horizontal:true,vertical:false)
                    .help(tr("Press ⌃ Esc to go back, or click the border and press Esc. Type to continue."))
                if c.ended || c.waiting && c.item.kind != .plain {
                    Button(c.isLocal ? tr("Reopen"):tr("Reconnect")){m.reconnect(c)}.buttonStyle(.borderedProminent)
                        .lineLimit(1).fixedSize(horizontal:true,vertical:false)
                } else {
                    Button{c.answer()}label:{Label(c.question ? tr("Awaiting reply"):tr("View Question"),systemImage:c.question ? "questionmark.bubble.fill":"questionmark.bubble").lineLimit(1)}
                        .buttonStyle(.bordered).tint(c.question ? chrome.brand:chrome.quiet)
                        .fixedSize(horizontal:true,vertical:false)
                        .help(tr("Send Alt + ↑ to open pending Codex questions"))
                    Tool(c.localSelection ? "selection.pin.in.out":"character.cursor.ibeam",c.localSelection ? tr("Restore mouse interaction"):tr("Select text with the mouse or hold Shift and drag")){c.toggleSelect()}
                        .foregroundStyle(c.localSelection ? chrome.brand:chrome.ink)
                    Tool("folder",c.isLocal ? tr("Browse the current local folder"):tr("Browse remote files. Click a path to preview or download.")){c.openFiles()}
                    Tool(c.isLocal ? "paperclip":"square.and.arrow.up",c.isLocal ? tr("Insert local file path"):tr("Upload files and copy remote paths")){c.chooseFile()}.disabled(c.sending)
                    Tool("minus.magnifyingglass",tr("Decrease Text Size")){m.zoom(-1)}
                    Tool("plus.magnifyingglass",tr("Increase Text Size")){m.zoom(1)}
                }
                Tool("xmark.circle",c.isLocal ? tr("Close Local Terminal"):c.ended ? tr("Close Terminal"):tr("Disconnect")){m.close(c)}
            }.lineLimit(1).font(.system(size:12)).padding(.horizontal,18).frame(height:44)
                .background(chrome.surface.opacity(m.chromeAlpha).contentShape(Rectangle()).onTapGesture{c.focus()})
            if !c.unlockNotice.isEmpty && !c.ended {
                HStack(spacing:8) {
                    Image(systemName:"key")
                    Text(c.unlockNotice)
                    Spacer()
                    Tool("xmark",tr("Dismiss keychain notice")){c.unlockNotice=""}
                }.font(.caption).foregroundStyle(chrome.quiet).padding(.horizontal,18).background(chrome.fog.opacity(m.sidebarAlpha))
            }
            if c.localSelection {
                HStack {
                    Button(tr("Selecting text · Restore mouse interaction")){c.toggleSelect()}
                    Spacer()
                }.font(.caption).padding(.horizontal,20).padding(.vertical,5).background(chrome.fog.opacity(m.sidebarAlpha))
            }
            let frameBorder=c.frameSelected ? chrome.brand:(m.isTranslucent ? chrome.ink.opacity(m.theme.dark ? 0.18:0.12):chrome.line)
            TerminalPanel(console:c,size:m.fontSize,fontFamily:m.fontFamily,lineHeight:m.lineHeight,
                          background:TerminalTheme.rgb(m.theme.bg),opacity:m.effectiveTerminalOpacity,
                          padding:m.terminalPadding,back:{if m.active===c {m.back()}})
                .overlay {
                    if !c.ended {UploadOverlay(meter:c.uploadMeter,terminal:c.terminal,topInset:m.terminalPadding.inset.height)}
                }
                .overlay(RoundedRectangle(cornerRadius:9,style:.continuous).strokeBorder(frameBorder,lineWidth:c.frameSelected ? 2:1).allowsHitTesting(false))
                .padding(.horizontal,9).padding(.bottom,9)
                .background {
                    TerminalFrameCutout(cornerRadius:9,horizontal:9,bottom:9)
                        .fill(chrome.surface.opacity(m.chromeAlpha),style:FillStyle(eoFill:true))
                }
        }
    }
}

/// Fills only the 9pt frame around the rounded terminal box so the terminal itself sits directly over WindowBackdrop with zero double-alpha.
private struct TerminalFrameCutout: Shape {
    let cornerRadius:CGFloat
    let horizontal:CGFloat
    let bottom:CGFloat
    func path(in rect:CGRect)->Path {
        var path=Path()
        path.addRect(rect)
        let inner=CGRect(x:rect.minX+horizontal,y:rect.minY,
                         width:max(0,rect.width-horizontal*2),height:max(0,rect.height-bottom))
        if inner.width > 0 && inner.height > 0 {
            path.addRoundedRect(in:inner,cornerSize:CGSize(width:cornerRadius,height:cornerRadius),style:.continuous)
        }
        return path
    }
}
