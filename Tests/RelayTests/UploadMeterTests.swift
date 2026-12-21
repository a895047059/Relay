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
}
