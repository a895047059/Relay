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

    func testAskPassBrokerSingleUseExpiryAndPeerValidation() throws {
        let secretID=UUID().uuidString
        let otherID=UUID().uuidString
        let secret=Data("p@ss'word$123".utf8)
        var now:TimeInterval=1000
        var allowPeer=true
        let broker=AskPassBroker(
            peerValidator:{ _ in allowPeer },
            secretProvider:{ $0 == secretID ? secret : nil },
            clock:{ now }
        )
        defer { broker.stop() }

        let ticket=try XCTUnwrap(broker.issue(secretID:secretID,interactive:true,ttl:60,maxUses:1))
        XCTAssertEqual(ticket.token.count,64)
        let dirPath=(ticket.socketPath as NSString).deletingLastPathComponent
        var dirStat=stat(), sockStat=stat()
        XCTAssertEqual(lstat(dirPath,&dirStat),0)
        XCTAssertEqual(dirStat.st_mode & 0o777,0o700)
        XCTAssertEqual(lstat(ticket.socketPath,&sockStat),0)
        XCTAssertEqual(sockStat.st_mode & S_IFMT,S_IFSOCK)
        XCTAssertEqual(sockStat.st_mode & 0o777,0o600)

        // Confirm succeeds for interactive ticket without consuming the password use.
        XCTAssertNotNil(AskPassBroker.request(action:.confirm,socketPath:ticket.socketPath,token:ticket.token,secretID:secretID))
        // Wrong secretID or forged token must be rejected without consuming the valid ticket.
        XCTAssertNil(AskPassBroker.request(action:.password,socketPath:ticket.socketPath,token:String(repeating:"a",count:64),secretID:secretID))
        // Peer validation failure must be rejected.
        allowPeer=false
        XCTAssertNil(AskPassBroker.request(action:.password,socketPath:ticket.socketPath,token:ticket.token,secretID:secretID))
        allowPeer=true
        // First valid password fetch succeeds.
        XCTAssertEqual(AskPassBroker.request(action:.password,socketPath:ticket.socketPath,token:ticket.token,secretID:secretID),secret)
        // Replay of the same token must fail.
        XCTAssertNil(AskPassBroker.request(action:.password,socketPath:ticket.socketPath,token:ticket.token,secretID:secretID))

        // Non-interactive ticket must reject confirm, and wrong secretID invalidates the token.
        let batch=try XCTUnwrap(broker.issue(secretID:secretID,interactive:false,ttl:60,maxUses:1))
        XCTAssertNil(AskPassBroker.request(action:.confirm,socketPath:batch.socketPath,token:batch.token,secretID:secretID))
        XCTAssertNil(AskPassBroker.request(action:.password,socketPath:batch.socketPath,token:batch.token,secretID:otherID))

        // Expired ticket must be rejected.
        let expiring=try XCTUnwrap(broker.issue(secretID:secretID,interactive:false,ttl:10,maxUses:1))
        now+=11
        XCTAssertNil(AskPassBroker.request(action:.password,socketPath:expiring.socketPath,token:expiring.token,secretID:secretID))
    }

    func testAskPassRejectsMissingOrForgedBrokerCredentials() {
        let validID=UUID().uuidString
        XCTAssertNil(LoginStore.resolveAskPassSecret(id:validID,prompt:"user@127.0.0.1's password:",environment:["RELAY_ASK_ID":validID]))
        XCTAssertFalse(LoginStore.canConfirmAskPass(id:validID,prompt:"The authenticity... fingerprint yes/no?",environment:["RELAY_ASK_ID":validID,"RELAY_ALLOW_CONFIRM":"1"]))
        XCTAssertFalse(LoginStore.verifyAskPassPeer(getpid(),expectedRootPID:getpid()))

        var host=Host(id:"pw",name:"PW",group:"Test",address:"example.invalid",user:"u",port:"22",custom:true)
        host.login = .password
        host.secretID=validID
        var env=["SSH_ASKPASS":"/stale/askpass","SSH_ASKPASS_REQUIRE":"force","RELAY_ASK_ID":"stale","RELAY_ASK_TOKEN":"stale","RELAY_ASK_SOCKET":"/tmp/stale","RELAY_ALLOW_CONFIRM":"1"]
        LoginStore.configure(host,environment:&env,interactive:false)
        XCTAssertEqual(env["SSH_ASKPASS"],Bundle.main.executablePath)
        XCTAssertEqual(env["SSH_ASKPASS_REQUIRE"],"force")
        XCTAssertEqual(env["RELAY_ASK_ID"],validID)
        XCTAssertEqual(env["RELAY_ASK_TOKEN"]?.count,64)
        XCTAssertNotNil(env["RELAY_ASK_SOCKET"])
        XCTAssertEqual(env["RELAY_ALLOW_CONFIRM"],"0")

        host.login = .automatic
        LoginStore.configure(host,environment:&env,interactive:false)
        XCTAssertNil(env["SSH_ASKPASS"])
        XCTAssertNil(env["SSH_ASKPASS_REQUIRE"])
        XCTAssertNil(env["RELAY_ASK_ID"])
        XCTAssertNil(env["RELAY_ASK_TOKEN"])
        XCTAssertNil(env["RELAY_ASK_SOCKET"])
        XCTAssertNil(env["RELAY_ALLOW_CONFIRM"])

        env["SSH_ASKPASS"]="/stale/askpass"
        env["SSH_ASKPASS_REQUIRE"]="force"
        host.login = .key
        LoginStore.configure(host,environment:&env,interactive:true)
        XCTAssertNil(env["SSH_ASKPASS"])
        XCTAssertNil(env["SSH_ASKPASS_REQUIRE"])

        env["SSH_ASKPASS"]="/stale/askpass"
        env["SSH_ASKPASS_REQUIRE"]="force"
        host.login = .password
        host.secretID=nil
        LoginStore.configure(host,environment:&env,interactive:true)
        XCTAssertNil(env["SSH_ASKPASS"])
        XCTAssertNil(env["SSH_ASKPASS_REQUIRE"])
    }

    func testAskPassBrokerTimeoutsForSlowPasswordAndShortConfirm() throws {
        XCTAssertEqual(AskPassBroker.defaultReadTimeout(for:.password),60)
        XCTAssertEqual(AskPassBroker.defaultReadTimeout(for:.confirm),3)

        let secretID=UUID().uuidString
        let secret=Data("keychain-prompt-secret".utf8)
        let slowBroker=AskPassBroker(
            peerValidator:{ _ in true },
            secretProvider:{ id in
                guard id == secretID else { return nil }
                Thread.sleep(forTimeInterval:3.2)
                return secret
            }
        )
        defer { slowBroker.stop() }
        let slowTicket=try XCTUnwrap(slowBroker.issue(secretID:secretID,interactive:true,ttl:60,maxUses:1))

        let releaseConfirm=DispatchSemaphore(value:0)
        let confirmBroker=AskPassBroker(
            peerValidator:{ _ in
                _ = releaseConfirm.wait(timeout:.now()+6)
                return true
            },
            secretProvider:{ _ in secret }
        )
        defer {
            releaseConfirm.signal()
            confirmBroker.stop()
        }
        let confirmTicket=try XCTUnwrap(confirmBroker.issue(secretID:secretID,interactive:true,ttl:60,maxUses:1))

        let group=DispatchGroup()
        let resultLock=NSLock()
        var passwordResult:Data?
        var confirmResult:Data?
        var confirmElapsed:TimeInterval=0

        group.enter()
        DispatchQueue.global(qos:.userInitiated).async {
            let res=AskPassBroker.request(action:.password,socketPath:slowTicket.socketPath,token:slowTicket.token,secretID:secretID)
            resultLock.withLock { passwordResult=res }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos:.userInitiated).async {
            let start=Date()
            let res=AskPassBroker.request(action:.confirm,socketPath:confirmTicket.socketPath,token:confirmTicket.token,secretID:secretID)
            let elapsed=Date().timeIntervalSince(start)
            releaseConfirm.signal()
            resultLock.withLock {
                confirmResult=res
                confirmElapsed=elapsed
            }
            group.leave()
        }

        XCTAssertEqual(group.wait(timeout:.now()+10),.success)
        XCTAssertEqual(passwordResult,secret)
        XCTAssertNil(confirmResult)
        XCTAssertGreaterThanOrEqual(confirmElapsed,2.5)
        XCTAssertLessThan(confirmElapsed,5.5)
    }

    func testAskPassBrokerConcurrentSingleUseContention() throws {
        let secretID=UUID().uuidString
        let secret=Data("one-time-secret".utf8)
        let broker=AskPassBroker(
            peerValidator:{ _ in true },
            secretProvider:{ $0 == secretID ? secret : nil }
        )
        defer { broker.stop() }

        let ticket=try XCTUnwrap(broker.issue(secretID:secretID,interactive:false,ttl:60,maxUses:1))
        let count=12
        let ready=DispatchSemaphore(value:0)
        let go=DispatchSemaphore(value:0)
        let group=DispatchGroup()
        let lock=NSLock()
        var results=[Data?]()

        for _ in 0..<count {
            group.enter()
            DispatchQueue.global(qos:.userInitiated).async {
                ready.signal()
                go.wait()
                let value=AskPassBroker.request(action:.password,socketPath:ticket.socketPath,token:ticket.token,secretID:secretID)
                lock.withLock { results.append(value) }
                group.leave()
            }
        }
        for _ in 0..<count { ready.wait() }
        for _ in 0..<count { go.signal() }
        XCTAssertEqual(group.wait(timeout:.now()+10),.success)
        let successes=results.compactMap { $0 }
        XCTAssertEqual(successes.count,1)
        XCTAssertEqual(successes.first,secret)
    }

    func testAskPassBrokerStopRemovesSocketAndDirectorySynchronously() throws {
        let secretID=UUID().uuidString
        let broker=AskPassBroker(peerValidator:{ _ in true },secretProvider:{ _ in Data("s".utf8) })
        let ticket=try XCTUnwrap(broker.issue(secretID:secretID,interactive:false,ttl:60,maxUses:1))
        let dirPath=(ticket.socketPath as NSString).deletingLastPathComponent
        XCTAssertEqual(access(ticket.socketPath,F_OK),0)
        XCTAssertEqual(access(dirPath,F_OK),0)

        broker.stop()
        XCTAssertNotEqual(access(ticket.socketPath,F_OK),0)
        XCTAssertNotEqual(access(dirPath,F_OK),0)
    }

    func testMacUnlockPassesNonceViaEnvironment() {
        let unlock=MacUnlock()
        let cmd=unlock.command(nil,user:"demo")
        XCTAssertTrue(cmd.contains("RELAY_UNLOCK_PREFIX=" + SSH.quote(unlock.prefix) + " /usr/bin/python3 -I -S -c "))
        XCTAssertFalse(cmd.contains(SSH.quote(MacUnlock.helper) + " " + SSH.quote(unlock.prefix)))
        XCTAssertFalse(MacUnlock.helper.contains("sys.argv[1]"))
        XCTAssertTrue(MacUnlock.helper.contains("os.environ.pop('RELAY_UNLOCK_PREFIX'"))
    }
}
