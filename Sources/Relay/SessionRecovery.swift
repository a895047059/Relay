import AppKit
import Network

extension Workspace {
    func startRecovery(build:Int=UpdateSessions.build) {
        guard build>0,recovery==nil else {return}
        let service=SessionRecovery(self,build:build)
        recovery=service
        service.start()
    }
}

/// An open tab outlives its local SSH process. Only explicitly closed tabs and
/// confirmed remote exits leave the workspace. Never recreate a remote job.
@MainActor final class SessionRecovery {
    nonisolated static let key="openSessions.v2"
    private struct PendingRetry {
        let id:UUID
        let task:Task<Void,Never>
        var sleeping:Bool
    }
    private weak var model:Workspace?
    private let build:Int
    private let delays:[Int]
    private let steadyDelay:Int
    private let foregroundDebounce:Duration
    private let inspect:@Sendable (Host) async throws -> Inventory
    private var unavailable:[UpdateSessions.Tab]=[]
    private let network=NWPathMonitor()
    private var wake:NSObjectProtocol?
    private var appActive:NSObjectProtocol?
    private var pending=[String:PendingRetry]()
    private var lastForegroundWake=[String:ContinuousClock.Instant]()
    private var actionSave:Task<Void,Never>?
    private var lastActionAt:ContinuousClock.Instant?
    private(set) var suspended=false
    private var writable=true
    private var monitoring=false
    nonisolated private static let defaultDelays=[2,5,15,30,60]
    nonisolated static let defaultSteadyDelay=60
    nonisolated static let defaultForegroundDebounce:Duration = .seconds(5)

    var isMonitoring:Bool { monitoring }

    init(_ model:Workspace,build:Int,delays:[Int]=SessionRecovery.defaultDelays,
         steadyDelay:Int=SessionRecovery.defaultSteadyDelay,
         foregroundDebounce:Duration=SessionRecovery.defaultForegroundDebounce,
         inspect:@escaping @Sendable (Host) async throws -> Inventory = { try await SSH.inspect($0) }) {
        self.model=model
        self.build=build
        self.delays=delays
        self.steadyDelay=max(0,steadyDelay)
        self.foregroundDebounce=foregroundDebounce
        self.inspect=inspect
    }

    private static func decodeSnapshot(from store:UserDefaults)->UpdateSessions? {
        for key in [Self.key,UpdateSessions.key] {
            if let data=store.data(forKey:key),
               let snapshot=try? JSONDecoder().decode(UpdateSessions.self,from:data),
               snapshot.buildNumber>0 {
                return snapshot
            }
        }
        return nil
    }

