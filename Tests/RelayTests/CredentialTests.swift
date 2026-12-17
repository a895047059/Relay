import XCTest
@testable import Relay

final class CredentialTests:XCTestCase {
    func testRejectNonRelayAccount() {
        for account in ["", "not-a-uuid", "unlock-", "unlock-unlock-"+UUID().uuidString] {
            XCTAssertNil(CredentialRequest(action:.read,account:account).perform())
        }
    }
    func testUnlockSurvivesRenameBeforeInspection() throws {
        var original=Host(id:"test",name:"Mac",group:"Test",address:"example.invalid",user:"test",port:"22",custom:true)
        XCTAssertFalse(UnlockChoice.available(for:original,original:original,isMac:false))
        XCTAssertTrue(UnlockChoice.available(for:original,original:original,isMac:true))
        original.login = .password
        original.secretID=UUID().uuidString
        for reuse in [true,false] {
            original.reuseLoginForUnlock=reuse
            original.unlockID=reuse ? nil:"unlock-"+UUID().uuidString
            var editing=original
            editing.name="Renamed"
            XCTAssertTrue(UnlockChoice.available(for:editing,original:original,isMac:false))
            let result=try editing.finalized(from:original,password:"",removePassword:false,unlock:UnlockChoice(original))
            XCTAssertEqual(result.unlockReference,original.unlockReference)
            editing.address="another.invalid"
            XCTAssertFalse(UnlockChoice.available(for:editing,original:original,isMac:false))
            XCTAssertThrowsError(try editing.finalized(from:original,password:"",removePassword:false,unlock:UnlockChoice(original)))
        }
    }
}
