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
}
