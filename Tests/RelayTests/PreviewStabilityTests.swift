import XCTest
import Observation
@testable import Relay

final class PreviewStabilityTests:XCTestCase {
    private let host=Host(id:"a",name:"A",group:"")
    private let first=RemoteSession(kind:.tmux,name:"a",instance:"1-2-$1")
    private let second=RemoteSession(kind:.zmx,name:"b",instance:"2-3")

    func testFeedKeyUsesCaptureIdentity() {
        func key(_ item:RemoteSession,revision:Int=0)->FeedKey {
            FeedKey(host:host,items:[item],revision:revision)
        }
        var changed=first
        changed.program="codex";changed.taskTitle="运行任务";changed.connected=true
        XCTAssertEqual(key(first),key(changed))
        XCTAssertNotEqual(key(first),key(first,revision:1))
        changed.instance="1-2-$2"
        XCTAssertNotEqual(key(first),key(changed))
    }

    func testOrderRetainsFreshMetadataAndNewMembers() {
        var prior=Inventory()
        prior.entries=[first,second,RemoteSession(kind:.tmux,name:"gone")]
        var changed=first
        changed.connected=true;changed.taskTitle="新标题"
        var next=Inventory()
        let added=RemoteSession(kind:.tmux,name:"new")
        next.entries=[second,added,changed]
        XCTAssertEqual(next.preservingOrder(of:prior).entries,[changed,second,added])
        XCTAssertEqual(next.preservingOrder(of:nil),next)
    }

    @MainActor func testPageAndHostIsolation() async throws {
        let feed=PreviewFeed()
        feed.prepare(FeedKey(host:host,items:[first,second],revision:0))
        feed.receive([first.id:ScreenPreview("one"),second.id:ScreenPreview("two")],at:Date())
        let original=try XCTUnwrap(feed.slot(first,on:host))
        feed.prepare(FeedKey(host:host,items:[first],revision:1))
        XCTAssertTrue(feed.slot(first,on:host)===original)
        XCTAssertEqual(original.value?.lines,["one"])
        XCTAssertNil(feed.slot(second,on:host))
        var replacement=first
        replacement.instance="1-3-$2"
        XCTAssertNil(feed.slot(replacement,on:host))
        feed.prepare(FeedKey(host:host,items:[replacement],revision:1))
        XCTAssertNil(feed.slot(replacement,on:host)?.value)
        let other=Host(id:"b",name:"B",group:"")
        XCTAssertNil(feed.slot(replacement,on:other))
        feed.prepare(FeedKey(host:other,items:[replacement],revision:1))
        XCTAssertNil(feed.slot(replacement,on:host))
        feed.prepare(FeedKey(host:other,items:[],revision:1))
        XCTAssertNil(feed.slot(replacement,on:other))
    }

    @MainActor func testOneClearFrameDoesNotFlashOrFreeze() async {
        let slot=PreviewSlot(instance:"first")
        slot.accept(ScreenPreview("hello"))
        slot.accept(nil)
        XCTAssertEqual(slot.value?.lines,["hello"])
        slot.accept(ScreenPreview("new content"))
        XCTAssertEqual(slot.value?.lines,["new content"])
        slot.accept(ScreenPreview("  \n"))
        XCTAssertEqual(slot.value?.lines,["new content"])
        slot.accept(ScreenPreview(""))
        XCTAssertEqual(slot.value?.lines,[])
    }

    @MainActor func testHeartbeatAndSingleChangeDoNotInvalidateOtherCards() async throws {
        let feed=PreviewFeed()
        let items=(0..<12).map {RemoteSession(kind:.tmux,name:"task-\($0)")}
        let key=FeedKey(host:host,items:items,revision:0)
        feed.prepare(key)
        var frame=Dictionary(uniqueKeysWithValues:items.map {($0.id,ScreenPreview("idle"))})
        let start=Date()
        feed.receive(frame,at:start)
        let slots=try items.map {try XCTUnwrap(feed.slot($0,on:host))}
        let changed=expectation(description:"first card changed")
        for (index,slot) in slots.enumerated() {
            _=withObservationTracking { slot.value } onChange: {
                if index==0 {changed.fulfill()} else {XCTFail("Invalidated unchanged card \(index)")}
            }
        }
        _=withObservationTracking {items.map { feed.slot($0,on:host) }} onChange:{
            XCTFail("Rebuilt grid on heartbeat")
        }
        for n in 1...50 {
            feed.prepare(key)
            feed.receive(frame,at:start.addingTimeInterval(Double(n)))
        }
        XCTAssertEqual(feed.updated,start.addingTimeInterval(50))
        frame[items[0].id]=ScreenPreview("下载 42%")
        feed.receive(frame,at:start.addingTimeInterval(51))
        await fulfillment(of:[changed],timeout:1)
        XCTAssertEqual(slots[0].value?.percent,42)
    }

    func testDecoderTracksChangedBytesAndMetadata() {
        var decoder=PreviewDecoder()
        for i in 0..<20 {
            let raw="下载 \(i/2)%\nRELAY_INFO\tcodex\t标题 \(i/2) | codex\n"
            for item in [first,second] {
                XCTAssertEqual(decoder.decode(Data(raw.utf8),for:item.id),ScreenPreview.decode(raw,tmux:item.kind == .tmux))
            }
        }
    }
}
