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
}
