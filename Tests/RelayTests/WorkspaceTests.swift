import XCTest
@testable import Relay

final class WorkspaceTests:XCTestCase {
    func testOldHosts() throws {
        let legacy=Data(#"{"id":"dev","name":"开发","group":"我的服务器","address":"localhost","user":"test","port":"2022","custom":true}"#.utf8)
        let h=try JSONDecoder().decode(Host.self,from:legacy)
        XCTAssertEqual(h.method,.automatic)
        XCTAssertNil(h.secretID)
        XCTAssertEqual(h.arguments,["-p","2022","-l","test","--","localhost"])
    }
    func testHostEdits() throws {
        let h=Host(id:"old",name:"旧",group:"个人",address:"server",user:"demo",port:"22")
        var edit=h
        edit.name="新";edit.port="2223";edit.overrides=true;edit.login = .key;edit.identity="/private/a key"
        XCTAssertTrue(edit.arguments.contains("HostName=server"))
        XCTAssertTrue(edit.arguments.contains("2223"))
        XCTAssertTrue(edit.arguments.contains("/private/a key"))
        XCTAssertEqual(edit.arguments.last,"old")
        XCTAssertTrue(edit.arguments.contains("PreferredAuthentications=publickey"))
        XCTAssertFalse(edit.sameDestination(as:h))
        var original=h
        original.login = .password;original.secretID=UUID().uuidString
        edit.login = .password
        XCTAssertThrowsError(try edit.finalized(from:original,password:"",removePassword:false))
        XCTAssertTrue(original.batchOptions.contains("BatchMode=no"))
    }
    func testPreviewParsing() {
        let view=ScreenPreview("\u{1b}[31m下载 42%\u{1b}[0m\nWorking (1h 03m 32s • esc to interrupt)\n› Ask Codex to do anything\n95% context left")
        XCTAssertEqual(view.lines.first,"下载 42%")
        XCTAssertEqual(view.status,"运行中")
        XCTAssertEqual(view.time,"1h 03m 32s")
        XCTAssertEqual(view.percent,42)
        XCTAssertNil(ScreenPreview("85% context left").percent)
        XCTAssertNil(ScreenPreview("GPU 66% CPU 32%").percent)
        XCTAssertEqual(ScreenPreview("shift+← to answer").status,"待回复")
        XCTAssertEqual(ScreenPreview("下载 100%").percent,100)
        XCTAssertEqual(ScreenPreview("完成 0%").percent,0)
        XCTAssertNil(ScreenPreview("progress 120%").percent)
        XCTAssertEqual(ScreenPreview((0...250).map(String.init).joined(separator:"\n")).lines.count,8)
    }
    func testReadOnlyCommand() {
        let script=PreviewConnection.script([.init(kind:.tmux,name:"work-3"),.init(kind:.zmx,name:"新建"),.init(kind:.zmx,name:"-bad;error")])
        XCTAssertTrue(script.contains("capture-pane -p -t '=work-3:'"))
        XCTAssertTrue(script.contains("history --screen '新建'"))
        for forbidden in ["send-keys","attach","-bad","kill-","resize-","error"] {XCTAssertFalse(script.contains(forbidden))}
    }
    func testThemes() throws {
        let t=try XCTUnwrap(TerminalTheme.parse("background = #010203\nforeground = fefefe\npalette = 2=#123abc\ncommand = ignored\npalette = 300=#feffff",name:"测试"))
        XCTAssertTrue(t.dark)
        XCTAssertEqual(t.palette[2],0x123abc)
        XCTAssertEqual(t.palette.count,16)
        XCTAssertNil(TerminalTheme.parse("command = ignored",name:"bad"))
        for theme in TerminalTheme.presets {
            let a=TerminalTheme.luminance(theme.bg),b=TerminalTheme.luminance(theme.fg)
            XCTAssertGreaterThan((max(a,b)+0.05)/(min(a,b)+0.05),10)
        }
    }

    @MainActor func testAppearancePropertiesRejectNaNAndInfinity() throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let m=Workspace(store:store)
        for bad in [Double.nan, .infinity, -.infinity, 0.0, 2.5] {
            m.backgroundOpacity=bad
            XCTAssertTrue(m.backgroundOpacity.isFinite)
            XCTAssertTrue((WindowSurface.minOpacity...WindowSurface.maxOpacity).contains(m.backgroundOpacity))
            _ = Int((m.backgroundOpacity * 100).rounded())

            m.lineHeight=bad
            XCTAssertTrue(m.lineHeight.isFinite)
            XCTAssertTrue((WindowSurface.minLineHeight...WindowSurface.maxLineHeight).contains(m.lineHeight))

            m.fontSize=bad
            XCTAssertTrue(m.fontSize.isFinite)
            XCTAssertTrue((10.0...26.0).contains(m.fontSize))
        }
    }

