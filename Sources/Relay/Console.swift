import AppKit
import SwiftUI
import SwiftTerm
import Observation
import os

@MainActor @Observable final class ConsoleIdleClock {
    var revision=0
}

@MainActor final class Console: NSObject, ObservableObject, Identifiable, LocalProcessTerminalViewDelegate {
    let id = UUID()
    let host: Host
    let localShell:LocalShell?
    var isLocal:Bool {localShell != nil}
    private(set) var item: RemoteSession
    let resuming:Bool
    let terminal: RelayTerminal
    var inputRevision=0
    private(set) var lastAction=Date()
    let idleClock=ConsoleIdleClock()
    func restoreLastAction(_ date:Date) { lastAction=min(Date(),date); idleClock.revision &+= 1 }
    func recordAction() {
        let now=Date()
        let stale=now.timeIntervalSince(lastAction) >= 60
        lastAction=now
        if stale {
            DispatchQueue.main.async { [weak self] in self?.idleClock.revision &+= 1 }
        }
        onAction?()
    }
    var lastOpened=DispatchTime.now().uptimeNanoseconds
    @Published var activity=SessionActivity.idle
    var pendingFinish:DispatchWorkItem?
    var isViewing:(()->Bool)?
    @Published var pendingPaths:String?
    let command: String?
    let requestedCreation: Bool
    let requestedCodex: Bool
    @Published var waiting=false
    var connectionLabel:String {
        if isLocal {return ended ? tr("Local terminal closed"):connected ? tr("Local Terminal"):tr("Starting local terminal…")}
        if retryPending {return tr("Connection lost. Waiting to reconnect…")}
        if ended {return tr("Connection closed")}
        if connected {return item.kind.rawValue}
        if waiting {return started ? tr("No response from the server yet"):tr("Terminal not started")}
        return tr("Connecting…")
    }
    @Published var ended = false
    @Published var title = ""
    var liveTaskTitle:String? { RemoteSession.liveTitle(title,program:item.program) }
    var displayName:String { liveTaskTitle ?? item.displayName }
    var subtitle:String { displayName == item.name ? title:item.name }
    @Published var question = false
    @Published var connected = false
    @Published var localSelection = false
    @Published var info = ""
    var files:FileWindow?
    var reportedDirectory=""
    let uploadMeter=UploadMeter()
    @Published var sending = false
    var started = false
    private var unlock:MacUnlock?
    @Published var unlockNotice=""
    private func handleUnlock(_ title:String)->Bool {
        guard let prefix=unlock?.prefix,title.hasPrefix(prefix),!ended else {return false}
        let status=String(title.dropFirst(prefix.count))
        if let key=unlock?.challenge(title),let ref=host.unlockReference {
            let deadline=Date().addingTimeInterval(14)
            unlockNotice=tr("Unlocking remote keychain…")
            Task { [weak self] in
                let packet=await Task.detached(priority:.userInitiated) {
                    LoginStore.password(ref).flatMap{MacUnlock.seal($0,publicKey:key)}
                }.value
                guard let self,!self.ended,self.unlock?.prefix==prefix,Date()<deadline else {return}
                self.terminal.process.send(data:Array(((packet ?? "")+"\n").utf8)[...])
            }
        } else if status=="open" || status=="unavailable" || status=="failed" {
            unlock=nil
            if status=="open" {
                unlockNotice=item.kind != .plain && !requestedCreation ? tr("Unlocked for this SSH connection. If an older session still asks you to sign in, unlock it there or start a new session."):tr("Remote keychain unlocked")
            } else {
                unlockNotice=status=="unavailable" ? tr("Could not unlock automatically. Check the remote Mac’s username and command line tools."):tr("Could not unlock the remote keychain. You can keep working or edit the server to check the password.")
            }
        }
        return true
    }
    var closeRequested:(()->Void)?
    var onAction:(()->Void)?
    var onSessionChange:(()->Void)?
    var onNeedsNegotiation:(()->Void)?
    var disconnected=false
    var authBlocked=false
    var needsNegotiation=false
    var autoNegotiated=false
    var reconnectAttempts=0
    @Published var retryPending=false
    static let transientDisconnectMarkers = [
        "closed by remote host",
        "Broken pipe",
        "Connection reset",
        "Connection timed out",
        "Operation timed out",
        "Connection refused",
        "No route to host",
        "Network is unreachable",
        "kex_exchange_identification"
    ]
    static func hasTransientDisconnectOutput(_ text:String)->Bool {
        let lower=text.lowercased()
        return transientDisconnectMarkers.contains { lower.contains($0.lowercased()) }
    }
    var onChange: (() -> Void)?
    private let negotiatedConnection:Bool
    let mismatchNonce:String?
    private var resumeIdentityMismatch=false
    private var sampling: DispatchSourceUserDataAdd?
    private let outputQueued = OSAllocatedUnfairLock(initialState:false)
    private var identityTask:Task<Void,Never>?
    private var uploadTask:Task<Void,Never>?
    private var fontSize:Double = 14
    private var lettering=TerminalLettering.saved
    private var fontFamily=TerminalFont.saved()
    private var lineHeight:Double = WindowSurface.clampLineHeight(UserDefaults.standard.object(forKey:"terminalLineHeight") as? Double ?? 1.0)
    private var appliedOpacity:Double = 1.0
    private var appliedTranslucentCells:Bool = true
    init(host:Host,item:RemoteSession,create:Bool,codex:Bool=false,resuming:Bool=false,allowRecreate:Bool=false,localShell:LocalShell?=nil) {
        self.localShell=localShell
        self.resuming=resuming
        self.host=host; self.item=item; requestedCreation=create; requestedCodex=codex
        negotiatedConnection = localShell == nil && !resuming && !create && item.kind != .plain
        let nonce = (localShell == nil && resuming && item.kind != .plain) ? "RelayMismatch-"+UUID().uuidString : nil
        mismatchNonce = nonce
        if localShell != nil {command=nil}
        else if resuming {command=SessionTarget(host:host,entry:item).resumeCommand(mismatchNonce:nonce)}
        else if create {command=SSH.command(item,create:true,codex:codex)}
        else if item.kind != .plain {command=SessionTarget(host:host,entry:item).connectCommand(allowRecreate:allowRecreate)}
        else {command=nil}
        var options=TerminalOptions(scrollback:10000,regionalIndicatorWidth:item.kind == .tmux ? .narrow:.wide)
        options.legacyTrigramWidth = item.kind == .tmux && item.legacySymbols
        let initialFont=TerminalFont.resolve(family:fontFamily,size:14,lettering:lettering)
        terminal = RelayTerminal(frame:CGRect(x:0,y:0,width:800,height:540),font:initialFont,options:options)
        super.init()
        terminal.fallbackFonts=TerminalFont.fallbackFonts(for:fontFamily,size:14)
        terminal.lineSpacing=CGFloat(lineHeight)
        terminal.fontSmoothing=lettering == .soft
        terminal.owner=self
        terminal.registerForDraggedTypes([.fileURL]+TerminalClipboard.imageTypes)
        terminal.processDelegate=self
        terminal.optionAsMetaKeyForFunctionalKeys=true
        let initialTheme=TerminalTheme.saved()
        let initialOpacity=WindowSurface.clampOpacity(UserDefaults.standard.object(forKey:"terminalOpacity") as? Double ?? 1.0)
        let initialTranslucentCells=UserDefaults.standard.object(forKey:"terminalTranslucentCells") as? Bool ?? true
        appliedOpacity=initialOpacity
        appliedTranslucentCells=initialTranslucentCells
        initialTheme.install(terminal,improve:UserDefaults.standard.object(forKey:"terminalContrast") as? Bool ?? true,
                             opacity:initialOpacity,translucentCells:initialTranslucentCells)
        dark=initialTheme.dark
        let signal=DispatchSource.makeUserDataAddSource(queue:.main)
        signal.setEventHandler { [weak self] in self?.scheduleRead() }
        signal.resume()
        sampling=signal
        let queued=outputQueued
        terminal.setProcessOutputHandler {
            let shouldWake=queued.withLock { pending -> Bool in
                if pending {return false}
                pending=true
                return true
            }
            if shouldWake {signal.add(data:1)}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+15) { [weak self] in
            guard let self, !self.connected, !self.ended else {return}
            self.waiting=true
        }
    }
    private var scheduled=false
    private var samplingNow=false
    private var sampleAgain=false
    private func scheduleRead() {
        guard !ended else {outputQueued.withLock{$0=false};return}
        if samplingNow {sampleAgain=true;return}
        guard !scheduled else {return}
        scheduled=true
        let typingActive = isViewing?() == true && Date().timeIntervalSince(lastAction) < 0.9
        let delay:TimeInterval = typingActive ? 0.85 : 0.35
        DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
            guard let self else {return}
            self.scheduled=false
            self.outputQueued.withLock{$0=false}
            guard !self.ended else {return}
            self.samplingNow=true
            Task { [terminal=self.terminal] in
                // Scan from bottom skipping blank lines under a single terminalLock so
                // upper-screen output in tall windows is never missed while bounding copies.
                let (running,question)=await Task.detached(priority:.userInitiated) {
                    let text=terminal.visibleTailNonEmptyText(limit:24).joined(separator:"\n")
                    let tail=text.suffix(2500)
                    return (SessionActivity.running(in:text),tail.contains("to answer") && tail.contains("question"))
                }.value
                self.samplingNow=false
                guard !self.ended else {return}
                self.updateActivity(running:running)
                if self.question != question {self.question=question}
                if !self.connected {
                    self.waiting=false;self.connected=true
                    if self.requestedCreation || self.negotiatedConnection || self.item.instance.isEmpty {
                        self.startIdentitySync()
                    }
                }
                let moreOutput=self.outputQueued.withLock{$0}
                if self.sampleAgain || moreOutput {self.sampleAgain=false;self.scheduleRead()}
            }
        }
    }
    private func startIdentitySync() {
        guard item.kind != .plain,identityTask == nil else {return}
        identityTask=Task { [weak self] in
            await self?.syncSessionIdentity()
        }
    }
    func adoptSessionIdentity(_ instance:String) {
        guard !ended,item.kind != .plain else {return}
        var candidate=item;candidate.instance=instance
        guard candidate.hasInstanceID else {return}
        identityTask?.cancel();identityTask=nil
        if item.instance != instance {
            item.instance=instance
            onSessionChange?()
        }
        // Session is confirmed live on the server; re-arm future one-shot negotiation.
        autoNegotiated=false
    }
    private func syncSessionIdentity() async {
        defer { identityTask=nil }
        guard item.kind != .plain else {return}
        if let localShell {
            for delay in [0,1,2,5] {
                if delay>0 {
                    do {try await Task.sleep(for:.seconds(delay))} catch {return}
                }
                guard !Task.isCancelled,!ended else {return}
                let sessionName=item.name
                let live=await Task.detached(priority:.utility) {
                    localShell.listLiveZmxSessions().first(where:{$0.name==sessionName && $0.hasInstanceID})
                }.value
                guard !Task.isCancelled,!ended else {return}
                if let live {
                    adoptSessionIdentity(live.instance)
                    return
                }
            }
            return
        }
        // The first PTY output can precede registration in the remote list (or interactive auth).
        for delay in [0,1,3,8,20,45] {
            if delay>0 {
                do {try await Task.sleep(for:.seconds(delay))} catch {return}
            }
            guard !Task.isCancelled,!ended else {return}
            guard let list=try? await SSH.inspect(host),!Task.isCancelled,!ended,
                  let live=list.entries.first(where:{$0.id==item.id}),live.hasInstanceID,live.connected else {continue}
            adoptSessionIdentity(live.instance)
            return
        }
    }
    func resizeFont(_ size:Double,style:TerminalLettering?=nil,family:String?=nil,lineHeight newLineHeight:Double?=nil,force:Bool=false) {
        let nextStyle=style ?? lettering
        let nextFamily=family ?? fontFamily
        let nextLine=WindowSurface.clampLineHeight(newLineHeight ?? lineHeight)
        let familyChanged = nextFamily != fontFamily
        let fontChanged = force || size != fontSize || nextStyle != lettering || familyChanged
        let lineChanged = abs(nextLine - lineHeight) > 0.001
        guard fontChanged || lineChanged else {return}
        fontSize=size;lettering=nextStyle;fontFamily=nextFamily;lineHeight=nextLine
        if fontChanged {
            terminal.fontSmoothing=nextStyle == .soft
            if familyChanged || force {
                terminal.fallbackFonts=TerminalFont.fallbackFonts(for:nextFamily,size:size)
            }
            terminal.font=TerminalFont.resolve(family:nextFamily,size:size,lettering:nextStyle)
        }
        if lineChanged {
            terminal.lineSpacing=CGFloat(nextLine)
        }
    }
    @Published var frameSelected=false
    var dark=false
    weak var surround: TerminalSurround?
    func frameFocus() { surround?.selectFrame() }
    func apply(_ theme:TerminalTheme,contrast:Bool,opacity:Double=1.0,translucentCells:Bool=true) {
        dark=theme.dark
        appliedOpacity=WindowSurface.clampOpacity(opacity)
        appliedTranslucentCells=translucentCells
        theme.install(terminal,improve:contrast,opacity:appliedOpacity,translucentCells:translucentCells)
    }
    func updateSurface(opacity:Double,translucentCells:Bool) {
        let clamped=WindowSurface.clampOpacity(opacity)
        let opacityChanged = abs(clamped - appliedOpacity) > 0.0005
        let cellChanged = translucentCells != appliedTranslucentCells
        guard opacityChanged || cellChanged else {return}
        appliedOpacity=clamped
        appliedTranslucentCells=translucentCells
        let nextTranslucentCells = clamped < 0.999 && translucentCells
        if terminal.translucentCellBackgrounds != nextTranslucentCells {
            terminal.translucentCellBackgrounds = nextTranslucentCells
        }
        if opacityChanged {
            terminal.backgroundOpacity = CGFloat(clamped)
        }
    }
    func focus() {
        if frameSelected {frameSelected=false}
        terminal.window?.makeFirstResponder(terminal)
    }
    func launch(background:Bool=false) {
        guard !ended,!started,(background && resuming) || terminal.window != nil,
              terminal.bounds.width>120 else {return}
        started=true
        if reconnectAttempts>0 || autoNegotiated {
            DispatchQueue.main.asyncAfter(deadline:.now()+60) { [weak self] in
                if let self,self.connected,!self.ended {
                    self.reconnectAttempts=0
                    self.autoNegotiated=false
                }
            }
        }
        try? terminal.setUseMetal(true)
        var env=ProcessInfo.processInfo.environment
        env["TERM"]="xterm-256color";env["COLORTERM"]="truecolor";env["LANG"]="en_US.UTF-8"
        env["COLORFGBG"]=dark ? "15;0":"0;15";env["TERM_PROGRAM"]="Relay"
        let allow = ["TERM","COLORTERM","LANG","COLORFGBG","TERM_PROGRAM","HOME","USER","LOGNAME","SSH_AUTH_SOCK","PATH","TMPDIR","SHELL"]
        var filtered=env.filter {allow.contains($0.key)}
        if let localShell {
            localShell.start(terminal,environment:filtered,sessionName:item.kind == .zmx ? item.name:nil)
            if item.kind == .zmx && item.instance.isEmpty { startIdentitySync() }
            if !background {focus()}
            return
        }
        LoginStore.configure(host,environment:&filtered,interactive:!resuming)
        let args=interactiveArguments()
        terminal.startProcess(executable:"/usr/bin/ssh",args:args,
                              environment:filtered.map { $0.key+"="+$0.value })
        if !background {focus()}
    }
    func interactiveArguments()->[String] {
        var args=SSH.args(host,command)
        if host.unlockReference != nil {
            let attempt=MacUnlock()
            unlock=attempt
            args=["-o","StrictHostKeyChecking=yes","-o","ControlPath=none","-o","ControlMaster=no"] +
                SSH.args(host,attempt.command(command,user:host.user))
            DispatchQueue.main.asyncAfter(deadline:.now()+45) { [weak self] in
                guard let self,!self.ended,self.unlock?.prefix==attempt.prefix else {return}
                self.unlock=nil
                self.unlockNotice=tr("No unlock response. Check the remote keychain.")
            }
        }
        if resuming {
            args=["-o","StrictHostKeyChecking=yes","-o",host.usesKeychain ? "BatchMode=no":"BatchMode=yes"]+args
        }
        return args
    }
    func stop() {
        files?.dismiss();files=nil
        onSessionChange=nil
        onNeedsNegotiation=nil
        identityTask?.cancel();identityTask=nil
        if let uploadTask {
            uploadTask.cancel()
            self.uploadTask=nil
            uploadMeter.finish(success:false)
            sending=false
        }
        terminal.setProcessOutputHandler(nil)
        sampling?.cancel();sampling=nil;pendingFinish?.cancel();pendingFinish=nil
        if started && !ended {
            if isLocal && item.kind == .plain {LocalShell.hangUp(pid:terminal.process.shellPid)}
            terminal.terminate()
        }
        ended=true
    }
    func answer() {
        guard !ended else {return}
        terminal.send(txt:"\u{1b}[1;3A")
        focus()
    }
    func toggleSelect() {
        localSelection.toggle()
        terminal.allowMouseReporting = !localSelection
        focus()
    }
    func upload(_ url:URL) {
        if isLocal {receive(.files([url]));return}
        let targetHost=host
        startUpload(pasteboard:.general) { progress in
            try await SSH.upload(targetHost,file:url,progress:progress)
        }
    }
    func startUpload(pasteboard:NSPasteboard = .general,
                     perform:@escaping @Sendable (@escaping UploadReceipt.Observer) async throws -> String) {
        guard !sending,!ended else {return}
        sending=true;info=""
        let progress=uploadMeter.begin()
        uploadTask?.cancel()
        uploadTask=Task { [weak self] in
            defer {
                if let self {
                    self.uploadTask=nil
                    self.sending=false
                }
            }
            do {
                let path=try await perform(progress)
                guard let self,!Task.isCancelled,!self.ended else {return}
                self.uploadMeter.finish(success:true)
                pasteboard.clearContents()
                pasteboard.setString(path,forType:.string)
                self.info=tr("Uploaded. Remote path copied.")
                if self.terminal.window?.isKeyWindow==true {self.focus()}
            } catch is CancellationError {
                self?.uploadMeter.finish(success:false)
            } catch {
                guard let self,!self.ended else {return}
                self.uploadMeter.finish(success:false)
                self.info=error.localizedDescription
                if self.terminal.window?.isKeyWindow==true {self.focus()}
            }
        }
    }
    func chooseFile() {
        let panel=NSOpenPanel()
        panel.canChooseDirectories=isLocal;panel.allowsMultipleSelection=isLocal
        guard let w=terminal.window else { return }
        panel.beginSheetModal(for:w) { [weak self] response in
            guard response == .OK,let self,let url=panel.url else {return}
            if isLocal {focus();receive(.files(panel.urls))} else {upload(url)}
        }
    }
    func processTerminated(source:TerminalView,exitCode:Int32?) {
        guard !ended else {return}
        if resuming && resumeIdentityMismatch && !autoNegotiated && exitCode == 1 && item.kind != .plain {
            needsNegotiation=true
        }
        if !isLocal && item.kind != .plain && !needsNegotiation && exitCode != 0 {
            if exitCode == 255 || exitCode == nil || exitCode == 129 || exitCode == 130 {
                disconnected = true
            } else {
                let tail=terminal.visibleTailNonEmptyText(limit:12).joined(separator:" ")
                disconnected = Self.hasTransientDisconnectOutput(tail)
            }
        } else {
            disconnected = false
        }
        if let uploadTask {
            uploadTask.cancel()
            self.uploadTask=nil
        }
        uploadMeter.finish(success:false)
        if sending {sending=false}
        finishActivity(exited:true);ended=true;connected=false;question=false;onChange?()
        if let localShell,item.kind == .zmx {
            let name=item.name
            let instance=item.instance
            Task.detached(priority:.utility) { localShell.cleanupEndedZmxSession(name:name,instance:instance) }
        }
        onSessionChange?()
        if needsNegotiation { onNeedsNegotiation?() }
    }
    func processFailedToStart(source:TerminalView,error:LocalProcessError) {
        guard !ended else {return}
        if let uploadTask {
            uploadTask.cancel()
            self.uploadTask=nil
        }
        uploadMeter.finish(success:false)
        if sending {sending=false}
        if isLocal {info=tr("Could not start the local shell. Check your account’s login shell.")}
        disconnected = !isLocal && item.kind != .plain
        finishActivity(exited:true);ended=true;onChange?()
        onSessionChange?()
    }
    func setTerminalTitle(source:LocalProcessTerminalView,title:String) {
        if let mismatchNonce,title == mismatchNonce {
            resumeIdentityMismatch=true
            return
        }
        if handleUnlock(title) {return}
        let s=String(title.filter{!$0.isNewline && !$0.isASCIIControl}.prefix(180))
        if self.title != s {
            let previous=displayName
            self.title=s
            if previous != displayName {onChange?()}
        }
    }
    func sizeChanged(source:LocalProcessTerminalView,newCols:Int,newRows:Int) {}
    func hostCurrentDirectoryUpdate(source:TerminalView,directory:String?) {
        reportedDirectory=directory.flatMap { value in
            value.hasPrefix("/") ? value : URL(string:value).flatMap {$0.isFileURL ? $0.path:nil}
        } ?? ""
    }
}
private extension Character {
    var isASCIIControl:Bool { asciiValue.map { $0 < 32 || $0 == 127 } ?? false }
}

