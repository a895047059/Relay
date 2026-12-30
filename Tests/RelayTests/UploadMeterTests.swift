import XCTest
@testable import Relay

final class UploadMeterTests:XCTestCase {
    final class Values:@unchecked Sendable {var values=[Int]()}

    func testSplitReportsAndFinalAcknowledgement() {
        let output=Values()
        var reader=UploadReceipt(total:200){output.values.append($0)}
        for byte in "banner\nR_BYTES\t   50\nR_BYTES\t-1\nR_BYTES\t60\nR_BYTES\t1000\nR_BYTES\t50\nR_BYTES\t200\nR_BYTES\t200\n".utf8 {
            reader.consume(Data([byte]))
        }
        XCTAssertEqual(output.values,[25,30,99])
        var empty=UploadReceipt(total:0){_ in XCTFail("No percentage for empty stream")}
        empty.consume(Data("R_BYTES\t0\n".utf8))
    }

    func testPromptLineRequiresInputBetweenRules() {
        let line=String(repeating:"─",count:64)
        XCTAssertEqual(PromptBorder.line(in:["output",line,"> ",line,"? for shortcuts"]),1)
        XCTAssertEqual(PromptBorder.line(in:[line,"❯ draft","continued",line]),0)
        XCTAssertEqual(PromptBorder.line(in:[line,"> old",line,"",line,"› new",line]),4)
        XCTAssertNil(PromptBorder.line(in:[line,"not an input",line,"> "]))
        XCTAssertNil(PromptBorder.line(in:["user@host % ",""]))
        XCTAssertNil(PromptBorder.line(in:[]))
    }

    @MainActor func testVeryFastUploadAndLateEventsStayHidden() async {
        let meter=UploadMeter()
        let first=meter.begin()
        meter.finish(success:true)
        first(88)
        _=meter.begin()
        meter.finish(success:false)
        await Task.yield()
        XCTAssertNil(meter.percent)
    }

    @MainActor func testDelayedUploadShowsProgressAndClearsAfterCompletion() async throws {
        let meter=UploadMeter()
        func waitUntil(_ condition:@MainActor ()->Bool,timeout:Duration = .seconds(1.5)) async -> Bool {
            let deadline=ContinuousClock.now+timeout
            while !condition() {
                if ContinuousClock.now>=deadline {return false}
                try? await Task.sleep(for:.milliseconds(20))
            }
            return true
        }
        let report=meter.begin()
        report(42)
        XCTAssertNil(meter.percent)
        let shown=await waitUntil {meter.percent==42}
        XCTAssertTrue(shown,"UploadMeter should show initial progress after delay")
        report(30)
        report(65)
        let advanced=await waitUntil {meter.percent==65}
        XCTAssertTrue(advanced,"UploadMeter should advance after becoming visible and ignore regressions")
        meter.finish(success:true)
        XCTAssertEqual(meter.percent,100)
        let cleared=await waitUntil {meter.percent==nil}
        XCTAssertTrue(cleared,"UploadMeter should clear after completion animation")
    }

    func testUploadOverlayAnchorRespectsTopInsetAndTinyHeight() {
        let compact=UploadOverlay.anchorY(height:400,rows:20,line:5,startRow:2,optimalHeight:320,topInset:TerminalPadding.compact.inset.height)
        let standard=UploadOverlay.anchorY(height:400,rows:20,line:5,startRow:2,optimalHeight:320,topInset:TerminalPadding.standard.inset.height)
        let relaxed=UploadOverlay.anchorY(height:400,rows:20,line:5,startRow:2,optimalHeight:320,topInset:TerminalPadding.relaxed.inset.height)
        XCTAssertEqual(standard-compact,6,accuracy:0.01)
        XCTAssertEqual(relaxed-standard,4,accuracy:0.01)

        // Tiny / zero height must never return a negative or below-floor anchor.
        XCTAssertEqual(UploadOverlay.anchorY(height:0,rows:20,line:5,startRow:2,optimalHeight:320,topInset:12),8,accuracy:0.01)
        XCTAssertEqual(UploadOverlay.anchorY(height:10,rows:20,line:5,startRow:2,optimalHeight:320,topInset:12),8,accuracy:0.01)
        XCTAssertEqual(UploadOverlay.anchorY(height:400,rows:0,line:nil,startRow:0,optimalHeight:0,topInset:12),8,accuracy:0.01)
    }

