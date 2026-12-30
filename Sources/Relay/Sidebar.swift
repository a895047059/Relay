import SwiftUI

struct Sidebar:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @State private var query=""
    @FocusState private var searching:Bool
    var body:some View {
        let _ = query.isEmpty ? 0 : m.sidebarSignals.titleRevision
        let groups=m.openServers(search:query)
        VStack(spacing:0) {
            HStack {
                Spacer()
                Tool("sidebar.left",tr("Hide Sidebar")){m.sidebar=false}
                Tool("plus",tr("Add Server")){m.sheet = .add}
            }.padding(.horizontal,12).frame(height:54)
            HStack(spacing:6) {
                Image(systemName:"magnifyingglass").font(.system(size:12))
                TextField(tr("Search open sessions"),text:$query).textFieldStyle(.plain).font(.system(size:12)).focused($searching)
                    .onSubmit {
                        if let c=groups.flatMap(\.sessions).first {query="";searching=false;m.activate(c)}
                    }
                if !query.isEmpty {
                    Button{query=""}label:{Image(systemName:"xmark.circle.fill").font(.system(size:11))}.buttonStyle(.plain)
                        .accessibilityLabel(tr("Clear Search"))
                }
            }.foregroundStyle(chrome.quiet).padding(.horizontal,9).frame(height:30)
                .background(chrome.ink.opacity(m.isTranslucent ? 0.065:0.042),in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(chrome.ink.opacity(m.isTranslucent ? 0.09:0),lineWidth:0.75))
                .padding(.horizontal,12).padding(.bottom,10)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:11) {
                    ForEach(groups) { group in
                        ServerSection(group:group,searching:!query.isEmpty){query="";searching=false}
                    }
                    if groups.isEmpty {
                        VStack(spacing:10) {
                            Text(query.isEmpty ? tr("No open sessions"):tr("No matching sessions"))
                                .font(.callout).foregroundStyle(chrome.quiet)
                            if query.isEmpty {
                                Button(tr("New Local Terminal")){m.openLocal()}.buttonStyle(.plain).foregroundStyle(chrome.brand)
                                Button(tr("Select Server")){m.showServers()}.buttonStyle(.plain).foregroundStyle(chrome.brand)
                            }
                        }.frame(maxWidth:.infinity).padding(.vertical,14)
                    }
                }.padding(.horizontal,9).padding(.bottom,12)
            }.onChange(of:m.active?.id) { _,id in if id != nil {query=""} }
            Divider()
            HStack(spacing:9) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:28,height:28)
                Text("Relay").font(.system(size:14,weight:.semibold))
                Spacer()
                Tool("terminal",tr("New Local Terminal  ⇧ ⌘ T")){query="";searching=false;m.openLocal()}
                Tool("server.rack",tr("Select Server  ⌘ K")){m.showServers()}
                    .background(m.choosingServer ? chrome.selection:Color.clear,in:RoundedRectangle(cornerRadius:7))
                    .popover(isPresented:$m.choosingServer,arrowEdge:.top) {
                        ServerPicker().environmentObject(m).environment(\.chrome,m.chrome)
                    }
                Tool("gearshape",tr("Settings")){m.sheet = .prefs}
            }.padding(.horizontal,14).frame(height:53)
        }.foregroundStyle(chrome.ink).background(chrome.fog.opacity(m.sidebarAlpha))
    }
}