    @MainActor func testDeleteLastServerThenCloseOrBackClearsActive() throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let m=Workspace(store:store)
        let custom=Host(id:"solo-custom",name:"Solo",group:"我的服务器",address:"192.0.2.9",user:"dev",port:"22",custom:true)
        let session=RemoteSession(kind:.tmux,name:"work",instance:"1-2-$0")

        // Force single custom host list without ~/.ssh/config interference.
        m.hosts=[custom];m.selected=custom
        m.open(custom,session)
        let first=try XCTUnwrap(m.active)
        m.hosts=[];m.selected=nil
        m.back()
        XCTAssertNil(m.active)
        XCTAssertTrue(m.sidebar)

        m.activate(first)
        m.selected=nil
        m.close(first,force:true)
        XCTAssertNil(m.active)
        XCTAssertTrue(m.sidebar)
        XCTAssertTrue(m.consoles.isEmpty)
    }

    @MainActor func testOpenReplacingEndedConsoleStopsStaleConsole() throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let m=Workspace(store:store)
        let h=Host(id:"stale",name:"Stale",group:"SSH",address:"192.0.2.8")
        let entry=RemoteSession(kind:.zmx,name:"work",instance:"10-20")
        m.hosts=[h];m.selected=h
        m.open(h,entry)
        let stale=try XCTUnwrap(m.active)
        stale.pendingFinish=DispatchWorkItem {}
        stale.ended=true
        m.active=nil

        m.open(h,entry)
        let fresh=try XCTUnwrap(m.active)
        XCTAssertFalse(fresh === stale)
        XCTAssertNil(stale.onSessionChange)
        XCTAssertNil(stale.onNeedsNegotiation)
        XCTAssertNil(stale.pendingFinish)
        fresh.stop()
    }

    @MainActor func testConsoleUploadCancelledOnStopDoesNotOverwritePasteboard() async throws {
        let h=Host(id:"up",name:"Upload",group:"SSH",address:"192.0.2.10")
        let c=Console(host:h,item:RemoteSession(kind:.zmx,name:"work",instance:"1-2"),create:false)
        let board=NSPasteboard(name:.init("dev.lyq.relay.test."+UUID().uuidString))
        board.clearContents()
        board.setString("original-clipboard",forType:.string)

        let started=expectation(description:"upload started")
        c.startUpload(pasteboard:board) { _ in
            started.fulfill()
            try await Task.sleep(for:.milliseconds(200))
            return "/tmp/should-not-be-copied.txt"
        }
        await fulfillment(of:[started],timeout:1.0)
        XCTAssertTrue(c.sending)
        c.stop()
        XCTAssertFalse(c.sending)
        try await Task.sleep(for:.milliseconds(260))
        XCTAssertEqual(board.string(forType:.string),"original-clipboard")
        XCTAssertEqual(c.info,"")
    }

    @MainActor func testWindowShortcutGuardBlocksSheetsAndFileWindow() {
        let h=Host(id:"fw",name:"Files",group:"SSH")
        let fw=FileWindow(host:h,session:RemoteSession(kind:.plain,name:"SSH"))
        let fileWin=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:[.titled],backing:.buffered,defer:false)
        fileWin.delegate=fw
        let mainWin=NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:600),styleMask:[.titled],backing:.buffered,defer:false)

        XCTAssertTrue(WindowShortcutGuard.isFileWindow(fileWin))
        XCTAssertFalse(WindowShortcutGuard.isFileWindow(mainWin))
        XCTAssertFalse(WindowShortcutGuard.allowsMainWindowCommand(sheet:nil,keyWindow:fileWin))
        XCTAssertFalse(WindowShortcutGuard.allowsMainWindowCommand(sheet:.create,keyWindow:mainWin))
        XCTAssertFalse(WindowShortcutGuard.allowsMainWindowCommand(sheet:.prefs,keyWindow:nil))
        XCTAssertTrue(WindowShortcutGuard.allowsMainWindowCommand(sheet:nil,keyWindow:mainWin))
        XCTAssertTrue(WindowShortcutGuard.allowsMainWindowCommand(sheet:nil,keyWindow:nil))
    }

    @MainActor func testRegisteredFontsChangedReappliesConsoleTypography() throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let m=Workspace(store:store)
        let h=Host(id:"font",name:"Font",group:"SSH")
        m.hosts=[h];m.selected=h
        m.open(h,RemoteSession(kind:.plain,name:"SSH"))
        let c=try XCTUnwrap(m.active)
        defer { c.stop() }
        c.terminal.font=NSFont.systemFont(ofSize:24)
        m.handleRegisteredFontsChanged()
        let expected=TerminalFont.resolve(family:m.fontFamily,size:m.fontSize,lettering:m.lettering)
        XCTAssertEqual(c.terminal.font.fontName,expected.fontName)
        XCTAssertEqual(c.terminal.font.pointSize,expected.pointSize,accuracy:0.1)
    }

    func testPreviewConnectionHandlesBrokenPipeStopAndSigkillEscalation() async throws {
        // 1. Immediate-exit process: writing "read\n" must throw an error instead of crashing via SIGPIPE.
        let dead=PreviewConnection(executable:"/bin/sh",arguments:["-c","exit 0"],keys:["tmux:a"])
        try dead.start()
        try await Task.sleep(for:.milliseconds(50))
        do {
            _ = try await dead.frame(timeoutSeconds:1.0)
            XCTFail("Expected frame() to fail when subprocess already exited")
        } catch {
            // Expected error without SIGPIPE crash.
        }
        dead.stop()

        // 2. Process ignoring SIGTERM: stop() must immediately unblock frame() and escalate to SIGKILL.
        let stubborn=PreviewConnection(executable:"/bin/sh",arguments:["-c","trap '' TERM; sleep 30"],keys:["tmux:a"])
        try stubborn.start()
        let frameTask=Task { try await stubborn.frame(timeoutSeconds:5.0) }
        try await Task.sleep(for:.milliseconds(60))
        let stopAt=ContinuousClock.now
        stubborn.stop()
        do {
            _ = try await frameTask.value
            XCTFail("Expected frame() to throw on stop()")
        } catch {
            let elapsed=ContinuousClock.now - stopAt
            XCTAssertLessThan(elapsed,.milliseconds(400),"stop() must immediately unblock frame() without hanging")
        }
        // Allow 0.5s SIGKILL escalation + reap.
        try await Task.sleep(for:.milliseconds(800))
        XCTAssertFalse(stubborn.isRunning,"SIGTERM-ignoring child must be terminated by SIGKILL escalation")

        // 3. Valid framed response decodes properly and stops cleanly.
        let payload=Data("hello preview\n".utf8).base64EncodedString()
        let ok=PreviewConnection(
            executable:"/bin/sh",
            arguments:["-c","while IFS= read -r _; do printf 'RELAY_0:\(payload)\\nRELAY_END\\n'; done"],
            keys:["ZMX:work"]
        )
        try ok.start()
        let result=try await ok.frame(timeoutSeconds:2.0)
        XCTAssertEqual(result["ZMX:work"]?.lines,["hello preview"])
        ok.stop()
    }

    @MainActor func testActivateDisconnectedPersistentTabWithoutRecoveryAutoNegotiatesUnlessAuthBlocked() throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let m=Workspace(store:store)
        let h=Host(id:"nat",name:"NAT",group:"SSH",address:"8.137.52.224")
        m.hosts=[h];m.selected=h

        let normal=m.makeConsole(h,RemoteSession(kind:.tmux,name:"main",instance:"10-20-$0"),create:false,codex:false)
        let blocked=m.makeConsole(h,RemoteSession(kind:.zmx,name:"auth",instance:"30-40"),create:false,codex:false)
        let plain=m.makeConsole(h,RemoteSession(kind:.plain,name:"SSH"),create:false,codex:false)
        normal.ended=true;normal.disconnected=true
        blocked.ended=true;blocked.disconnected=true;blocked.authBlocked=true
        plain.ended=true;plain.disconnected=true
        m.consoles=[normal,blocked,plain]
        defer { for c in m.consoles { c.stop() } }

        // Without recovery service, activating a disconnected persistent tab auto-negotiates immediately.
        m.activate(normal)
        let replaced=try XCTUnwrap(m.active)
        XCTAssertFalse(replaced === normal)
        XCTAssertTrue(replaced.autoNegotiated)
        XCTAssertTrue(m.consoles[0] === replaced)

        // authBlocked tab must NOT auto-negotiate on activate.
        m.activate(blocked)
        XCTAssertTrue(m.active === blocked)
        XCTAssertTrue(m.consoles[1] === blocked)

        // Plain SSH tab must NOT auto-negotiate on activate.
        m.activate(plain)
        XCTAssertTrue(m.active === plain)
        XCTAssertTrue(m.consoles[2] === plain)
    }

    @MainActor func testBackgroundConsoleChangesDoNotNotifyFullWorkspace() async throws {
        let suite=UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let m=Workspace(store:store)
        let h=Host(id:"bg-host",name:"BG",group:"SSH",address:"192.0.2.11")
        m.hosts=[h];m.selected=h

        let active=m.makeConsole(h,RemoteSession(kind:.tmux,name:"active",instance:"1-1-$0"),create:false,codex:false)
        let bg=m.makeConsole(h,RemoteSession(kind:.tmux,name:"bg",instance:"1-2-$1"),create:false,codex:false)
        let bg2=m.makeConsole(h,RemoteSession(kind:.tmux,name:"bg2",instance:"1-3-$2"),create:false,codex:false)
        m.consoles=[active,bg,bg2]
        m.activate(active)
        defer { for c in m.consoles { c.stop() } }

        var workspaceNotifications=0
        let cancellable=m.objectWillChange.sink { _ in workspaceNotifications += 1 }
        defer { cancellable.cancel() }

        let initialUnreadRev=m.sidebarSignals.unreadRevision
        let initialTitleRev=m.sidebarSignals.titleRevision

        // Background activity transitions (running -> unread -> idle) must NOT broadcast full Workspace.
        bg.updateActivity(running:true)
        bg.finishActivity(exited:false)
        XCTAssertEqual(bg.activity,.unread)
        bg.onChange?()
        XCTAssertGreaterThan(m.sidebarSignals.unreadRevision,initialUnreadRev)
        XCTAssertEqual(workspaceNotifications,0,"Background unread transition must not invalidate entire Workspace")

        bg.acknowledge()
        XCTAssertEqual(bg.activity,.idle)
        XCTAssertEqual(workspaceNotifications,0)

        // Background title and termination must NOT broadcast full Workspace when ServerPicker is closed.
        bg.setTerminalTitle(source:bg.terminal,title:"Background Task | codex")
        XCTAssertGreaterThan(m.sidebarSignals.titleRevision,initialTitleRev)
        XCTAssertEqual(workspaceNotifications,0,"Background title change must not invalidate entire Workspace")

        bg.processTerminated(source:bg.terminal,exitCode:0)
        XCTAssertTrue(bg.ended)
        XCTAssertEqual(workspaceNotifications,0,"Background process exit must not invalidate entire Workspace when ServerPicker is closed")

        // Active console non-title state updates must NOT broadcast full Workspace.
        active.sending=true
        active.info="Uploaded. Remote path copied."
        active.pendingPaths="/tmp/a.png "
        active.question=true
        active.frameSelected=true
        active.activity = .running
        active.sending=false
        active.info=""
        active.pendingPaths=nil
        active.question=false
        active.frameSelected=false
        XCTAssertEqual(workspaceNotifications,0)

        // Active console displayName change DOES notify Workspace so RelayApp's breadcrumb updates.
        active.setTerminalTitle(source:active.terminal,title:"Active Task | codex")
        XCTAssertEqual(workspaceNotifications,1)

        // When ServerPicker popover is open, ended state change notifies Workspace.
        m.choosingServer=true
        let beforeExit=workspaceNotifications
        bg2.processTerminated(source:bg2.terminal,exitCode:0)
        XCTAssertEqual(workspaceNotifications,beforeExit+1)
    }

    @MainActor func testPreviewFeedPreservesTimestampOnSameHostListRefresh() throws {
        let hostA=Host(id:"a",name:"A",group:"")
        let hostB=Host(id:"b",name:"B",group:"")
        let s1=RemoteSession(kind:.tmux,name:"s1",instance:"1-1-$0")
        let s2=RemoteSession(kind:.tmux,name:"s2",instance:"1-2-$1")
        let feed=PreviewFeed()
        let t0=Date()
        feed.prepare(FeedKey(host:hostA,items:[s1],revision:0))
        feed.receive([s1.id:ScreenPreview("ready")],at:t0)
        XCTAssertEqual(feed.updated,t0)

        // Adding a session on the same host keeps existing timestamp without blinking "Reading terminal...".
        feed.prepare(FeedKey(host:hostA,items:[s1,s2],revision:0))
        XCTAssertEqual(feed.updated,t0)

        // Switching to a different host clears the timestamp.
        feed.prepare(FeedKey(host:hostB,items:[s1],revision:0))
        XCTAssertNil(feed.updated)
    }
}
