import XCTest
@testable import Relay

final class RemoteActionsTests:XCTestCase {
    let host=Host(id:"example",name:"Mac",group:"个人",address:"localhost",user:"demo",port:"2222",custom:true)
    @MainActor func testMacControlsOnlyForVerifiedDestination() {
        let workspace=Workspace()
        XCTAssertFalse(workspace.supportsMacUnlock(host))
        workspace.rememberPlatform(Inventory("R_PLATFORM\tLinux-x86_64"),for:host)
        XCTAssertFalse(workspace.supportsMacUnlock(host))
        var mac=host;mac.id="mac"
        workspace.rememberPlatform(Inventory("R_PLATFORM\tDarwin-arm64"),for:mac)
        XCTAssertTrue(workspace.supportsMacUnlock(mac))
        XCTAssertFalse(workspace.supportsMacUnlock(host))
        var moved=mac;moved.port="2022"
        XCTAssertFalse(workspace.supportsMacUnlock(moved))
        workspace.rememberPlatform(Inventory("R_PLATFORM\tLinux-aarch64"),for:mac)
        XCTAssertFalse(workspace.supportsMacUnlock(mac))
    }
    func testOldHostsAndNewOptIn() throws {
        let old=try JSONDecoder().decode(Host.self,from:Data(#"{"id":"h","name":"Test","group":"","address":"localhost","user":"me","port":"22","custom":true}"#.utf8))
        XCTAssertNil(old.unlockReference)
        XCTAssertFalse(UnlockChoice(old).enabled)
        var option=UnlockChoice(old)
        option.enabled=true
        XCTAssertThrowsError(try old.finalized(from:old,password:"",removePassword:false,unlock:option))
        option.reuse=true
        XCTAssertThrowsError(try old.finalized(from:old,password:"",removePassword:false,unlock:option))
        var bound=host
        bound.login = .key
        bound.unlockID="unlock-"+UUID().uuidString
        var changed=bound
        changed.user="elsewhere"
        XCTAssertThrowsError(try changed.finalized(from:bound,password:"",removePassword:false,unlock:UnlockChoice(bound)))
        changed=bound;changed.name="重命名"
        let renamed=try changed.finalized(from:bound,password:"",removePassword:false,unlock:UnlockChoice(bound))
        XCTAssertEqual(renamed.unlockReference,bound.unlockID)
        XCTAssertFalse(renamed.usesKeychain)
        var off=UnlockChoice(renamed)
        off.enabled=false
        XCTAssertNil(try changed.finalized(from:bound,password:"",removePassword:false,unlock:off).unlockReference)
    }
    func testNoSecretInBatchOrCommands() throws {
        var h=host
        h.secretID=UUID().uuidString;h.login = .password
        var reuse=UnlockChoice(h)
        reuse.enabled=true
        let saved=try h.finalized(from:h,password:"",removePassword:false,unlock:reuse)
        XCTAssertEqual(saved.secretID,saved.unlockReference)
        XCTAssertNil(saved.unlockID)
        let start=MacUnlock()
        for kind in [Kind.plain,.zmx,.tmux] {
            let wrapped=start.command(SSH.command(.init(kind:kind,name:"文稿"),create:false),user:h.user)
            XCTAssertTrue(wrapped.contains(start.prefix))
            XCTAssertFalse(wrapped.contains(saved.secretID!))
            XCTAssertFalse(wrapped.contains("unlock-keychain -p"))
        }
        XCTAssertFalse(SSH.probe.contains("SecKeychain"))
        XCTAssertFalse(PreviewConnection.script([.init(kind:.zmx,name:"dev")]).contains("SecKeychain"))
    }
    func testChallengeIsOnceOnly() {
        var one=MacUnlock()
        XCTAssertNil(one.challenge("Password:"))
        XCTAssertNil(one.challenge(MacUnlock().prefix+"key-wrong"))
        XCTAssertEqual(one.challenge(one.prefix+"key-hello"),"hello")
        XCTAssertNil(one.challenge(one.prefix+"key-again"))
        XCTAssertNil(MacUnlock.seal(Data([1]),publicKey:"not-a-key"))
    }
    func testNoAmbiguousTargets() throws {
        for entry in [RemoteSession(kind:.plain,name:"SSH"),.init(kind:.tmux,name:"a"),
                      .init(kind:.zmx,name:"a;echo",instance:"3-33"),.init(kind:.tmux,name:"a",instance:"1-2-$0;echo")] {
            XCTAssertThrowsError(try SessionTarget(host:host,entry:entry).terminationCommand())
        }
        let entries=Inventory("R_Z\t2\t\t0\t2\t123-222\nR_T\t2\tzsh\t1\t1\t333-456-$8\n").entries
        XCTAssertEqual(entries.count,2)
        let z=SessionTarget(host:host,entry:entries[0])
        XCTAssertFalse(z.matches(host,entries[1]))
        XCTAssertTrue(try z.terminationCommand().contains("zmx kill '2' --force"))
        XCTAssertTrue(try SessionTarget(host:host,entry:entries[1]).terminationCommand().contains("kill-session -t '$8'"))
    }

    func testConnectCommandAndCreateFormRejectDotForTmux() {
        let tmuxDot=SessionTarget(host:host,entry:RemoteSession(kind:.tmux,name:"work.3"))
        XCTAssertEqual(tmuxDot.connectCommand(),"exit 1")
        let tmuxClean=SessionTarget(host:host,entry:RemoteSession(kind:.tmux,name:"work-3"))
        XCTAssertTrue(tmuxClean.connectCommand().contains("tmux has-session -t ='work-3'"))
        let zmxDot=SessionTarget(host:host,entry:RemoteSession(kind:.zmx,name:"work.3"))
        XCTAssertTrue(zmxDot.connectCommand().contains("zmx attach 'work.3'"))

        XCTAssertTrue(CreateForm.isValidName("work.3",kind:.zmx))
        XCTAssertNil(CreateForm.nameError(for:"work.3",kind:.zmx))
        XCTAssertFalse(CreateForm.isValidName("work.3",kind:.tmux))
        let tmuxError=CreateForm.nameError(for:"work.3",kind:.tmux)
        XCTAssertNotNil(tmuxError)
        XCTAssertTrue(tmuxError?.localizedCaseInsensitiveContains("tmux") == true)
        XCTAssertTrue(tmuxError?.contains(".") == true)
        let genericError=CreateForm.nameError(for:"a;b",kind:.tmux)
        XCTAssertNotNil(genericError)
        XCTAssertNotEqual(tmuxError,genericError)
        XCTAssertNil(CreateForm.nameError(for:"   ",kind:.tmux))
    }
}
