import AppKit
import CryptoKit

// Store only the identifiers needed to resume. Never serialize a Host, a
// terminal title, scrollback, input, upload paths or an SSH command.
struct UpdateSessions:Codable {
    static let key="updateSessions.v1"
    static var build:Int {
        Int(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "") ?? 0
    }
    struct Tab:Codable {
        let hostID:String
        let destination:Data
        let kind:Kind
        let name:String
        let instance:String
        let legacySymbols:Bool
        let lastOpened:UInt64
        let lastAction:Date
        let active:Bool
        let size:CGSize

        @MainActor static func capture(_ c:Console,active:Bool)->Self {
            Self(hostID:c.host.id,destination:fingerprint(c.host),kind:c.item.kind,
                 name:c.item.name,instance:c.item.instance,legacySymbols:c.item.legacySymbols,
                 lastOpened:c.lastOpened,lastAction:c.lastAction,active:active,size:c.terminal.frame.size)
        }
        static func fingerprint(_ h:Host)->Data {
            let fields=[h.id,h.address,h.user,h.port,h.custom ? "custom":"imported"]
            return Data(SHA256.hash(data:Data(fields.joined(separator:"\0").utf8)))
        }
        func resolve(in hosts:[Host])->(Host,RemoteSession)? {
            guard kind != .plain,RemoteSession.validName(name),
                  let h=hosts.first(where:{$0.id==hostID}),destination==Self.fingerprint(h) else {return nil}
            let entry=RemoteSession(kind:kind,name:name,legacySymbols:legacySymbols,instance:instance)
            guard entry.hasInstanceID else {return nil}
            return (h,entry)
        }
    }
    let buildNumber:Int
    let tabs:[Tab]

    @MainActor static func save(_ model:Workspace,build:Int=build,store:UserDefaults = .standard) {
        guard build>0 else {return}
        let tabs=model.consoles.compactMap { c -> Tab? in
            guard c.started,!c.ended,c.item.kind != .plain,c.item.hasInstanceID else {return nil}
            return Tab.capture(c,active:model.active===c)
        }
        guard !tabs.isEmpty,let data=try? JSONEncoder().encode(Self(buildNumber:build,tabs:tabs)) else {
            store.removeObject(forKey:key)
            return
        }
        store.set(data,forKey:key)
    }

    static func take(build:Int=build,store:UserDefaults = .standard)->[Tab] {
        guard build>0,let data=store.data(forKey:key) else {return []}
        store.removeObject(forKey:key)
        guard let snapshot=try? JSONDecoder().decode(Self.self,from:data),
              snapshot.buildNumber>0,snapshot.buildNumber<build else {return []}
        return snapshot.tabs
    }
}

extension RemoteSession {
    var hasInstanceID:Bool {
        guard kind != .plain,instance.utf8.count<=80 else {return false}
        let pattern=kind == .zmx ? #"^[0-9]+-[0-9]+\z"# : #"^[0-9]+-[0-9]+-\$[0-9]+\z"#
        return instance.range(of:pattern,options:.regularExpression) != nil
    }
}

extension Workspace {
    func resumeAfterUpdate(_ tabs:[UpdateSessions.Tab]) {
        guard consoles.isEmpty,!tabs.isEmpty else {return}
        // Preserve Ctrl-Tab order, and rebase recency for a possible machine restart.
        let rank=tabs.indices.sorted {tabs[$0].lastOpened<tabs[$1].lastOpened}
        var positions=[Int:UInt64]()
        for (i,index) in rank.enumerated() {positions[index]=UInt64(i+1)}
        for (index,tab) in tabs.enumerated() {
            guard let (host,entry)=tab.resolve(in:hosts),
                  !consoles.contains(where:{$0.host.id==host.id && $0.item.id==entry.id}) else {continue}
            let c=makeConsole(host,entry,create:false,codex:false,resuming:true)
            c.lastOpened=positions[index] ?? 0
            c.resizeFont(fontSize)
            if (150...16384).contains(tab.size.width),(72...16384).contains(tab.size.height) {
                c.terminal.setFrameSize(tab.size)
            }
            c.restoreLastAction(tab.lastAction)
            consoles.append(c)
            if tab.active && active==nil {
                active=c
                selected=host
                store.set(host.id,forKey:"lastHost")
            }
        }
        // The foreground view starts its PTY once it knows the window geometry.
        // Others resume at their last size, without taking the keyboard focus.
        for c in consoles where c !== active {c.launch(background:true)}
    }
}
