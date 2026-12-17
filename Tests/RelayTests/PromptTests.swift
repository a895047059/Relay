import AppKit
import SwiftTerm
import XCTest
@testable import Relay

final class PromptTests:XCTestCase {
    func testMessageBoundaries() {
        XCTAssertNil(PromptMessage.packet("   \n",paths:[]))
        XCTAssertNil(PromptMessage.packet("x\u{1b}[201~\rquit",paths:[]))
        XCTAssertNil(PromptMessage.packet("x\u{9b}201~",paths:[]))
        XCTAssertNil(PromptMessage.packet("a\u{0}b",paths:[]))
        XCTAssertEqual(PromptMessage.packet("你好\r\n👩‍💻",paths:["/a","/b"]),"\u{1b}[200~/a /b 你好\n👩‍💻\u{1b}[201~\r")
    }

    @MainActor func testShiftedTmuxFrame() async {
        for kind in [Kind.tmux,.zmx] {
            let c=Console(host:Host(id:"local",name:"local",group:"test"),item:RemoteSession(kind:kind,name:"test"),create:false)
            defer {c.stop()}
            let t=c.terminal
            let n=t.terminalDimensions.rows
            t.feed(text:"\u{1b}[2J\u{1b}[?2004h\u{1b}[\(n-5);1H› \u{1b}[2mAsk Codex to do anything\u{1b}[0m\u{1b}[\(n-3);1H  gpt-6 · high\u{1b}[\(n-4);3H")
            XCTAssertEqual(t.relayPromptSample()?.row,kind == .tmux ? n-6:nil)
            t.feed(text:"\u{1b}[\(n);1Hmenu\u{1b}[\(n-4);3H")
            XCTAssertNil(t.relayPromptSample())
        }
    }

    @MainActor func testOnlyEmptyCodexInMultiplexer() async {
        for kind in [Kind.plain,.zmx,.tmux] {
            let c=Console(host:Host(id:"local",name:"local",group:"test"),item:RemoteSession(kind:kind,name:"session"),create:false)
            defer {c.stop()}
            let t=c.terminal
            func present(_ input:String="\u{1b}[2mAsk Codex to do anything",status:String="? for shortcuts",col:Int=3) -> Int? {
                t.feed(text:"\u{1b}[2J\u{1b}[?2004h\u{1b}[4;1H› "+input+"\u{1b}[0m\u{1b}[6;1H"+status+"\u{1b}[4;\(col)H")
                return t.relayPromptSample()?.row
            }
            XCTAssertEqual(present(),kind == .plain ? nil:3)
            XCTAssertEqual(present("\u{1b}[2mExplain this codebase",status:"gpt-6 · high"),kind == .plain ? nil:3)
            XCTAssertNil(present("already typed"))
            XCTAssertNil(present("1. Trust and continue",status:"enter continue · esc back"))
            XCTAssertNil(present(col:5))
            XCTAssertNil(present(status:""))
            _=present()
            t.feed(text:"\u{1b}[?2026h")
            if case .refreshing=t.relayPromptState() {} else {XCTFail("partial frame exposed")}
            XCTAssertNil(t.relayPromptSample())
            t.feed(text:"\u{1b}[?2026l")
            XCTAssertEqual(t.relayPromptSample()?.row,kind == .plain ? nil:3)
            t.feed(text:"\u{1b}[?2004l")
            XCTAssertNil(t.relayPromptSample())
        }
    }
}