private struct ServerSection:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    let group:OpenServer
    let searching:Bool
    let clearSearch:()->Void
    var folded:Bool {!searching && m.foldedServers.contains(group.id)}
    var expanded:Bool {searching || m.allSessions.contains(group.id)}
    var body:some View {
        let h=group.host
        let local=group.isLocal
        let serverName=local ? tr("This Mac"):h.name
        let chosen=m.selected?.id==group.id && m.active==nil
        let count=group.sessions.count
        VStack(alignment:.leading,spacing:2) {
            HStack(spacing:0) {
                Button {
                    if folded {m.foldedServers.remove(group.id)} else {m.foldedServers.insert(group.id)}
                } label:{
                    Image(systemName:folded ? "chevron.right":"chevron.down")
                        .font(.system(size:9,weight:.semibold))
                        .foregroundStyle(chosen ? chrome.brand:chrome.quiet)
                        .frame(width:18,height:28).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(searching)
                    .accessibilityLabel((folded ? tr("Expand "):tr("Collapse "))+serverName)
                Button {
                    clearSearch()
                    m.foldedServers.remove(group.id)
                    if let c=group.sessions.first,c.isLocal {m.activate(c)} else {m.select(h)}
                } label:{
                    HStack(spacing:6) {
                        Image(systemName:local ? "laptopcomputer":h.id.contains("macmini") ? "macmini":"server.rack")
                            .font(.system(size:12))
                            .foregroundStyle(chosen ? chrome.brand:chrome.ink.opacity(0.74))
                            .frame(width:14)
                        Text(serverName).lineLimit(1).truncationMode(.tail)
                            .font(.system(size:12,weight:.semibold))
                            .foregroundStyle(chosen ? chrome.brand:chrome.ink.opacity(0.84))
                        Spacer(minLength:4)
                        if folded {
                            GroupUnreadDot(signals:m.sidebarSignals,group:group,after:0)
                        }
                        Text(String(count))
                            .font(.system(size:10,weight:.medium).monospacedDigit())
                            .foregroundStyle(chrome.quiet.opacity(0.9))
                            .padding(.horizontal,5).padding(.vertical,1)
                            .background(chrome.ink.opacity(0.06),in:Capsule())
                    }.padding(.trailing,8).frame(height:28).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tr("Sessions on {0}", serverName))
            }.background(chosen ? chrome.selection:Color.clear,in:RoundedRectangle(cornerRadius:7))
                .contextMenu {
                    if local {Button(tr("New Local Terminal")){m.openLocal()}}
                    else {Button(tr("Edit and Rename…")){m.edit(h)}}
                }
            if !folded {
                VStack(alignment:.leading,spacing:2) {
                    ForEach(group.visible(expanded:expanded)) { c in
                        LiveRow(c:c,clearSearch:clearSearch)
                    }
                    if count>OpenServer.limit && !searching {
                        Button {
                            if expanded {m.allSessions.remove(group.id)} else {m.allSessions.insert(group.id)}
                        } label:{
                            HStack(spacing:5) {
                                Image(systemName:expanded ? "chevron.up":"chevron.down").font(.system(size:9,weight:.medium))
                                Text(expanded ? tr("Show Less"):tr("Show {0} more", count-OpenServer.limit))
                                if !expanded {
                                    GroupUnreadDot(signals:m.sidebarSignals,group:group,after:OpenServer.limit)
                                }
                                Spacer()
                            }.font(.system(size:10)).padding(.leading,6).frame(height:24).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(chrome.quiet.opacity(0.75))
                    }
                }.padding(.leading,32)
                    .background(alignment:.leading) {
                        Rectangle().fill(chrome.ink.opacity(0.11)).frame(width:1)
                            .padding(.leading,25).padding(.vertical,3)
                    }
            }
        }
    }
}

private struct GroupUnreadDot:View {
    let signals:SidebarSignals
    let group:OpenServer
    let after:Int
    var body:some View {
        let _ = signals.unreadRevision
        if group.hasUnread(after:after) {
            ActivityMark(activity:.unread)
        }
    }
}

private struct IdleBadge:View {
    @Environment(\.chrome) private var chrome
    let console:Console
    var body:some View {
        let _ = console.idleClock.revision
        TimelineView(.periodic(from:.now,by:10)) { tick in
            Text(SessionIdle.compact(tick.date.timeIntervalSince(console.lastAction), language:LanguageSettings.shared.current))
                .font(.system(size:10).monospacedDigit())
                .foregroundStyle(chrome.quiet.opacity(0.74))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width:30,alignment:.trailing)
        }
    }
}

