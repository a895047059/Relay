import SwiftUI

struct ServerPicker:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    @FocusState private var focused:Bool
    @State private var selection:String?
    private var selected:Host? {
        let rows=m.sections.flatMap(\.1)
        return rows.first{$0.id==selection} ?? rows.first
    }
    private func finish(_ action:@escaping ()->Void) {
        m.choosingServer=false
        DispatchQueue.main.async {action()}
    }
    private func open(_ host:Host) {finish{m.select(host)}}
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Text(tr("Select Server")).font(.system(size:15,weight:.semibold))
                Spacer()
                Tool("plus",tr("Add Server")){finish{m.sheet = .add}}
            }.padding(.horizontal,16).padding(.top,11)
            HStack(spacing:8) {
                Image(systemName:"magnifyingglass").foregroundStyle(chrome.quiet)
                TextField(tr("Search by name, address or username"),text:$m.filter)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit {if let selected {open(selected)}}
                if !m.filter.isEmpty {
                    Button{m.filter="";focused=true}label:{Image(systemName:"xmark.circle.fill")}
                        .buttonStyle(.plain).foregroundStyle(chrome.quiet).accessibilityLabel(tr("Clear Search"))
                }
            }.padding(.horizontal,10).frame(height:34)
                .background(chrome.ink.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
                .padding(.horizontal,14).padding(.vertical,10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:2) {
                        ForEach(m.sections,id:\.0) { group,items in
                            let folded=m.collapsed.contains(group) && m.filter.isEmpty
                            Button {
                                if folded {m.collapsed.remove(group)} else {m.collapsed.insert(group)}
                            } label:{
                                HStack(spacing:6) {
                                    Image(systemName:folded ? "chevron.right":"chevron.down").font(.system(size:10,weight:.semibold))
                                    Text(group=="已置顶" ? tr("Pinned"):group=="我的服务器" && items.allSatisfy(\.custom) ? tr("My Servers"):group).fontWeight(.medium)
                                    Text(String(items.count)).monospacedDigit()
                                    Spacer()
                                }.font(.system(size:12)).foregroundStyle(chrome.quiet)
                                    .padding(.horizontal,10).frame(height:29).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!m.filter.isEmpty)
                            if !folded {
                                ForEach(items) { h in
                                    row(h).id(h.id)
                                }
                            }
                        }
                        if m.sections.isEmpty {
                            Text(m.hosts.isEmpty ? tr("No servers yet"):tr("No matching servers"))
                                .foregroundStyle(chrome.quiet).frame(maxWidth:.infinity).padding(.vertical,24)
                        }
                    }.padding(.horizontal,8).padding(.bottom,10)
                }.onAppear {
                    selection=m.selected?.id
                    focused=true
                    if let selection {DispatchQueue.main.async {proxy.scrollTo(selection,anchor:.center)}}
                }
                .onChange(of:m.filter) {_,_ in
                    selection=m.sections.first?.1.first?.id
                    if let selection {proxy.scrollTo(selection,anchor:.top)}
                }
            }
            Divider()
            HStack {
                Text(tr("Double-click a server to open it")).font(.caption).foregroundStyle(chrome.quiet)
                Spacer()
                Button(tr("Cancel")){m.choosingServer=false}.keyboardShortcut(.cancelAction)
                Button(tr("Open")){if let selected {open(selected)}}.disabled(selected==nil)
            }.padding(.horizontal,16).frame(height:48)
        }.frame(width:372,height:460).foregroundStyle(chrome.ink).background(chrome.surface)
    }

    private func row(_ h:Host)->some View {
        let chosen=selection==h.id
        return HStack(spacing:4) {
            HStack(spacing:9) {
                Image(systemName:h.id.contains("macmini") ? "macmini":"server.rack")
                    .font(.system(size:14)).frame(width:19).foregroundStyle(chosen ? chrome.brand:chrome.quiet)
                VStack(alignment:.leading,spacing:2) {
                    Text(h.name).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                    Text(h.endpoint).font(.caption).foregroundStyle(chrome.quiet).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:0)
                if m.consoles.contains(where:{$0.host.id==h.id && !$0.ended}) {
                    Circle().fill(chrome.jade).frame(width:6,height:6).help(tr("Connected"))
                }
            }.frame(maxWidth:.infinity).frame(height:44).contentShape(Rectangle())
                .onTapGesture(count:2){open(h)}
                .simultaneousGesture(TapGesture().onEnded{selection=h.id})
                .accessibilityElement(children:.combine).accessibilityAddTraits(.isButton)
                .accessibilityAction{open(h)}
            Tool("pencil",tr("Edit ")+h.name){finish{m.edit(h)}}
        }.padding(.leading,10).padding(.trailing,5)
            .background(chosen ? chrome.selection:Color.clear,in:RoundedRectangle(cornerRadius:8))
            .contextMenu {
                Button(tr("Open Server")){open(h)}
                Button(tr("Connect Directly")){finish{m.open(h,RemoteSession(kind:.plain,name:"SSH"))}}
                Button(m.pinned.contains(h.id) ? tr("Unpin"):tr("Pin")){m.pin(h)}
                Button(tr("Edit and Rename…")){finish{m.edit(h)}}
                if h.custom {Button(tr("Remove"),role:.destructive){finish{m.removal=h}}}
            }
    }
}
