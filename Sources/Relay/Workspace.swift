import SwiftUI
import CoreText
import Observation
import os

@MainActor @Observable final class SidebarSignals {
    var unreadRevision=0
    var titleRevision=0
}

enum Sheet: String,Identifiable {
    case add, create, prefs, edit, shortcuts
    var id:String {rawValue}
}
@MainActor final class Workspace: ObservableObject {
    @Published var hosts:[Host]=[]
    @Published var selected:Host?
    @Published var consoles:[Console]=[]
    @Published var active:Console?
    @Published var inventory:Inventory?
    @Published var busy=false
    @Published var problem=""
    @Published var filter=""
    @Published var sheet:Sheet?
    @Published var pinned:Set<String>=[]
    @Published var collapsed:Set<String>=[]
    @Published var sidebar=true
    @Published var choosingServer=false
    @Published var foldedServers=Set<String>()
    @Published var allSessions=Set<String>()
    var recovery:SessionRecovery?
    var localShellProvider:()->LocalShell = { LocalShell() }
    let previewFeed=PreviewFeed()
    let sidebarSignals=SidebarSignals()
    @Published var revision=0
    @Published private(set) var theme:TerminalTheme
    private(set) var chrome:WorkspaceColors
    @Published var lettering:TerminalLettering {
        didSet {
            store.set(lettering.rawValue,forKey:"terminalLettering")
            applyTypography()
        }
    }
    @Published var fontFamily:String {
        didSet {
            store.set(fontFamily,forKey:TerminalFont.storageKey)
            applyTypography()
        }
    }
    @Published var lineHeight:Double {
        didSet {
            let clamped=WindowSurface.clampLineHeight(lineHeight)
            if !lineHeight.isFinite || abs(clamped-lineHeight) > 0.0001 { lineHeight=clamped; return }
            store.set(clamped,forKey:"terminalLineHeight")
            applyTypography()
        }
    }
    @Published var contrast:Bool {
        didSet {store.set(contrast,forKey:"terminalContrast");applyColors()}
    }
    @Published var glass:GlassStyle {
        didSet {
            store.set(glass.rawValue,forKey:"terminalGlass")
            if oldValue == .off && glass != .off && backgroundOpacity >= 0.99 {
                backgroundOpacity=0.86
            }
            applySurface()
        }
    }
    @Published var backgroundOpacity:Double {
        didSet {
            let clamped=WindowSurface.clampOpacity(backgroundOpacity)
            if !backgroundOpacity.isFinite || abs(clamped-backgroundOpacity) > 0.0001 { backgroundOpacity=clamped; return }
            store.set(clamped,forKey:"terminalOpacity")
            applySurface()
        }
    }
    @Published var translucentCells:Bool {
        didSet {
            store.set(translucentCells,forKey:"terminalTranslucentCells")
            applySurface()
        }
    }
    @Published var terminalPadding:TerminalPadding {
        didSet { store.set(terminalPadding.rawValue,forKey:"terminalPadding") }
    }
    var isTranslucent:Bool { WindowSurface.isTranslucent(glass:glass,opacity:backgroundOpacity) }
    var sidebarAlpha:Double { WindowSurface.sidebarAlpha(glass:glass,opacity:backgroundOpacity,dark:theme.dark) }
    var chromeAlpha:Double { WindowSurface.chromeAlpha(glass:glass,opacity:backgroundOpacity,dark:theme.dark) }
    var effectiveTerminalOpacity:Double { WindowSurface.terminalAlpha(glass:glass,opacity:backgroundOpacity) }
    var fontDisplayName:String { TerminalFont.displayName(for:fontFamily) }
    func setTheme(_ new:TerminalTheme,file:URL?=nil) {
        chrome=WorkspaceColors(new)
        theme=new
        NSApp?.appearance=NSAppearance(named:new.dark ? .darkAqua:.aqua)
        store.set(file?.path ?? new.name,forKey:"terminalTheme");applyColors()
    }
    private func applyColors() {
        for c in consoles { c.apply(theme,contrast:contrast,opacity:effectiveTerminalOpacity,translucentCells:translucentCells) }
    }
    private func applyTypography(force:Bool=false) {
        for c in consoles { c.resizeFont(fontSize,style:lettering,family:fontFamily,lineHeight:lineHeight,force:force) }
    }
    func handleRegisteredFontsChanged() {
        objectWillChange.send()
        applyTypography(force:true)
    }
    private func applySurface() {
        for c in consoles { c.updateSurface(opacity:effectiveTerminalOpacity,translucentCells:translucentCells) }
    }
    @Published var closing:Console?
    @Published var removal:Host?
    @Published var termination:SessionTarget?
    @Published var terminating:SessionTarget?
    @Published var sessionError:String?
    @Published var fontSize:Double=14 {
        didSet {
            let clamped=fontSize.isFinite ? max(10,min(26,fontSize)) : 14
            if !fontSize.isFinite || clamped != fontSize { fontSize=clamped; return }
            store.set(clamped,forKey:"terminalSize")
            applyTypography()
        }
    }
    var editor:Host?
    var pendingCreation:(Host,RemoteSession,Bool)?
    func finishPresentation() {
        guard let (host,item,codex)=pendingCreation else {return}
        pendingCreation=nil
        open(host,item,create:true,codex:codex)
    }
    private var custom:[Host]=[]
    private var originals:[Host]=[]
    private var imported:[String:Host]=[:]
    @Published private var platforms:[String:(Host,String)]=[:]
    func rememberPlatform(_ inventory:Inventory,for host:Host) {
        if let old=platforms[host.id],old.0==host,old.1==inventory.platform {return}
        platforms[host.id]=(host,inventory.platform)
    }
    func supportsMacUnlock(_ host:Host)->Bool {
        if let (saved,platform)=platforms[host.id],saved.sameDestination(as:host) {
            return platform.hasPrefix("macos-")
        }
        return false
    }
    private var request=UUID()
    private let fontObserverBox=OSAllocatedUnfairLock<NSObjectProtocol?>(initialState:nil)
    let store:UserDefaults
    init(store:UserDefaults = .standard) {
        self.store=store
        let initial=TerminalTheme.saved()
        theme=initial;chrome=WorkspaceColors(initial)
        lettering=TerminalLettering(rawValue:store.string(forKey:"terminalLettering") ?? "") ?? .crisp
        fontFamily=TerminalFont.saved(from:store)
        lineHeight=WindowSurface.clampLineHeight(store.object(forKey:"terminalLineHeight") as? Double ?? 1.0)
        contrast=store.object(forKey:"terminalContrast") as? Bool ?? true
        glass=GlassStyle.load(from:store)
        backgroundOpacity=WindowSurface.clampOpacity(store.object(forKey:"terminalOpacity") as? Double ?? 1.0)
        translucentCells=store.object(forKey:"terminalTranslucentCells") as? Bool ?? true
        terminalPadding=TerminalPadding.load(from:store)
        if let data=store.data(forKey:"customHosts"),let value=try? JSONDecoder().decode([Host].self,from:data) {custom=value}
        if let data=store.data(forKey:"importedOverrides"),let value=try? JSONDecoder().decode([String:Host].self,from:data) {imported=value}
        pinned=Set(store.stringArray(forKey:"pins") ?? [])
        let savedSize=store.object(forKey:"terminalSize") as? Double ?? 14
        fontSize=savedSize.isFinite ? max(10,min(26,savedSize)) : 14
        reload()
        let last=store.string(forKey:"lastHost")
        selected=hosts.first{$0.id==last} ?? hosts.first
        let observer=NotificationCenter.default.addObserver(
            forName:Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String),
            object:nil,
            queue:.main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleRegisteredFontsChanged()
            }
        }
        fontObserverBox.withLock { $0 = observer }
    }
    deinit {
        if let observer=fontObserverBox.withLock({ let o=$0; $0=nil; return o }) {
            NotificationCenter.default.removeObserver(observer)
        }
    }
    private func reconcileRetriesForHostChanges() {
        for c in consoles where c.retryPending {
            let valid=hosts.contains(where:{$0.sameDestination(as:c.host) && $0.custom==c.host.custom})
            if !valid {
                c.retryPending=false
                c.reconnectAttempts=0
            }
        }
    }
    func reload() {
        var reader=HostReader()
        originals=reader.load()
        hosts=custom+originals.map { original in
            guard var h=imported[original.id] else {return original}
            if h.overrides != true {
                h.user=original.user;h.port=original.port;h.address=original.address
            }
            h.group=original.group
            return h
        }
        reconcileRetriesForHostChanges()
        if let current=selected { selected=hosts.first{$0.id==current.id} ?? hosts.first }
    }
    func pin(_ host:Host) {
        if pinned.contains(host.id) {pinned.remove(host.id)} else {pinned.insert(host.id)}
        store.set(Array(pinned),forKey:"pins")
    }
    func edit(_ h:Host) { editor=h;sheet = .edit }
    func saveHost(_ value:Host) {
        var h=value
        if !h.custom {
            h.overrides=h.usesKeychain || h.unlockReference != nil || !(originals.first{$0.id==h.id}?.sameDestination(as:h) ?? false)
            imported[h.id]=h
            store.set(try? JSONEncoder().encode(imported),forKey:"importedOverrides")
            if selected != h {inventory=nil}
            reload();filter="";select(h)
            return
        }
        guard h.valid else {return}
        custom.removeAll{$0.id==h.id};custom.insert(h,at:0)
        store.set(try? JSONEncoder().encode(custom),forKey:"customHosts")
        reload();filter="";select(h)
    }
    func delete(_ h:Host) {
        do { try LoginStore.erase(h.unlockID);try LoginStore.erase(h.secretID) } catch { problem=error.localizedDescription;return }
        custom.removeAll{$0.id==h.id}
        store.set(try? JSONEncoder().encode(custom),forKey:"customHosts")
        reload();inventory=nil;problem=""
        if let h=selected {select(h)}
        else {request=UUID();busy=false;recovery?.save()}
    }
    func presented(_ entry:RemoteSession,on host:Host)->RemoteSession {
        guard let open=consoles.first(where:{$0.host.sameDestination(as:host) && $0.item.id==entry.id && !$0.ended}),
              let title=open.liveTaskTitle else {return entry}
        var view=entry
        view.taskTitle=title
        return view
    }
    func back() {
        let window=active?.terminal.window
        if active?.isLocal==true {
            if let other=consoles.filter({!$0.isLocal}).max(by:{$0.lastOpened<$1.lastOpened}) {activate(other)}
            else {active=nil;sidebar=true;window?.title="Relay";recovery?.save()}
        } else if let selected {select(selected)}
        else {active=nil;sidebar=true;window?.title="Relay";recovery?.save()}
    }
    func select(_ host:Host) {
        let same=selected==host
        let window=active?.terminal.window
        if active != nil {active=nil;window?.title="Relay"}
        if selected != host {selected=host}
        if !same,inventory != nil {inventory=nil}
        if !problem.isEmpty {problem=""}
        store.set(host.id,forKey:"lastHost")
        recovery?.save()
        refresh()
    }
    func refresh() {
        guard let h=selected else {return}
        if !busy {busy=true}
        if !problem.isEmpty {problem=""}
        let key=UUID();request=key
        Task {
            do {
                let list=try await SSH.inspect(h)
                guard key==request else {return}
                rememberPlatform(list,for:h)
                backfillSessionIdentities(from:list,for:h)
                let next=list.preservingOrder(of:inventory)
                if inventory != next {inventory=next}
                if previewFeed.offline {revision+=1}
            } catch {
                guard key==request else {return}
                problem=error.localizedDescription
            }
            if busy {busy=false}
        }
    }
    func backfillSessionIdentities(from list:Inventory,for host:Host) {
        for c in consoles where !c.isLocal && !c.ended && c.item.kind != .plain &&
            c.item.instance.isEmpty && c.host.sameDestination(as:host) && c.host.custom == host.custom {
            if let live=list.entries.first(where:{$0.id==c.item.id && $0.hasInstanceID && $0.connected}) {
                c.adoptSessionIdentity(live.instance)
            }
        }
    }
    func open(_ h:Host,_ entry:RemoteSession,create:Bool=false, codex:Bool=false,allowRecreate:Bool=true) {
        if entry.kind != .plain,let existing=consoles.first(where:{$0.host.sameDestination(as:h) && $0.item.id==entry.id && !$0.ended}) {
            activate(existing);return
        }
        if entry.kind != .plain {
            let stale=consoles.filter { $0.ended && $0.host.sameDestination(as:h) && $0.item.id==entry.id }
            for c in stale { c.stop() }
            consoles.removeAll { $0.ended && $0.host.sameDestination(as:h) && $0.item.id==entry.id }
        }
        let console=makeConsole(h,entry,create:create,codex:codex,allowRecreate:!create && allowRecreate)
        consoles.append(console);activate(console)
    }
    func makeConsole(_ h:Host,_ entry:RemoteSession,create:Bool,codex:Bool,resuming:Bool=false,allowRecreate:Bool=false,localShell:LocalShell?=nil)->Console {
        var endpoint=h
        if let (known,platform)=platforms[h.id],known.sameDestination(as:h),!platform.hasPrefix("macos-") {
            endpoint.unlockID=nil;endpoint.reuseLoginForUnlock=nil
        }
        let console=Console(host:endpoint,item:entry,create:create,codex:codex,resuming:resuming,allowRecreate:allowRecreate,localShell:localShell)
        console.apply(theme,contrast:contrast,opacity:effectiveTerminalOpacity,translucentCells:translucentCells)
        console.resizeFont(fontSize,style:lettering,family:fontFamily,lineHeight:lineHeight)
        console.closeRequested={ [weak self, weak console] in
            if let self,let console,active === console {close(console)}
        }
        var lastDisplayName=console.displayName
        var lastEnded=console.ended
        var lastUnread=console.activity == .unread
        console.onChange={ [weak self, weak console] in
            guard let self,let console else {return}
            let nameChanged = console.displayName != lastDisplayName
            let endedChanged = console.ended != lastEnded
            let unreadChanged = (console.activity == .unread) != lastUnread
            lastDisplayName=console.displayName
            lastEnded=console.ended
            lastUnread=console.activity == .unread
            if unreadChanged { self.sidebarSignals.unreadRevision &+= 1 }
            if nameChanged { self.sidebarSignals.titleRevision &+= 1 }
            // Only notify the full Workspace when views outside fine-grained Console observers
            // depend on the change: RelayApp's active breadcrumb/window title and ServerPicker.
            if nameChanged && self.active === console {
                console.terminal.window?.title = console.displayName
            }
            if (nameChanged && self.active === console) || (endedChanged && self.choosingServer) {
                self.objectWillChange.send()
            }
        }
        console.onAction={ [weak self] in self?.recovery?.recordAction() }
        console.onSessionChange={ [weak self,weak console] in
            guard let console else {return}
            self?.recovery?.changed(console)
        }
        console.onNeedsNegotiation={ [weak self,weak console] in
            guard let self,let console,self.active === console,!console.autoNegotiated else {return}
            self.negotiate(console,automatic:true)
        }
        console.isViewing={ [weak self,weak console] in
            guard let console,self?.active === console,let win=console.terminal.window else {return false}
            return win.isKeyWindow && win.occlusionState.contains(.visible)
        }
        return console
    }
    func activate(_ c:Console) {
        if !c.isLocal,selected?.id != c.host.id {
            if inventory != nil {inventory=nil}
            request=UUID()
            if busy {busy=false}
        }
        c.lastOpened=DispatchTime.now().uptimeNanoseconds
        c.acknowledge()
        if foldedServers.contains(c.host.id) {foldedServers.remove(c.host.id)}
        if active !== c {active=c}
        if !c.isLocal {
            let nextSelected=hosts.first{$0.id==c.host.id} ?? c.host
            if selected != nextSelected {selected=nextSelected}
            store.set(c.host.id,forKey:"lastHost")
        }
        if !c.isLocal,c.ended,c.needsNegotiation,!c.autoNegotiated {
            if negotiate(c,automatic:true) { return }
        }
        if !c.isLocal,c.item.kind != .plain,c.ended,c.disconnected,!c.authBlocked {
            if let recovery {
                recovery.reconnectOnEnter(c)
            } else if negotiate(c,automatic:true) {
                return
            }
        }
        recovery?.save()
        DispatchQueue.main.async { [weak self] in
            guard let self,self.active === c else {return}
            c.terminal.window?.title = c.displayName
            c.focus()
        }
    }
    func direct() {
        guard let h=selected else {return}
        open(h,RemoteSession(kind:.plain,name:"SSH"))
    }
    func close(_ c:Console,force:Bool=false) {
        if (c.isLocal || c.item.kind == .plain) && !c.ended && !force { closing=c;return }
        let killLocalZmx:(LocalShell,String)? = (c.isLocal && c.item.kind == .zmx) ? c.localShell.map { ($0,c.item.name) } : nil
        consoles.removeAll{$0.id==c.id}
        c.stop()
        if let (shell,name)=killLocalZmx {
            Task.detached(priority:.utility) { shell.killZmxSession(name:name) }
        }
        if active===c {
            let window=c.terminal.window
            if let next=consoles.max(by:{$0.lastOpened < $1.lastOpened}) {activate(next)}
            else if c.isLocal {active=nil;sidebar=true;window?.title="Relay"}
            else if let h=selected {select(h);window?.title="Relay"}
            else {active=nil;sidebar=true;window?.title="Relay"}
        }
        recovery?.save()
    }
    func reconnect(_ c:Console) {
        if c.isLocal {
            guard c.ended,consoles.contains(c) else {return}
            consoles.removeAll{$0===c};c.stop();openLocal();return
        }
        negotiate(c,automatic:false)
    }
    @discardableResult
    private func negotiate(_ c:Console,automatic:Bool)->Bool {
        guard let index=consoles.firstIndex(where:{$0.id==c.id}),
              let h=hosts.first(where:{$0.id==c.host.id}),
              h.sameDestination(as:c.host),h.custom==c.host.custom else {
            if !automatic {
                sessionError=tr("Server settings changed. Reopen it from the server list.")
            }
            return false
        }
        let wasActive = active === c
        let restartCreation=c.requestedCreation && !c.started
        var target=c.item
        if !restartCreation { target.instance="" }
        let next=makeConsole(h,target,create:restartCreation,codex:restartCreation && c.requestedCodex,allowRecreate:!restartCreation)
        next.autoNegotiated=automatic
        next.lastOpened=c.lastOpened
        next.restoreLastAction(c.lastAction)
        next.resizeFont(fontSize)
        if c.terminal.frame.size.width > 120 && c.terminal.frame.size.height > 60 {
            next.terminal.setFrameSize(c.terminal.frame.size)
        }
        c.stop()
        consoles[index]=next
        if wasActive { activate(next) }
        else { recovery?.save() }
        return true
    }
    func jump(_ number:Int) {
        let ordered=openServers().flatMap(\.sessions)
        let index=number == 9 ? ordered.count-1:number-1
        if ordered.indices.contains(index) {activate(ordered[index])}
    }
    func navigate(_ delta:Int) {
        if !consoles.isEmpty {
            let current=consoles.firstIndex(where:{$0===active}) ?? -1
            activate(consoles[(current+delta+consoles.count)%consoles.count])
        }
    }
    func zoom(_ delta:Double) { fontSize=max(10,min(26,fontSize+delta)) }
    var sections:[(String,[Host])] {
        let list=hosts.filter{$0.matches(filter)}.sorted(by:Host.orderedByName)
        var groups:[(String,[Host])]=[]
        let stars=list.filter{pinned.contains($0.id)}
        if !stars.isEmpty {groups.append(("已置顶",stars))}
        let others=list.filter{!pinned.contains($0.id)}
        var seen=Set<String>()
        for h in others where seen.insert(h.group).inserted { groups.append((h.group,others.filter{$0.group==h.group})) }
        return groups
    }
}
