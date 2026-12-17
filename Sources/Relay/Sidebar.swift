import SwiftUI

struct Sidebar:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @State private var query=""
    @FocusState private var searching:Bool
    var body:some View {
        let groups=m.openServers(search:query)
        VStack(spacing:0) {
            HStack {
                Spacer()
                Tool("sidebar.left",tr("Hide Sidebar")){m.sidebar=false}
                Tool("plus",tr("Add Server")){m.sheet = .add}
            }.padding(.horizontal,12).frame(height:54)
            HStack(spacing:7) {
                Image(systemName:"magnifyingglass").font(.system(size:13))
                TextField(tr("Search open sessions"),text:$query).textFieldStyle(.plain).focused($searching)
                    .onSubmit {
                        if let c=groups.flatMap(\.sessions).first {query="";searching=false;m.activate(c)}
                    }
                if !query.isEmpty {
                    Button{query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)
                        .accessibilityLabel(tr("Clear Search"))
                }
            }.foregroundStyle(chrome.quiet).padding(.horizontal,10).frame(height:33)
                .background(chrome.ink.opacity(0.042),in:RoundedRectangle(cornerRadius:8))
                .padding(.horizontal,12).padding(.bottom,12)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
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
        }.foregroundStyle(chrome.ink).background(chrome.fog)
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
                        .font(.system(size:10,weight:.semibold)).frame(width:24,height:32).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(searching)
                    .accessibilityLabel((folded ? tr("Expand "):tr("Collapse "))+serverName)
                Button {
                    clearSearch()
                    m.foldedServers.remove(group.id)
                    if let c=group.sessions.first,c.isLocal {m.activate(c)} else {m.select(h)}
                } label:{
                    HStack(spacing:7) {
                        Image(systemName:local ? "laptopcomputer":h.id.contains("macmini") ? "macmini":"server.rack").font(.system(size:13))
                        Text(serverName).lineLimit(1).truncationMode(.middle).font(.system(size:13,weight:.semibold))
                        Spacer(minLength:0)
                        if folded && group.hasUnread(after:0) {ActivityMark(activity:.unread)}
                        Text(String(count)).font(.caption.monospacedDigit()).foregroundStyle(chrome.quiet)
                    }.padding(.trailing,10).frame(height:33).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tr("Sessions on {0}", serverName))
            }.foregroundStyle(chosen ? chrome.brand:chrome.ink)
                .background(chosen ? chrome.selection:Color.clear,in:RoundedRectangle(cornerRadius:8))
                .contextMenu {
                    if local {Button(tr("New Local Terminal")){m.openLocal()}}
                    else {Button(tr("Edit and Rename…")){m.edit(h)}}
                }
            if !folded {
                ForEach(group.visible(expanded:expanded)) { c in
                    LiveRow(c:c,clearSearch:clearSearch)
                }
                if count>OpenServer.limit && !searching {
                    Button {
                        if expanded {m.allSessions.remove(group.id)} else {m.allSessions.insert(group.id)}
                    } label:{
                        HStack(spacing:7) {
                            Image(systemName:expanded ? "chevron.up":"chevron.down").font(.system(size:10,weight:.medium))
                            Text(expanded ? tr("Show Less"):tr("Show {0} more", count-OpenServer.limit))
                            if !expanded && group.hasUnread(after:OpenServer.limit) {ActivityMark(activity:.unread)}
                            Spacer()
                        }.font(.system(size:12)).padding(.leading,32).frame(height:29).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(chrome.quiet)
                }
            }
        }
    }
}

private struct ActivityMark:View {
    @Environment(\.chrome) private var chrome
    let activity:SessionActivity
    var body:some View {
        switch activity {
        case .running:
            RunningBars().foregroundStyle(chrome.jade)
                .accessibilityLabel(tr("Running")).help(tr("Running"))
        case .unread:
            Image(systemName:"circle.fill").font(.system(size:9)).foregroundStyle(Color(nsColor:.systemYellow))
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
    var body:some View {
        HStack(spacing:2) {
            Button{clearSearch();m.activate(c)} label:{
                HStack(spacing:6) {
                    ZStack {
                        Color.clear.frame(width:14,height:14)
                        if c.question && !c.ended {
                            Image(systemName:"questionmark.bubble.fill").font(.system(size:12))
                                .foregroundStyle(chrome.brand).accessibilityLabel(tr("Needs reply")).help(tr("Needs reply"))
                        } else {ActivityMark(activity:c.activity)}
                    }.frame(width:14)
                    VStack(alignment:.leading,spacing:2) {
                        Text(verbatim:c.displayName).lineLimit(2).multilineTextAlignment(.leading)
                            .font(.system(size:13,weight:m.active===c ? .semibold:.regular))
                        HStack(spacing:4) {
                            if c.ended {Text(c.isLocal ? tr("Finished"):c.retryPending ? tr("Waiting to reconnect"):tr("Disconnected"))}
                            if c.displayName != c.item.name {
                                Text(verbatim:c.item.name).truncationMode(.middle)
                            }
                            Spacer(minLength:0)
                            TimelineView(.periodic(from:.now,by:10)) { tick in
                                Text(SessionIdle.label(tick.date.timeIntervalSince(c.lastAction), language:LanguageSettings.shared.current))
                                    .monospacedDigit().fixedSize()
                            }
                        }.font(.caption).foregroundStyle(chrome.quiet).lineLimit(1)
                    }
                    Spacer(minLength:0)
                }.padding(.vertical,7).frame(minHeight:34).contentShape(Rectangle())
            }.buttonStyle(.plain).help(c.displayName)
            Tool("xmark",c.isLocal ? tr("Close Local Terminal"):c.ended ? tr("Close Tab"):tr("Disconnect")){m.close(c)}
                .opacity(hover || m.active===c ? 1:0)
                .allowsHitTesting(hover || m.active===c)
        }.padding(.leading,23).padding(.trailing,4)
            .background(m.active===c ? chrome.selection:chrome.ink.opacity(hover ? 0.045:0),in:RoundedRectangle(cornerRadius:8))
            .onHover{hover=$0}
    }
}
