import Foundation

struct OpenServer:Identifiable {
    let host:Host
    var sessions:[Console]
    var id:String {host.id}
    var isLocal:Bool {id==LocalShell.group.id}
    static let limit=5

    func visible(expanded:Bool)->[Console] {
        expanded ? sessions:Array(sessions.prefix(Self.limit))
    }
    @MainActor func hasUnread(after count:Int)->Bool {
        sessions.dropFirst(count).contains{$0.activity == .unread}
    }
}

extension Host {
    static func orderedByName(_ lhs:Host,_ rhs:Host)->Bool {
        let order=lhs.name.localizedStandardCompare(rhs.name)
        return order == .orderedSame ? lhs.id < rhs.id:order == .orderedAscending
    }
}

extension Workspace {
    /// The creation order in consoles stays stable for Ctrl-Tab cycling.
    func openServers(search:String="")->[OpenServer] {
        let query=search.trimmingCharacters(in:.whitespacesAndNewlines)
        let grouped=Dictionary(grouping:consoles,by:{$0.host.id})
        return grouped.compactMap { id,opened -> OpenServer? in
            guard let h=hosts.first(where:{$0.id==id}) ?? opened.first?.host else {return nil}
            let localMatch = id == LocalShell.group.id && !query.isEmpty &&
                [tr("This Mac"),tr("Local Terminal")].contains {$0.localizedCaseInsensitiveContains(query)}
            let matches=h.matches(query) || localMatch ? opened:opened.filter {
                $0.displayName.localizedCaseInsensitiveContains(query) ||
                $0.item.name.localizedCaseInsensitiveContains(query)
            }
            guard !matches.isEmpty else {return nil}
            return OpenServer(host:h,sessions:matches.sorted{$0.lastOpened > $1.lastOpened})
        }.sorted { lhs,rhs in
            if lhs.isLocal != rhs.isLocal {return lhs.isLocal}
            return Host.orderedByName(lhs.host,rhs.host)
        }
    }
    func showServers() {
        guard sheet==nil else {return}
        sidebar=true
        filter=""
        choosingServer=true
    }
}
