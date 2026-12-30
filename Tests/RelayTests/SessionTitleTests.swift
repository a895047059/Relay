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

    func testLiveTitleTracksAgyAndCodexWithoutShellNoise() {
        // Agy / Codex / Claude titles with or without explicit agent suffix
        XCTAssertEqual(RemoteSession.liveTitle("修复本地终端持久化"),"修复本地终端持久化")
        XCTAssertEqual(RemoteSession.liveTitle("✦ 修复本地终端持久化"),"修复本地终端持久化")
        XCTAssertEqual(RemoteSession.liveTitle("▶️ Antigravity - 修复标题"),"修复标题")
        XCTAssertEqual(RemoteSession.liveTitle("升级 @google/genai"),"升级 @google/genai")
        XCTAssertEqual(RemoteSession.liveTitle("@relay/local 持久化"),"@relay/local 持久化")
        XCTAssertEqual(RemoteSession.taskName("Fix @MainActor crash | codex"),"Fix @MainActor crash")
        XCTAssertEqual(RemoteSession.liveTitle("Antigravity - 会话标题同步"),"会话标题同步")
        XCTAssertEqual(RemoteSession.liveTitle("⠋ 排查群里最新需求卡 | codex"),"排查群里最新需求卡")
        XCTAssertEqual(RemoteSession.liveTitle("排查群里最新需求卡 — Codex"),"排查群里最新需求卡")
        XCTAssertEqual(RemoteSession.liveTitle("Claude Code — Deploy fix"),"Deploy fix")
        XCTAssertEqual(RemoteSession.liveTitle("⠋ Relay"),"Relay")

        // Shell prompts, paths, hostnames, dangling separators and bare app names must be ignored
        XCTAssertNil(RemoteSession.liveTitle("~"))
        XCTAssertNil(RemoteSession.liveTitle("~/project/personalProject/Relay"))
        XCTAssertNil(RemoteSession.liveTitle("~/project/personalProject/Relay — agy"))
        XCTAssertNil(RemoteSession.liveTitle("Relay — zsh"))
        XCTAssertNil(RemoteSession.liveTitle("my-app — -zsh"))
        XCTAssertNil(RemoteSession.liveTitle("✳️ Claude Code"))
        XCTAssertNil(RemoteSession.liveTitle("Codex - "))
        XCTAssertNil(RemoteSession.liveTitle("/Users/lyq/project"))
        XCTAssertNil(RemoteSession.liveTitle("user@host:~/proj"))
        XCTAssertNil(RemoteSession.liveTitle("root@prod-01: /var/log"))
        XCTAssertNil(RemoteSession.liveTitle("mac-mini.local"))
        XCTAssertNil(RemoteSession.liveTitle("zsh"))
        XCTAssertNil(RemoteSession.liveTitle("-zsh"))
        XCTAssertNil(RemoteSession.liveTitle("Antigravity"))
        XCTAssertNil(RemoteSession.liveTitle("✦ Antigravity"))
        XCTAssertNil(RemoteSession.liveTitle("OpenAI Codex"))
    }

    @MainActor func testConsoleLiveTitleUpdatesDisplayNameAndWorkspace() throws {
        let suite="dev.lyq.relay.titles."+UUID().uuidString
        let store=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { store.removePersistentDomain(forName:suite) }
        let m=Workspace(store:store)
        m.openLocal()
        let local=try XCTUnwrap(m.active)
        let initialName=local.item.name

        // Shell precmd/preexec titles should not overwrite the session name
        local.setTerminalTitle(source:local.terminal,title:"~/project/personalProject/Relay — agy")
        XCTAssertEqual(local.displayName,initialName)

        // When Agy or Codex emits its session title, displayName updates immediately
        var workspaceNotified=0
        let cancellable=m.objectWillChange.sink { workspaceNotified += 1 }
        defer { cancellable.cancel() }

        local.setTerminalTitle(source:local.terminal,title:"✦ 排查本地会话恢复问题")
        XCTAssertEqual(local.displayName,"排查本地会话恢复问题")
        XCTAssertGreaterThan(workspaceNotified,0)

        local.setTerminalTitle(source:local.terminal,title:"⠋ 优化自动命名 | Codex")
        XCTAssertEqual(local.displayName,"优化自动命名")

        // Exiting back to shell reverts cleanly to the base session name
        local.setTerminalTitle(source:local.terminal,title:"~/project/personalProject/Relay")
        XCTAssertEqual(local.displayName,initialName)
        m.close(local,force:true)
    }

    func testRandomSessionNameAndCreateFormFallback() {
        let existing:Set<String> = ["amber-10","cedar-42","main"]
        for _ in 0..<20 {
            let name=RemoteSession.randomName(excluding:existing)
            XCTAssertFalse(existing.contains(name))
            XCTAssertTrue(RemoteSession.validName(name,for:.zmx))
            XCTAssertTrue(RemoteSession.validName(name,for:.tmux))
        }
        XCTAssertEqual(CreateForm.resolvedName(raw:"",fallback:"cedar-42"),"cedar-42")
        XCTAssertEqual(CreateForm.resolvedName(raw:"   ",fallback:"cedar-42"),"cedar-42")
        XCTAssertEqual(CreateForm.resolvedName(raw:"  custom-1  ",fallback:"cedar-42"),"custom-1")
    }
}
