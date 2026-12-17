import XCTest
@testable import Relay

final class UpdateTests:XCTestCase {
    func testModes() {
        XCTAssertEqual(UpdateMode(checks:true,downloads:true),.automatic)
        XCTAssertEqual(UpdateMode(checks:true,downloads:false),.notify)
        XCTAssertEqual(UpdateMode(checks:false,downloads:true),.manual)
        XCTAssertEqual(UpdateMode(checks:false,downloads:false),.manual)
    }
}