struct TerminalPanel: NSViewRepresentable {
    struct Config: Equatable {
        let consoleID: UUID
        let size: Double
        let fontFamily: String
        let lineHeight: Double
        let backgroundRGB: Int
        let opacity: Double
        let padding: TerminalPadding
    }
    final class Coordinator {
        var applied: Config?
        var applyCount = 0
    }
    let console:Console
    let size:Double
    let fontFamily:String
    let lineHeight:Double
    let backgroundRGB:Int
    let opacity:Double
    let padding:TerminalPadding
    let back:()->Void
    var config: Config {
        Config(consoleID:console.id,size:size,fontFamily:fontFamily,lineHeight:lineHeight,
               backgroundRGB:backgroundRGB,opacity:opacity,padding:padding)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context:Context) -> NSView {
        // Keep the current terminal size until SwiftUI supplies the actual panel bounds.
        let container=TerminalSurround(frame:.zero)
        container.updateBackground(TerminalTheme.rgb(backgroundRGB),opacity:opacity,padding:padding)
        let term=console.terminal
        term.removeFromSuperview()
        container.console=console;container.back=back;console.surround=container
        term.autoresizingMask=[]
        container.addSubview(term)
        context.coordinator.applied=config
        return container
    }
    func applyUpdate(to nsView:NSView,coordinator:Coordinator) {
        guard let surround=nsView as? TerminalSurround else {return}
        surround.back=back
        let switchedConsole = surround.console !== console
        if switchedConsole {
            if let previous=surround.console {
                if previous.surround === surround { previous.surround=nil }
                if previous.terminal.superview === surround { previous.terminal.removeFromSuperview() }
            }
            let term=console.terminal
            if term.superview !== surround {
                term.removeFromSuperview()
                term.autoresizingMask=[]
                surround.addSubview(term)
            }
            surround.console=console
            console.surround=surround
        }
        let next=config
        if switchedConsole || coordinator.applied != next {
            coordinator.applied=next
            coordinator.applyCount += 1
            console.resizeFont(size,family:fontFamily,lineHeight:lineHeight)
            surround.updateBackground(TerminalTheme.rgb(backgroundRGB),opacity:opacity,padding:padding)
            if switchedConsole { surround.fitTerminal() }
        }
        if !console.started {surround.prepareTerminal()}
    }
    func updateNSView(_ nsView:NSView,context:Context) {
        applyUpdate(to:nsView,coordinator:context.coordinator)
    }
    func sizeThatFits(_ proposal:ProposedViewSize,nsView:NSView,context:Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by:CGSize(width:760,height:500))
    }
}