private struct ActivityMark:View {
    @Environment(\.chrome) private var chrome
    let activity:SessionActivity
    var body:some View {
        switch activity {
        case .running:
            RunningBars().scaleEffect(0.85).foregroundStyle(chrome.jade)
                .frame(width:14,height:14)
                .accessibilityLabel(tr("Running")).help(tr("Running"))
        case .unread:
            Image(systemName:"circle.fill").font(.system(size:6.5)).foregroundStyle(Color(nsColor:.systemYellow))
                .frame(width:14,height:14)
                .accessibilityLabel(tr("Finished, unread")).help(tr("Finished, unread"))
        case .idle: EmptyView()
        }
    }
}

private struct LiveRow:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @ObservedObject var c:Console
    let clearSearch:()->Void
    @State private var hover=false
    @State private var closeHover=false
    var body:some View {
        let active=m.active===c
        let statusText:String?=c.ended ? (c.isLocal ? tr("Finished"):c.retryPending ? tr("Waiting to reconnect"):tr("Disconnected")):nil
        let subName:String?=c.displayName != c.item.name ? c.item.name:nil
        let hasSub=statusText != nil || subName != nil
        let closeTitle=c.isLocal ? tr("Close Local Terminal"):c.ended ? tr("Close Tab"):tr("Disconnect")
        ZStack(alignment:.topTrailing) {
            Button{clearSearch();m.activate(c)} label:{
                VStack(alignment:.leading,spacing:1.5) {
                    HStack(spacing:5) {
                        Text(verbatim:c.displayName).lineLimit(1).truncationMode(.tail)
                            .font(.system(size:13,weight:active ? .semibold:.regular))
                            .foregroundStyle(chrome.ink)
                        Spacer(minLength:2)
                        if c.question && !c.ended {
                            Image(systemName:"questionmark.bubble.fill").font(.system(size:10.5))
                                .foregroundStyle(chrome.brand).frame(width:14,height:14)
                                .accessibilityLabel(tr("Needs reply")).help(tr("Needs reply"))
                        } else {
                            ActivityMark(activity:c.activity)
                        }
                        IdleBadge(console:c).opacity(hover ? 0:1)
                    }.frame(height:16)
                    if hasSub {
                        HStack(spacing:4) {
                            if let statusText {Text(statusText).layoutPriority(1)}
                            if statusText != nil && subName != nil {Text("·").fixedSize()}
                            if let subName {Text(verbatim:subName).truncationMode(.middle)}
                        }.font(.system(size:10)).foregroundStyle(chrome.quiet.opacity(0.72)).lineLimit(1)
                    }
                }.padding(.vertical,hasSub ? 5:6).padding(.leading,6).padding(.trailing,8)
                    .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(c.displayName)
            if hover {
                Button{m.close(c)} label:{
                    Image(systemName:"xmark").font(.system(size:9.5,weight:.semibold))
                        .foregroundStyle(closeHover ? chrome.ink:chrome.quiet)
                        .frame(width:20,height:20)
                        .background(chrome.ink.opacity(closeHover ? 0.12:0.06),in:RoundedRectangle(cornerRadius:5))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(closeTitle).help(closeTitle)
                    .onHover{closeHover=$0}
                    .padding(.trailing,5).padding(.top,hasSub ? 3:4)
            }
        }.background(active ? chrome.selection:chrome.ink.opacity(hover ? 0.045:0),in:RoundedRectangle(cornerRadius:7))
            .overlay(alignment:.leading) {
                if active {
                    Capsule().fill(chrome.brand).frame(width:2).padding(.vertical,5).offset(x:-7.5)
                }
            }
            .animation(nil,value:hover)
            .animation(nil,value:active)
            .animation(nil,value:hasSub)
            .animation(nil,value:c.displayName)
            .animation(nil,value:c.question)
            .contextMenu {
                Button(closeTitle){m.close(c)}
            }
            .onHover{
                hover=$0
                if !$0 {closeHover=false}
            }
    }
}