    func start() {
        guard let model else {return}
        if let snapshot=Self.decodeSnapshot(from:model.store) {
            if snapshot.buildNumber>build {
                writable=false
            } else {
                // Keep imported hosts whose SSH config wasn't mounted at launch.
                unavailable=snapshot.tabs.filter { tab in
                    !tab.isLocal && !model.hosts.contains(where:{$0.id==tab.hostID})
                }
                model.resumeAfterUpdate(snapshot.tabs)
                model.recoverOrphanLocalSessions()
                save()
            }
        } else {
            model.recoverOrphanLocalSessions()
        }
        monitoring=true
        wake=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,
                                                               object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.networkReturned() }
        }
        appActive=NotificationCenter.default.addObserver(forName:NSApplication.didBecomeActiveNotification,
                                                         object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.appBecameActive() }
        }
        network.pathUpdateHandler={ [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self,self.model != nil else {return}
                    self.updateNetworkPath(satisfied:self.network.currentPath.status == .satisfied)
                }
            }
        }
        network.start(queue:DispatchQueue(label:"Relay.network"))
    }

    func updateNetworkPath(satisfied:Bool) {
        let wasOffline=suspended
        suspended = !satisfied
        if wasOffline && !suspended { networkReturned() }
    }

    func save() {
        guard writable,let model else {return}
        let knownHostIDs=Set(model.hosts.map(\.id))
        unavailable.removeAll { knownHostIDs.contains($0.hostID) }
        let tabs=model.consoles.compactMap { c -> UpdateSessions.Tab? in
            if c.isLocal {
                guard c.item.kind == .zmx,!c.ended else {return nil}
                return .capture(c,active:c===model.active)
            }
            guard c.item.hasInstanceID,!c.ended || c.disconnected || c.needsNegotiation,
                  model.hosts.contains(where:{$0.sameDestination(as:c.host) && $0.custom==c.host.custom})
                  else {return nil}
            return .capture(c,active:c===model.active)
        }
        let snapshot=UpdateSessions(buildNumber:build,tabs:tabs+unavailable)
        guard let data=try? JSONEncoder().encode(snapshot) else {return}
        // Also persist an explicit empty list after closing the last tab.
        model.store.set(data,forKey:Self.key)
        model.store.removeObject(forKey:UpdateSessions.key)
    }

    func recordAction() {
        lastActionAt = .now
        guard actionSave==nil else {return}
        actionSave=Task { [weak self] in
            while !Task.isCancelled {
                do {try await Task.sleep(for:.seconds(5))} catch {return}
                guard let self else {return}
                guard let latest=self.lastActionAt else {break}
                if ContinuousClock.now - latest >= .seconds(2) {break}
            }
            guard let self else {return}
            self.actionSave=nil
            self.save()
        }
    }

    func shutdown() {
        save()
        monitoring=false
        network.cancel()
        if let wake {NSWorkspace.shared.notificationCenter.removeObserver(wake);self.wake=nil}
        if let appActive {NotificationCenter.default.removeObserver(appActive);self.appActive=nil}
        lastForegroundWake.removeAll()
        actionSave?.cancel();actionSave=nil
        for entry in pending.values {entry.task.cancel()}
        pending.removeAll()
        model=nil
    }

    func changed(_ c:Console) {
        guard let model,model.consoles.contains(c) else {return}
        save()
        guard c.disconnected else {return}
        // A rejected credential or host key needs user action. Don't keep trying.
        let tail=c.terminal.visibleTailNonEmptyText(limit:12).joined(separator:" ")
        if ["Permission denied","Host key verification","IDENTIFICATION HAS CHANGED","Too many authentication failures"]
            .contains(where:tail.contains) {
            c.authBlocked=true
            c.retryPending=false
            c.reconnectAttempts=0
            return
        }
        guard !c.authBlocked else {return}
        c.retryPending=true
        schedule(c.host.id)
    }

    private func waiting(_ hostID:String)->[Console] {
        guard let model else {return []}
        guard let current=model.hosts.first(where:{$0.id==hostID}) else {
            for c in model.consoles where c.host.id==hostID && c.retryPending {
                c.retryPending=false;c.reconnectAttempts=0
            }
            return []
        }
        var eligible=[Console]()
        for c in model.consoles where c.host.id==hostID && c.ended && c.disconnected && c.retryPending && !c.authBlocked {
            if current.sameDestination(as:c.host) && current.custom==c.host.custom {
                eligible.append(c)
            } else {
                c.retryPending=false;c.reconnectAttempts=0
            }
        }
        return eligible
    }

    private func wakeHost(_ hostID:String) {
        if let existing=pending[hostID],existing.sleeping {
            existing.task.cancel()
            pending.removeValue(forKey:hostID)
        }
        schedule(hostID,immediate:true)
    }

    func networkReturned() {
        guard let model,!suspended else {return}
        var hostIDs=Set<String>()
        for c in model.consoles where !c.isLocal && c.item.kind != .plain && c.ended && c.disconnected && !c.authBlocked {
            c.reconnectAttempts=0
            c.retryPending=true
            hostIDs.insert(c.host.id)
        }
        for hostID in hostIDs {
            wakeHost(hostID)
        }
    }

    func reconnectOnEnter(_ c:Console) {
        guard let model,model.consoles.contains(c),
              !c.isLocal,c.item.kind != .plain,c.ended,c.disconnected,!c.authBlocked else {return}
        guard let current=model.hosts.first(where:{$0.id==c.host.id}),
              current.sameDestination(as:c.host),current.custom==c.host.custom else {
            c.retryPending=false
            c.reconnectAttempts=0
            return
        }
        c.reconnectAttempts=0
        c.retryPending=true
        if suspended {
            // NWPathMonitor can lag behind real connectivity on macOS; let SSH verify.
            suspended=false
        }
        wakeHost(c.host.id)
    }

    func appBecameActive() {
        guard let model else {return}
        let now=ContinuousClock.now
        var hostIDs=Set<String>()
        for c in model.consoles where !c.isLocal && c.item.kind != .plain && c.ended && c.disconnected && !c.authBlocked {
            guard let current=model.hosts.first(where:{$0.id==c.host.id}),
                  current.sameDestination(as:c.host),current.custom==c.host.custom else {continue}
            if let last=lastForegroundWake[c.host.id], now - last < foregroundDebounce {
                continue
            }
            c.reconnectAttempts=0
            c.retryPending=true
            hostIDs.insert(c.host.id)
        }
        guard !hostIDs.isEmpty else {return}
        if suspended { suspended=false }
        for hostID in hostIDs {
            lastForegroundWake[hostID]=now
            wakeHost(hostID)
        }
    }

    private func retryDelay(forAttempt count:Int)->Int {
        count < delays.count ? delays[count] : steadyDelay
    }

    // Multiple panes on the same server share one read-only probe. Re-read
    // the current tabs after every await in case the user closed or replaced one.
    private func schedule(_ hostID:String,immediate:Bool=false) {
        guard pending[hostID]==nil,!suspended,let count=waiting(hostID).map(\.reconnectAttempts).min() else {return}
        let token=UUID()
        let delay=immediate ? 0 : retryDelay(forAttempt:count)
        let probe=inspect
        let task=Task { [weak self] in
            if delay>0 {
                do {try await Task.sleep(for:.seconds(delay))} catch {return}
            }
            guard let self,!Task.isCancelled,self.pending[hostID]?.id==token else {return}
            self.pending[hostID]?.sleeping=false
            defer {
                if self.pending[hostID]?.id==token {
                    self.pending[hostID]=nil
                    self.schedule(hostID)
                }
            }
            let batch=self.waiting(hostID)
            guard !self.suspended,!batch.isEmpty,let current=self.model?.hosts.first(where:{$0.id==hostID}) else {return}
            for c in batch {c.reconnectAttempts+=1}
            do {
                let inventory=try await probe(current)
                guard !Task.isCancelled,self.model?.hosts.contains(current)==true else {return}
                var background=[Console]()
                for c in self.waiting(hostID) {
                    if let next=self.resume(c,host:current,inventory:inventory) {
                        background.append(next)
                    }
                }
                if !background.isEmpty {
                    self.model?.launchBackgroundConsoles(background)
                }
            } catch {
                guard !Task.isCancelled else {return}
                guard (error as? RemoteFailure)?.temporary != true else {return}
                for c in self.waiting(hostID) where batch.contains(c) {
                    c.authBlocked=true
                    c.retryPending=false
                    c.reconnectAttempts=0
                    c.info=error.localizedDescription
                }
            }
        }
        pending[hostID]=PendingRetry(id:token,task:task,sleeping:delay>0)
    }

    private func resume(_ c:Console,host:Host,inventory:Inventory)->Console? {
        guard let model,let index=model.consoles.firstIndex(of:c) else {return nil}
        let matched:RemoteSession?
        if c.item.hasInstanceID {
            matched=inventory.entries.first(where:{$0.id==c.item.id && $0.instance==c.item.instance})
                ?? inventory.entries.first(where:{$0.id==c.item.id && $0.hasInstanceID})
        } else {
            matched=inventory.entries.first(where:{$0.id==c.item.id && $0.hasInstanceID})
        }
        guard let live=matched else {
            c.needsNegotiation=true
            c.disconnected=false
            c.retryPending=false
            c.info=tr("The original session ended or was replaced. Check the server.")
            save()
            if model.active === c { c.onNeedsNegotiation?() }
            return nil
        }
        var target=c.item
        target.instance=live.instance
        let next=model.makeConsole(host,target,create:false,codex:false,resuming:true)
        next.reconnectAttempts=c.reconnectAttempts
        next.lastOpened=c.lastOpened
        next.restoreLastAction(c.lastAction)
        next.resizeFont(model.fontSize)
        if c.terminal.frame.size.width > 120 && c.terminal.frame.size.height > 60 {
            next.terminal.setFrameSize(c.terminal.frame.size)
        }
        c.stop()
        model.consoles[index]=next
        let isForeground = model.active===c
        if isForeground {model.active=next}
        save()
        return isForeground ? nil : next
    }
}
