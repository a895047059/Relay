import XCTest
@testable import Relay

final class RelayTests:XCTestCase {
    func testConfig() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        try FileManager.default.createDirectory(at:dir.appendingPathComponent("parts"),withIntermediateDirectories:true)
        try "Include parts/*.conf\nHost *\nHost second\nHost one".write(to:dir.appendingPathComponent("config"),atomically:true,encoding:.utf8)
        try "# @group Home（个人）\n# @desc 工作机\nHost one two *.lan\n User demo\n HostName localhost\n Port 2222\nInclude config\n".write(to:dir.appendingPathComponent("parts/one.conf"),atomically:true,encoding:.utf8)
        var reader=HostReader(folder:dir)
        let a=reader.load()
        XCTAssertEqual(a.map(\.id),["one","two","second"])
        XCTAssertEqual(a.first?.name,"工作机");XCTAssertEqual(a.first?.group,"个人")
        XCTAssertEqual(a.first?.endpoint,"demo@localhost:2222")
        XCTAssertEqual(a.first?.arguments,["--","one"])
    }
    func testInput() {
        for n in ["","-X","a/b","a;ls","$(id)","a b","a\nb","..","!","foo:bar",String(repeating:"t",count:65)] { XCTAssertFalse(RemoteSession.validName(n),n) }
        for n in ["dev-1","中文","app_v2","work.3"] { XCTAssertTrue(RemoteSession.validName(n),n) }
        for n in ["-oProxyCommand=cat","host name","a@b","a\nb"] {XCTAssertFalse(Host.safe(n))}
        XCTAssertTrue(Host.safe("::1"))
        XCTAssertEqual(SSH.quote("one'two"),"'one'\\''two'")
    }
    func testDiscovery() {
        let inv=Inventory("banner\nR_PLATFORM\tDarwin-arm64\nR_HAS_Z\t1\nR_HAS_T\t1\nR_Z\t开发\nR_T\twork-3\tcodex\t2\nR_Z\t;bad\n")
        XCTAssertEqual(inv.platform,"macos-aarch64")
        XCTAssertTrue(inv.tmux && inv.zmx)
        XCTAssertEqual(inv.entries.map(\.name),["开发","work-3"])
        XCTAssertEqual(inv.entries.last?.connected,true)
    }
    func testCommands() {
        let h=Host(id:"test",name:"T",group:"SSH",address:"example.net",user:"dev",port:"2022",custom:true)
        XCTAssertTrue(h.valid)
        XCTAssertEqual(h.arguments,["-p","2022","-l","dev","--","example.net"])
        XCTAssertNil(SSH.command(.init(kind:.plain,name:"SSH"),create:false))
        let z=RemoteSession(kind:.zmx,name:"dev")
        XCTAssertTrue(SSH.command(z,create:false)!.contains("|| {"))
        XCTAssertTrue(SSH.command(z,create:true,codex:true)!.hasSuffix("attach 'dev' codex"))
        let cmd=SSH.command(.init(kind:.tmux,name:"work-3"),create:false)!
        XCTAssertTrue(cmd.contains("attach-session -t ='work-3'"))
        XCTAssertFalse(cmd.contains("source-file"))
        // Defensive handling for invalid session names and dots in tmux names.
        for bad in ["","-rf","a;id","../x","foo:bar"] {
            XCTAssertEqual(SSH.command(.init(kind:.zmx,name:bad),create:true),"exit 1")
            XCTAssertEqual(SSH.command(.init(kind:.tmux,name:bad),create:false),"exit 1")
        }
        XCTAssertTrue(RemoteSession.validName("work.3",for:.zmx))
        XCTAssertFalse(RemoteSession.validName("work.3",for:.tmux))
        XCTAssertEqual(SSH.command(.init(kind:.tmux,name:"work.3"),create:true),"exit 1")
        XCTAssertTrue(SSH.command(.init(kind:.zmx,name:"work.3"),create:false)!.contains("zmx attach 'work.3'"))
    }

    func testHostSafeAndQuotedConfigParsing() throws {
        XCTAssertFalse(Host.safe("."))
        XCTAssertFalse(Host.safe(".."))
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        try FileManager.default.createDirectory(at:dir.appendingPathComponent("my conf"),withIntermediateDirectories:true)
        try """
        Include "my conf/*.conf"
        Host main
          HostName 1.2.3.4#inline-comment
          Port=2222 # trailing comment
          User = "alice" # user comment
          IdentityFile "/Users/test/my keys/id_ed25519"
        Host hashkey
          HostName = 5.6.7.8
          IdentityFile "/Users/test/my #1/id_rsa"
        """.write(to:dir.appendingPathComponent("config"),atomically:true,encoding:.utf8)
        try """
        Host inc
          HostName 10.0.0.1#c
        """.write(to:dir.appendingPathComponent("my conf/extra.conf"),atomically:true,encoding:.utf8)
        var reader=HostReader(folder:dir)
        let hosts=reader.load()
        XCTAssertEqual(hosts.map(\.id),["inc","main","hashkey"])
        let main=try XCTUnwrap(hosts.first{$0.id=="main"})
        XCTAssertEqual(main.address,"1.2.3.4")
        XCTAssertEqual(main.port,"2222")
        XCTAssertEqual(main.user,"alice")
        XCTAssertEqual(main.identity,"/Users/test/my keys/id_ed25519")
        XCTAssertEqual(hosts.first{$0.id=="hashkey"}?.identity,"/Users/test/my #1/id_rsa")
        XCTAssertEqual(hosts.first{$0.id=="inc"}?.address,"10.0.0.1")
    }

    func testInventoryCRLFAndHasFlags() {
        let raw="R_PLATFORM\tLinux-x86_64\r\nR_HOME\t/home/dev\r\nR_HAS_Z\t0\r\nR_HAS_T\t0\r\nR_Z\tdev\r\nR_T\tmain\tcodex\t1\t2\t1-2-$0\r\n"
        let inv=Inventory(raw)
        XCTAssertEqual(inv.platform,"linux-x86_64")
        XCTAssertEqual(inv.home,"/home/dev")
        XCTAssertFalse(inv.zmx)
        XCTAssertFalse(inv.tmux)
        XCTAssertEqual(inv.entries.map(\.name),["dev","main"])
        XCTAssertEqual(inv.entries.last?.instance,"1-2-$0")
    }

    func testProbeFiltersEndedZmxTombstones() throws {
        func runProbe(listOutput:String, shortOutput:String) throws -> Inventory {
            let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer {try? FileManager.default.removeItem(at:dir)}
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            let zmx=dir.appendingPathComponent("zmx")
            let script="""
            #!/bin/sh
            if [ "$1" = "list" ] && [ "$2" = "--short" ]; then
              printf '%s' \(SSH.quote(shortOutput))
            else
              printf '%s' \(SSH.quote(listOutput))
            fi
            """
            try script.write(to:zmx,atomically:true,encoding:.utf8)
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:zmx.path)
            let p=Process(), out=Pipe()
            p.executableURL=URL(fileURLWithPath:"/bin/sh")
            p.arguments=["-c",SSH.probe]
            p.environment=["HOME":dir.path,"PATH":dir.path+":/usr/bin:/bin"]
            p.standardOutput=out; p.standardInput=FileHandle.nullDevice; p.standardError=FileHandle.nullDevice
            try p.run()
            let data=out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus,0)
            return Inventory(String(decoding:data,as:UTF8.self))
        }

        // Mixed live + ended tombstones: keep only live.
        let mixed=try runProbe(
            listOutput:"name=live1\tpid=100\tclients=0\tcreated=1700000001\nname=dead1\tpid=101\tclients=0\tcreated=1700000002\tended=1700000099\n",
            shortOutput:"live1\ndead1\n"
        )
        XCTAssertTrue(mixed.zmx)
        XCTAssertEqual(mixed.entries.filter{$0.kind == .zmx}.map(\.name),["live1"])

        // All ended tombstones: must return empty and NOT fall back to `zmx list --short`.
        let allEnded=try runProbe(
            listOutput:"name=dead1\tpid=101\tclients=0\tcreated=1700000002\tended=1700000099\nname=dead2\tpid=102\tclients=0\tcreated=1700000003\tended=1700000100\n",
            shortOutput:"dead1\ndead2\n"
        )
        XCTAssertTrue(allEnded.zmx)
        XCTAssertTrue(allEnded.entries.filter{$0.kind == .zmx}.isEmpty)

        // Legacy output format: still falls back to `zmx list --short`.
        let legacy=try runProbe(listOutput:"legacy-format\n",shortOutput:"old1\n")
        XCTAssertEqual(legacy.entries.filter{$0.kind == .zmx}.map(\.name),["old1"])
    }

    func testSSHUploadValidationAndOutputLimits() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)

        let regular=dir.appendingPathComponent("ok.txt")
        try Data("hello".utf8).write(to:regular)
        let (handle,size)=try SSH.openUploadFile(regular)
        try? handle.close()
        XCTAssertEqual(size,5)

        // Reject file exceeding maxBytes.
        XCTAssertThrowsError(try SSH.openUploadFile(regular,maxBytes:4))

        // Reject symlink.
        let link=dir.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:regular)
        XCTAssertThrowsError(try SSH.openUploadFile(link))

        // Reject directory.
        XCTAssertThrowsError(try SSH.openUploadFile(dir))

        // Reject FIFO without blocking.
        let fifo=dir.appendingPathComponent("pipe.fifo")
        XCTAssertEqual(mkfifo(fifo.path,0o600),0)
        XCTAssertThrowsError(try SSH.openUploadFile(fifo))

        // ASCII-only extension filter.
        XCTAssertEqual(SSH.uploadSuffix(for:URL(fileURLWithPath:"/tmp/a.png")),".png")
        XCTAssertEqual(SSH.uploadSuffix(for:URL(fileURLWithPath:"/tmp/a.日志")),"")
        XCTAssertEqual(SSH.uploadSuffix(for:URL(fileURLWithPath:"/tmp/a.toolongextension")),"")

        // Random marker + last line + strict path whitelist.
        let marker="R_UPLOAD_abc123\t"
        let expected="upload-abc123.png"
        let forged="R_UPLOAD\t/tmp/$(id)\n\(marker)/home/dev/.local/share/relay/uploads/\(expected)\r\n"
        XCTAssertEqual(try SSH.parseUploadPath(forged,marker:marker,expectedName:expected),
                       "/home/dev/.local/share/relay/uploads/\(expected)")
        for bad in [
            "\(marker)/tmp/$(id)/\(expected)\n",
            "\(marker)/tmp/`id`/\(expected)\n",
            "\(marker)/tmp/../\(expected)\n",
            "\(marker)/tmp/with space/\(expected)\n",
            "\(marker)/tmp/other-name.png\n",
            "R_UPLOAD\t/home/dev/.local/share/relay/uploads/\(expected)\n"
        ] {
            XCTAssertThrowsError(try SSH.parseUploadPath(bad,marker:marker,expectedName:expected),bad)
        }

        // Output byte limit enforcement.
        let pipe=Pipe()
        try pipe.fileHandleForWriting.write(contentsOf:Data(repeating:65,count:64))
        try pipe.fileHandleForWriting.close()
        var receipt:UploadReceipt?=nil
        var hitLimit=false
        XCTAssertThrowsError(try SSH.collectOutput(from:pipe.fileHandleForReading,limit:32,receipt:&receipt,onLimit:{ hitLimit=true }))
        XCTAssertTrue(hitLimit)
    }

    func testSSHKeepaliveOptionsAndTemporaryEmptyInspectFailure() {
        XCTAssertEqual(
            SSH.options,
            ["-o","ConnectTimeout=8","-o","TCPKeepAlive=yes","-o","ServerAliveInterval=10","-o","ServerAliveCountMax=6","-o","RemoteCommand=none"]
        )
        do {
            _ = try SSH.parseInspectOutput("")
            XCTFail("Empty inspect output must throw RemoteFailure")
        } catch let failure as RemoteFailure {
            XCTAssertTrue(failure.temporary,"Empty inspect output must be temporary so auto-reconnect keeps retrying")
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }
}
