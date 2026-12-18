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
    static let key="openSessions.v2"
    private weak var model:Workspace?
    private let build:Int
    private var unavailable:[UpdateSessions.Tab]=[]
    private let network=NWPathMonitor()
    private var wake:NSObjectProtocol?
    private var pending=[Host:Task<Void,Never>]()
    private var actionSave:Task<Void,Never>?
    private var lastActionAt:ContinuousClock.Instant?
    private var suspended=false
    private var writable=true
    private static let delays=[2,5,15,30,60]

    init(_ model:Workspace,build:Int) {
        self.model=model
        self.build=build
    }

    func start() {
        guard let model else {return}
        let store=model.store
        let data=store.data(forKey:Self.key) ?? store.data(forKey:UpdateSessions.key)
        if let data,let snapshot=try? JSONDecoder().decode(UpdateSessions.self,from:data),
           snapshot.buildNumber>0 {
            guard snapshot.buildNumber<=build else {writable=false;return}
            // Keep imported hosts whose SSH config wasn't mounted at launch.
            unavailable=snapshot.tabs.filter { tab in
                !model.hosts.contains(where:{$0.id==tab.hostID})
            }
            model.resumeAfterUpdate(snapshot.tabs)
            save()
        }
        wake=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,
                                                               object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.networkReturned() }
        }
        network.pathUpdateHandler={ [weak self] path in
            Task { @MainActor in
                guard let self else {return}
                let wasOffline=self.suspended
                self.suspended=path.status != .satisfied
                if wasOffline && !self.suspended {self.networkReturned()}
            }
        }
        network.start(queue:DispatchQueue(label:"Relay.network"))
    }

    func save() {
        guard writable,let model else {return}
        let tabs=model.consoles.compactMap { c -> UpdateSessions.Tab? in
            guard c.item.hasInstanceID,!c.ended || c.disconnected,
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
        network.cancel()
        if let wake {NSWorkspace.shared.notificationCenter.removeObserver(wake)}
        actionSave?.cancel()
        for task in pending.values {task.cancel()}
        pending.removeAll()
        model=nil
    }

    func changed(_ c:Console) {
        guard let model,model.consoles.contains(c) else {return}
        save()
        guard c.disconnected else {return}
        // A rejected credential or host key needs user action. Don't keep trying.
        let tail=c.terminal.visibleRowsText(0..<256).suffix(10).joined(separator:" ")
        if ["Permission denied","Host key verification","IDENTIFICATION HAS CHANGED","Too many authentication failures"]
            .contains(where:tail.contains) {
            c.reconnectAttempts=0
            return
        }
        c.retryPending=true
        schedule(c.host)
    }

    private func waiting(_ host:Host)->[Console] {
        guard let model,model.hosts.contains(where:{$0.sameDestination(as:host) && $0.custom==host.custom}) else {return []}
        return model.consoles.filter {$0.host==host && $0.ended && $0.disconnected && $0.retryPending}
    }

    private func networkReturned() {
        guard let model else {return}
        for c in model.consoles where c.disconnected {
            if c.reconnectAttempts>=Self.delays.count {
                c.reconnectAttempts=0
                c.retryPending=true
            }
            if c.retryPending {schedule(c.host)}
        }
    }

    // Multiple panes on the same server share one read-only probe. Re-read
    // the current tabs after every await in case the user closed or replaced one.
    private func schedule(_ host:Host) {
        guard pending[host]==nil,!suspended,let count=waiting(host).map(\.reconnectAttempts).min() else {return}
        guard count<Self.delays.count else {
            for c in waiting(host) {c.retryPending=false}
            return
        }
        pending[host]=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(Self.delays[count]))} catch {return}
            guard let self else {return}
            defer {self.pending[host]=nil;self.schedule(host)}
            let batch=self.waiting(host)
            guard !self.suspended,!batch.isEmpty,let current=self.model?.hosts.first(where:{$0.id==host.id}) else {return}
            for c in batch {c.reconnectAttempts+=1}
            do {
                let inventory=try await SSH.inspect(current)
                guard self.model?.hosts.contains(current)==true else {return}
                for c in self.waiting(host) where batch.contains(c) {
                    self.resume(c,host:current,inventory:inventory)
                }
            } catch {
                guard (error as? RemoteFailure)?.temporary != true else {return}
                for c in self.waiting(host) where batch.contains(c) {
                    c.retryPending=false
                    c.reconnectAttempts=0
                    c.info=error.localizedDescription
                }
            }
        }
    }

    private func resume(_ c:Console,host:Host,inventory:Inventory) {
        guard let model,let index=model.consoles.firstIndex(of:c) else {return}
        let matched=inventory.entries.first(where:{$0.id==c.item.id && $0.instance==c.item.instance})
            ?? inventory.entries.first(where:{$0.id==c.item.id && $0.hasInstanceID})
        guard let live=matched else {
            c.needsNegotiation=true
            c.disconnected=false
            c.retryPending=false
            c.info=tr("The original session ended or was replaced. Check the server.")
            save()
            if model.active === c { c.onNeedsNegotiation?() }
            return
        }
        var target=c.item
        target.instance=live.instance
        let next=model.makeConsole(host,target,create:false,codex:false,resuming:true)
        next.reconnectAttempts=c.reconnectAttempts
        next.lastOpened=c.lastOpened
        next.restoreLastAction(c.lastAction)
        next.resizeFont(model.fontSize)
        next.terminal.setFrameSize(c.terminal.frame.size)
        c.stop()
        model.consoles[index]=next
        if model.active===c {model.active=next}
        else {next.launch(background:true)}
        save()
    }
}
