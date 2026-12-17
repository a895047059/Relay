import XCTest
@testable import Relay

final class SessionTitleTests:XCTestCase {
    func testTitleDoesNotChangeTargets() throws {
        let entries=Inventory("R_T\tmain\tcodex\t1\t2\t42-99-$1\t上线 | 回归 | Codex\nR_T\twork-2\tcodex\t0\t2\t42-99-$2\t上线 | 回归 | codex\n").entries
        XCTAssertEqual(entries.count,2)
        XCTAssertEqual(entries.map(\.displayName),["上线 | 回归","上线 | 回归"])
        XCTAssertEqual(entries.map(\.id),["tmux:main","tmux:work-2"])
        XCTAssertEqual(entries[1].detail,"work-2 · codex · tmux")
        let target=SessionTarget(host:Host(id:"local",name:"local",group:""),entry:entries[1])
        XCTAssertTrue(try target.terminationCommand().contains("kill-session -t '$2'"))
        XCTAssertFalse(try target.terminationCommand().contains("上线"))
        XCTAssertTrue(try XCTUnwrap(SSH.command(entries[1],create:false)).contains("='work-2'"))
    }
    func testFallback() {
        let entries=Inventory("R_T\told\tcodex\t1\t2\t42-99-$1\nR_T\tdev\tzsh\t1\t2\t42-99-$2\tuser@host\nR_Z\t文稿\t\t0\t2\t42-100\n").entries
        XCTAssertEqual(entries.map(\.displayName),["old","dev","文稿"])
        XCTAssertNil(RemoteSession.taskName("Codex",program:"codex"))
        XCTAssertNil(RemoteSession.taskName("   | codex"))
        XCTAssertEqual(RemoteSession.taskName("文稿\u{202e}编辑 | agy"),"文稿编辑")
        XCTAssertEqual(RemoteSession.taskName(String(repeating:"文",count:300),program:"codex")?.count,160)
    }
    func testPreviewTitleChangeAndSeparation() {
        let content="普通输出\nRELAY_INFO\tcodex\t标题 | codex\n"
        let first=ScreenPreview.decode(content,tmux:true)
        XCTAssertEqual(first.lines,["普通输出"])
        XCTAssertEqual(first.sessionTitle,"标题")
        let shell=ScreenPreview.decode("command\nRELAY_INFO\tbash\tuser@host\n",tmux:true)
        XCTAssertTrue(shell.hasMetadata)
        XCTAssertNil(shell.sessionTitle)
        XCTAssertFalse(ScreenPreview.decode(content,tmux:false).hasMetadata)
        XCTAssertEqual(ScreenPreview.decode("old\n",tmux:true).lines,["old"])
    }
}