    func testUploadAnchorStateDoesNotBounceToTopOnTransientBorderLoss() {
        var state=UploadAnchorState()

        // Tiny pre-layout height must not poison locked anchor state.
        XCTAssertEqual(state.resolve(height:0,rows:24,line:nil,startRow:6,optimalHeight:480,topInset:12),8,accuracy:0.01)
        XCTAssertNil(state.lockedY)

        // Initial lock onto a prompt border near the bottom.
        let initial=state.resolve(height:500,rows:24,line:14,startRow:6,optimalHeight:480,topInset:12)
        XCTAssertGreaterThan(initial,300)

        // Transient TUI redraws where PromptBorder.line returns nil must NEVER bounce back to y=8.
        for _ in 0..<5 {
            let duringRedraw=state.resolve(height:500,rows:24,line:nil,startRow:6,optimalHeight:480,topInset:12)
            XCTAssertEqual(duringRedraw,initial,accuracy:0.01,"Transient border miss must keep locked anchor instead of jumping to top")
        }

        // Stray output higher in the buffer at the same container height must not yank the bar upward.
        let strayMatch=state.resolve(height:500,rows:24,line:2,startRow:6,optimalHeight:480,topInset:12)
        XCTAssertEqual(strayMatch,initial,accuracy:0.01,"Same-geometry stray match should keep stable anchor")

        // Container resize while border is transiently absent preserves distance from bottom.
        let resizedWhileMissing=state.resolve(height:620,rows:24,line:nil,startRow:6,optimalHeight:580,topInset:12)
        XCTAssertEqual(resizedWhileMissing,initial+120,accuracy:0.01)

        // Container resize with a detected border cleanly re-anchors to the new border row.
        let reanchored=state.resolve(height:700,rows:30,line:15,startRow:12,optimalHeight:660,topInset:12)
        let expected=UploadOverlay.anchorY(height:700,rows:30,line:15,startRow:12,optimalHeight:660,topInset:12)
        XCTAssertEqual(reanchored,expected,accuracy:0.01)

        // Zooming font/line-height at identical container height changes rows/optimalHeight and must re-anchor.
        let zoomed=state.resolve(height:700,rows:22,line:10,startRow:4,optimalHeight:660,topInset:12)
        let expectedZoomed=UploadOverlay.anchorY(height:700,rows:22,line:10,startRow:4,optimalHeight:660,topInset:12)
        XCTAssertEqual(zoomed,expectedZoomed,accuracy:0.01)
        XCTAssertNotEqual(zoomed,reanchored,accuracy:1.0)

        // Line-height change altering optimalHeight at identical container height & row count must also re-anchor.
        let tallerLine=state.resolve(height:700,rows:22,line:10,startRow:4,optimalHeight:682,topInset:12)
        let expectedTaller=UploadOverlay.anchorY(height:700,rows:22,line:10,startRow:4,optimalHeight:682,topInset:12)
        XCTAssertEqual(tallerLine,expectedTaller,accuracy:0.01)
        XCTAssertNotEqual(tallerLine,zoomed,accuracy:1.0)

        // Padding (topInset) change at identical height & rows must re-anchor cleanly.
        let padded=state.resolve(height:700,rows:22,line:10,startRow:4,optimalHeight:682,topInset:TerminalPadding.relaxed.inset.height)
        let expectedPadded=UploadOverlay.anchorY(height:700,rows:22,line:10,startRow:4,optimalHeight:682,topInset:TerminalPadding.relaxed.inset.height)
        XCTAssertEqual(padded,expectedPadded,accuracy:0.01)
        XCTAssertEqual(padded-tallerLine,TerminalPadding.relaxed.inset.height-12,accuracy:0.01)

        // Reset between uploads allows a plain shell (no prompt border) to start at top edge y=8.
        state.reset()
        XCTAssertNil(state.lockedY)
        XCTAssertEqual(state.resolve(height:500,rows:24,line:nil,startRow:6,optimalHeight:480,topInset:12),8,accuracy:0.01)
    }

    @MainActor func testUploadMeterSessionIDAndDuplicate99Suppression() async {
        let meter=UploadMeter()
        let firstSession=meter.sessionID
        let report=meter.begin()
        XCTAssertEqual(meter.sessionID,firstSession+1)

        var changes=0
        let cancellable=meter.objectWillChange.sink { _ in changes += 1 }
        defer { cancellable.cancel() }

        report(99)
        let deadline=ContinuousClock.now + .seconds(1)
        while meter.percent == nil && ContinuousClock.now < deadline {
            try? await Task.sleep(for:.milliseconds(20))
        }
        XCTAssertEqual(meter.percent,99)
        let countAfter99=changes

        // Sending 99/100 again before finish must not trigger redundant SwiftUI updates.
        report(99)
        report(100)
        try? await Task.sleep(for:.milliseconds(40))
        XCTAssertEqual(changes,countAfter99)
        meter.finish(success:false)
    }
}
