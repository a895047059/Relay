import XCTest
@testable import Relay

final class LocalShellTests:XCTestCase {
    func testLoginShell() {
        let shell=LocalShell()
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath:shell.executable))
        XCTAssertEqual(shell.directory(pid:0),FileManager.default.homeDirectoryForCurrentUser)
        XCTAssertFalse(Host.safe(LocalShell.group.id))
    }
    func testQuotedPaths() throws {
        let urls=["/tmp/本机 文档","/tmp/a'b;$(echo)"].map {URL(fileURLWithPath:$0,isDirectory:false)}
        XCTAssertEqual(try LocalShell.paths(urls),["'/tmp/本机 文档'","'/tmp/a'\\''b;$(echo)'"])
        XCTAssertThrowsError(try LocalShell.paths([URL(fileURLWithPath:"/tmp/a\nb")]))
        XCTAssertThrowsError(try LocalShell.paths([XCTUnwrap(URL(string:"https://example.com/sample"))]))
    }
    @MainActor func testLocalTabsAreIndependentOfServer() async throws {
        let suite="dev.lyq.relay.test."+UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {store.removePersistentDomain(forName:suite)}
        let m=Workspace(store:store)
        let h=Host(id:"localhost",name:"本机",group:"SSH")
        m.hosts=[h];m.selected=h;m.inventory=Inventory()
        store.set(h.id,forKey:"lastHost")
        m.direct()
        let remote=try XCTUnwrap(m.active)
        XCTAssertFalse(remote.isLocal)
        m.openLocal()
        let first=try XCTUnwrap(m.active)
        m.openLocal()
        let second=try XCTUnwrap(m.active)
        XCTAssertNotEqual(first.item.name,second.item.name)
        XCTAssertEqual(m.openServers().count,2)
        XCTAssertEqual(m.openServers(search:"本地终端").first?.sessions.count,2)
        XCTAssertTrue(first.isLocal && second.isLocal)
        XCTAssertNil(first.command)
        XCTAssertEqual(m.selected,h)
        XCTAssertNotNil(m.inventory)
        XCTAssertEqual(store.string(forKey:"lastHost"),h.id)
        m.back()
        XCTAssertTrue(m.active===remote)
        m.close(second)
        XCTAssertTrue(m.closing===second)
        m.close(second,force:true);m.close(first,force:true);m.close(remote,force:true)
    }

    func testLocalShellCannotAccessAskPassSecrets() {
        let stolenID=UUID().uuidString
        let fakeEnv=[
            "HOME":NSHomeDirectory(),
            "SHELL":"/bin/zsh",
            "RELAY_ASK_ID":stolenID,
            "RELAY_ALLOW_CONFIRM":"1"
        ]
        XCTAssertNil(LoginStore.resolveAskPassSecret(id:stolenID,prompt:"root@127.0.0.1's password:",environment:fakeEnv))
        XCTAssertFalse(LoginStore.canConfirmAskPass(id:stolenID,prompt:"fingerprint yes/no",environment:fakeEnv))
        XCTAssertFalse(LoginStore.isOurSSH())
    }

    func testParseZmxListHandlesLiveEndedAndCwd() {
        let raw = """
          name=zsh-1\tpid=46639\tclients=1\tcreated=1798615126\tcwd=file://mac-mini.local/Users/lyq/project/Relay
          name=zsh-2\tpid=46640\tclients=0\tcreated=1798615129\tended=0\tcwd=file://mac-mini.local/tmp
          name=;bad\tpid=1\tclients=0\tcreated=2
        """
        let entries=LocalShell.parseZmxList(raw)
        XCTAssertEqual(entries.count,2)
        XCTAssertEqual(entries[0].session.name,"zsh-1")
        XCTAssertEqual(entries[0].session.kind,.zmx)
        XCTAssertEqual(entries[0].session.instance,"46639-1798615126")
        XCTAssertTrue(entries[0].session.connected)
        XCTAssertFalse(entries[0].ended)
        XCTAssertEqual(entries[0].cwd,"/Users/lyq/project/Relay")
        XCTAssertEqual(entries[1].session.name,"zsh-2")
        XCTAssertTrue(entries[1].ended)
        XCTAssertEqual(entries[1].cwd,"/tmp")
    }

    @MainActor func testPersistentLocalTabsRestoreAcrossRestartAndOrphanRecovery() async throws {
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("relay-zmx-test-\(UUID().uuidString.prefix(8))",isDirectory:true)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:tmp) }

        // Create a lightweight mock zmx executable backed by a state file in tmp so this test runs deterministically everywhere.
        let stateFile=tmp.appendingPathComponent("sessions.txt")
        let fakeZmx=tmp.appendingPathComponent("zmx")
        let script = """
        #!/bin/sh
        STATE="\(stateFile.path)"
        touch "$STATE"
        cmd="$1"
        shift
        case "$cmd" in
          list)
            cat "$STATE"
            ;;
          kill)
            name="$1"
            grep -v "^  name=${name}\t" "$STATE" > "${STATE}.tmp" 2>/dev/null || true
            mv "${STATE}.tmp" "$STATE"
            ;;
          attach)
            name="$1"
            if ! grep -q "^  name=${name}\t" "$STATE"; then
              printf '  name=%s\\tpid=12345\\tclients=1\\tcreated=1798615000\\tcwd=file://local/tmp\\n' "$name" >> "$STATE"
            fi
            sleep 5
            ;;
        esac
        """
        try script.write(to:fakeZmx,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:fakeZmx.path)

        let zmxDir=tmp.appendingPathComponent("sock",isDirectory:true).path
        let suite="dev.lyq.relay.localpersist."+UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { store.removePersistentDomain(forName:suite) }

        let host=Host(id:"srv-1",name:"Server 1",group:"SSH")
        let m1=Workspace(store:store)
        m1.hosts=[host]; m1.selected=host
        store.set(host.id,forKey:"lastHost")
        m1.localShellProvider = { LocalShell(zmxPath:fakeZmx.path,zmxDir:zmxDir) }
        m1.startRecovery(build:33)

        m1.openLocal()
        let local1=try XCTUnwrap(m1.active)
        XCTAssertTrue(local1.isLocal)
        XCTAssertEqual(local1.item.kind,.zmx)
        XCTAssertTrue(RemoteSession.validName(local1.item.name,for:.zmx))
        // Persist immediately on open even before attach/instance sync finishes (simulating sudden crash).
        m1.recovery?.shutdown()
        for c in m1.consoles { c.stop() }

        // Restart into a fresh Workspace -> saved local tab must be restored without clobbering lastHost!
        let m2=Workspace(store:store)
        m2.hosts=[host]; m2.selected=host
        m2.localShellProvider = { LocalShell(zmxPath:fakeZmx.path,zmxDir:zmxDir) }
        m2.startRecovery(build:33)
        XCTAssertEqual(m2.consoles.count,1)
        XCTAssertTrue(m2.consoles[0].isLocal)
        XCTAssertEqual(m2.consoles[0].item.name,local1.item.name)
        XCTAssertEqual(m2.consoles[0].item.kind,.zmx)
        XCTAssertTrue(m2.active === m2.consoles[0])
        XCTAssertEqual(store.string(forKey:"lastHost"),host.id)

        // Explicit close removes from snapshot AND kills the underlying local zmx session.
        try "  name=\(local1.item.name)\tpid=12345\tclients=0\tcreated=1798615000\tcwd=file://local/tmp\n".write(to:stateFile,atomically:true,encoding:.utf8)
        m2.close(m2.consoles[0],force:true)
        try await Task.sleep(for:.milliseconds(250))
        XCTAssertTrue(m2.consoles.isEmpty)
        let afterClose=try String(contentsOf:stateFile,encoding:.utf8)
        XCTAssertFalse(afterClose.contains("name=\(local1.item.name)\t"))
        m2.recovery?.shutdown()

        // Crash orphan recovery: even if openSessions.v2 is empty, a live local zmx session is auto-recovered!
        store.removeObject(forKey:SessionRecovery.key)
        try "  name=zsh-9\tpid=54321\tclients=0\tcreated=1798615999\tcwd=file://local/Users/lyq\n".write(to:stateFile,atomically:true,encoding:.utf8)
        let m3=Workspace(store:store)
        m3.hosts=[host]
        m3.localShellProvider = { LocalShell(zmxPath:fakeZmx.path,zmxDir:zmxDir) }
        m3.startRecovery(build:33)
        XCTAssertEqual(m3.consoles.map(\.item.name),["zsh-9"])
        XCTAssertTrue(m3.consoles[0].isLocal)
        XCTAssertEqual(m3.consoles[0].item.instance,"54321-1798615999")
        m3.recovery?.shutdown()
        for c in m3.consoles { c.stop() }
    }

    func testInvalidZmxDirDisablesPersistenceInsteadOfFallingBackToGlobalDir() throws {
        let tmp=FileManager.default.temporaryDirectory.appendingPathComponent("relay-zdir-\(UUID().uuidString.prefix(8))",isDirectory:true)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:tmp) }

        // 1. Symlink directory must be rejected and disable persistence completely.
        let target=tmp.appendingPathComponent("real",isDirectory:true)
        try FileManager.default.createDirectory(at:target,withIntermediateDirectories:true)
        let link=tmp.appendingPathComponent("sym")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:target)
        XCTAssertNil(LocalShell.validatedZmxDir(link.path))
        let symShell=LocalShell(zmxPath:"/usr/bin/true",zmxDir:link.path)
        XCTAssertFalse(symShell.supportsPersistence)
        XCTAssertNil(symShell.zmxPath)
        XCTAssertNil(symShell.zmxDir)

        // 2. Path exceeding 80 bytes must be rejected.
        let tooLong="/tmp/"+String(repeating:"a",count:80)
        XCTAssertNil(LocalShell.validatedZmxDir(tooLong))
        let longShell=LocalShell(zmxPath:"/usr/bin/true",zmxDir:tooLong)
        XCTAssertFalse(longShell.supportsPersistence)

        // 3. Overly permissive 0755 directory is tightened to 0700.
        let loose=tmp.appendingPathComponent("loose",isDirectory:true)
        try FileManager.default.createDirectory(at:loose,withIntermediateDirectories:true,attributes:[.posixPermissions:0o755])
        XCTAssertEqual(LocalShell.validatedZmxDir(loose.path),loose.path)
        var st=stat()
        XCTAssertEqual(lstat(loose.path,&st),0)
        XCTAssertEqual(st.st_mode & 0o077,0)
    }
}
