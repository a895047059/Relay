import Foundation
import XCTest
@testable import RelayCore

final class RelayCoreTests: XCTestCase {
    private static func goldenCasesURL() -> URL {
        // Shared/RelayCore/Tests/RelayCoreTests/RelayCoreTests.swift -> Shared/Protocol/golden_cases.json
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // RelayCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // RelayCore
            .deletingLastPathComponent() // Shared
            .appendingPathComponent("Protocol/golden_cases.json")
    }

    private func loadGolden() throws -> [String: Any] {
        let url = Self.goldenCasesURL()
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testGoldenShellQuote() throws {
        let cases = try XCTUnwrap(try loadGolden()["shellQuote"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let input = try XCTUnwrap(item["input"] as? String)
            let expected = try XCTUnwrap(item["expected"] as? String)
            XCTAssertEqual(RelaySSHCommands.shellQuote(input), expected, "input=\(input)")
        }
    }

    func testGoldenHostSafe() throws {
        let cases = try XCTUnwrap(try loadGolden()["hostSafe"] as? [[String: Any]])
        for item in cases {
            let input = try XCTUnwrap(item["input"] as? String)
            let expected = try XCTUnwrap(item["expected"] as? Bool)
            XCTAssertEqual(RelayHost.safe(input), expected, "input=\(input.debugDescription)")
        }
    }

    func testGoldenHostConfigTokenize() throws {
        let cases = try XCTUnwrap(try loadGolden()["hostConfigTokenize"] as? [[String: Any]])
        for item in cases {
            let line = try XCTUnwrap(item["line"] as? String)
            let expected = try XCTUnwrap(item["expected"] as? [String])
            XCTAssertEqual(RelayHostReader.tokenize(line), expected, "line=\(line)")
        }
    }

    func testGoldenSessionValidNameAndInstanceID() throws {
        let golden = try loadGolden()
        let nameCases = try XCTUnwrap(golden["sessionValidName"] as? [[String: Any]])
        for item in nameCases {
            let name = try XCTUnwrap(item["name"] as? String)
            let kindRaw = try XCTUnwrap(item["kind"] as? String)
            let kind = try XCTUnwrap(RelaySessionKind(rawValue: kindRaw))
            let expected = try XCTUnwrap(item["expected"] as? Bool)
            XCTAssertEqual(RelaySession.validName(name, for: kind), expected, "\(kindRaw):\(name)")
        }
        let idCases = try XCTUnwrap(golden["sessionInstanceID"] as? [[String: Any]])
        for item in idCases {
            let kindRaw = try XCTUnwrap(item["kind"] as? String)
            let kind = try XCTUnwrap(RelaySessionKind(rawValue: kindRaw))
            let instance = try XCTUnwrap(item["instance"] as? String)
            let expected = try XCTUnwrap(item["expected"] as? Bool)
            let session = RelaySession(kind: kind, name: "demo", instance: instance)
            XCTAssertEqual(session.hasInstanceID, expected, "\(kindRaw):\(instance)")
        }
    }

    func testGoldenTaskName() throws {
        let golden = try loadGolden()
        let cases = try XCTUnwrap(golden["taskName"] as? [[String: Any]])
        for item in cases {
            let title = try XCTUnwrap(item["title"] as? String)
            let program = try XCTUnwrap(item["program"] as? String)
            let expected = item["expected"] as? String
            XCTAssertEqual(RelaySession.taskName(title, program: program), expected, "title=\(title)")
        }
        let liveCases = try XCTUnwrap(golden["liveTitle"] as? [[String: Any]])
        for item in liveCases {
            let title = try XCTUnwrap(item["title"] as? String)
            let program = try XCTUnwrap(item["program"] as? String)
            let expected = item["expected"] as? String
            XCTAssertEqual(RelaySession.liveTitle(title, program: program), expected, "liveTitle=\(title)")
        }
        let existing: Set<String> = ["amber-10", "cedar-42"]
        let generated = RelaySession.randomName(excluding: existing)
        XCTAssertFalse(existing.contains(generated))
        XCTAssertTrue(RelaySession.validName(generated, for: .zmx))
        XCTAssertTrue(RelaySession.validName(generated, for: .tmux))
    }

    func testGoldenInventoryParse() throws {
        let cases = try XCTUnwrap(try loadGolden()["inventoryParse"] as? [[String: Any]])
        for item in cases {
            let caseName = try XCTUnwrap(item["name"] as? String)
            let raw = try XCTUnwrap(item["raw"] as? String)
            let expected = try XCTUnwrap(item["expected"] as? [String: Any])
            let inv = RelayInventory(raw)
            XCTAssertEqual(inv.platform, expected["platform"] as? String, caseName)
            XCTAssertEqual(inv.home, expected["home"] as? String, caseName)
            XCTAssertEqual(inv.zmx, expected["zmx"] as? Bool, caseName)
            XCTAssertEqual(inv.tmux, expected["tmux"] as? Bool, caseName)
            let expectedEntries = try XCTUnwrap(expected["entries"] as? [[String: Any]])
            XCTAssertEqual(inv.entries.count, expectedEntries.count, caseName)
            for (actual, exp) in zip(inv.entries, expectedEntries) {
                XCTAssertEqual(actual.kind.rawValue, exp["kind"] as? String, caseName)
                XCTAssertEqual(actual.name, exp["name"] as? String, caseName)
                XCTAssertEqual(actual.program, exp["program"] as? String, caseName)
                XCTAssertEqual(actual.connected, exp["connected"] as? Bool, caseName)
                XCTAssertEqual(actual.legacySymbols, exp["legacySymbols"] as? Bool, caseName)
                XCTAssertEqual(actual.instance, exp["instance"] as? String, caseName)
                XCTAssertEqual(actual.taskTitle, exp["taskTitle"] as? String, caseName)
            }
        }
    }

    func testGoldenSessionCommands() throws {
        let cases = try XCTUnwrap(try loadGolden()["sessionCommands"] as? [[String: Any]])
        for item in cases {
            let action = try XCTUnwrap(item["action"] as? String)
            let kindStr = try XCTUnwrap(item["kind"] as? String)
            let kind: RelaySessionKind = kindStr == "zmx" ? .zmx : (kindStr == "tmux" ? .tmux : .plain)
            let name = try XCTUnwrap(item["name"] as? String)
            let instance = (item["instance"] as? String) ?? ""
            let session = RelaySession(kind: kind, name: name, instance: instance)
            let cmd: String
            switch action {
            case "connect":
                let allowRecreate = (item["allowRecreate"] as? Bool) ?? true
                cmd = RelaySSHCommands.connectCommand(for: session, allowRecreate: allowRecreate)
            case "resume":
                let nonce = item["mismatchNonce"] as? String
                cmd = RelaySSHCommands.resumeCommand(for: session, mismatchNonce: nonce)
            case "create":
                let codex = (item["codex"] as? Bool) ?? false
                cmd = try XCTUnwrap(RelaySSHCommands.createCommand(for: session, codex: codex))
            case "kill":
                cmd = try RelaySSHCommands.killCommand(for: session)
            default:
                XCTFail("Unknown action \(action)")
                continue
            }
            if let exact = item["expectedExact"] as? String {
                XCTAssertEqual(cmd, exact, "\(action):\(kindStr):\(name)")
            }
            if let contains = item["expectedContains"] as? [String] {
                for needle in contains {
                    XCTAssertTrue(cmd.contains(needle), "Expected \(needle) in \(action):\(kindStr):\(name)")
                }
            }
            if let notContains = item["expectedNotContains"] as? [String] {
                for needle in notContains {
                    XCTAssertFalse(cmd.contains(needle), "Did not expect \(needle) in \(action):\(kindStr):\(name)")
                }
            }
        }
    }

    func testGoldenSafeNameAndResolvedDownloadName() throws {
        let golden = try loadGolden()
        let safeCases = try XCTUnwrap(golden["safeName"] as? [[String: Any]])
        for item in safeCases {
            let expected = try XCTUnwrap(item["expected"] as? Bool)
            let candidate: String
            if let repChar = item["repeatChar"] as? String, let repCount = item["repeatCount"] as? Int {
                candidate = String(repeating: repChar, count: repCount)
            } else {
                candidate = try XCTUnwrap(item["name"] as? String)
            }
            XCTAssertEqual(RelayFileProtocol.safeName(candidate), expected, "candidate=\(candidate.debugDescription)")
        }
        let dlCases = try XCTUnwrap(golden["resolvedDownloadName"] as? [[String: Any]])
        for item in dlCases {
            let headerName = item["headerName"] as? String
            let queryPath = try XCTUnwrap(item["queryPath"] as? String)
            let isZip = try XCTUnwrap(item["isZip"] as? Bool)
            let expected = try XCTUnwrap(item["expected"] as? String)
            XCTAssertEqual(
                RelayFileProtocol.resolvedDownloadName(headerName: headerName, queryPath: queryPath, isZip: isZip),
                expected
            )
        }
    }

    func testGoldenTerminalFilePath() throws {
        let golden = try loadGolden()
        let parseCases = try XCTUnwrap(golden["terminalFilePathParse"] as? [[String: Any]])
        for item in parseCases {
            let raw = try XCTUnwrap(item["raw"] as? String)
            let explicit = (item["explicit"] as? Bool) ?? false
            let expected = item["expected"] as? String
            XCTAssertEqual(TerminalFilePath.parse(raw, explicit: explicit), expected, "raw=\(raw)")
        }
        let resolveCases = try XCTUnwrap(golden["terminalFilePathResolve"] as? [[String: Any]])
        for item in resolveCases {
            let link = item["link"] as? String
            let explicit = try XCTUnwrap(item["explicit"] as? Bool)
            let row = try XCTUnwrap(item["row"] as? String)
            let offset = try XCTUnwrap(item["offset"] as? Int)
            let expected = item["expected"] as? String
            XCTAssertEqual(
                TerminalFilePath.resolve(link: link, explicit: explicit, row: row, offset: offset),
                expected,
                "row=\(row) offset=\(offset)"
            )
        }
        let thinkingCases = try XCTUnwrap(golden["terminalFilePathThinkingContext"] as? [[String: Any]])
        XCTAssertFalse(thinkingCases.isEmpty)
        for item in thinkingCases {
            let row = try XCTUnwrap(item["row"] as? String)
            let previousRows = (item["previousRows"] as? [String]) ?? []
            let isDimOrItalic = (item["isDimOrItalic"] as? Bool) ?? false
            let expected = try XCTUnwrap(item["expected"] as? Bool)
            XCTAssertEqual(
                TerminalFilePath.isThinkingContext(
                    row: row,
                    previousRows: previousRows,
                    isDimOrItalic: isDimOrItalic
                ),
                expected,
                "thinkingContext row=\(row) prev=\(previousRows) dim=\(isDimOrItalic)"
            )
        }
        // Thinking context must suppress both implicit and explicit OSC-8 file links
        XCTAssertNil(
            TerminalFilePath.resolve(
                link: "file:///tmp/Console.swift",
                explicit: true,
                row: "  └ Read Sources/Relay/Console.swift",
                offset: 12
            )
        )
    }

    func testGoldenPreviewKindAndDetect() throws {
        let cases = try XCTUnwrap(try loadGolden()["previewKindAndDetect"] as? [[String: Any]])
        for item in cases {
            let path = try XCTUnwrap(item["path"] as? String)
            let expectedKind = item["expectedKind"] as? String
            let expectedDetect = item["expectedDetect"] as? String
            let data: Data
            if let b64 = item["prefixBase64"] as? String {
                data = Data(base64Encoded: b64) ?? Data()
            } else if let utf8 = item["prefixUtf8"] as? String {
                data = Data(utf8.utf8)
            } else {
                data = Data()
            }
            XCTAssertEqual(RelayPreviewKind.kind(for: path)?.rawValue, expectedKind, "kind(\(path))")
            XCTAssertEqual(RelayPreviewKind.detect(data, path: path)?.rawValue, expectedDetect, "detect(\(path))")
        }
    }

    func testGoldenSessionIdleAndLocalization() throws {
        let golden = try loadGolden()
        let idleCases = try XCTUnwrap(golden["sessionIdle"] as? [[String: Any]])
        for item in idleCases {
            let elapsed = try XCTUnwrap((item["elapsed"] as? NSNumber)?.doubleValue)
            let langRaw = try XCTUnwrap(item["language"] as? String)
            let lang = try XCTUnwrap(RelayLanguageCode(rawValue: langRaw))
            let expectedLabel = try XCTUnwrap(item["expectedLabel"] as? String)
            let expectedCompact = try XCTUnwrap(item["expectedCompact"] as? String)
            XCTAssertEqual(RelaySessionIdle.label(elapsed, language: lang), expectedLabel)
            XCTAssertEqual(RelaySessionIdle.compact(elapsed, language: lang), expectedCompact)
        }
        let locCases = try XCTUnwrap(golden["localization"] as? [[String: Any]])
        for item in locCases {
            let langRaw = try XCTUnwrap(item["language"] as? String)
            let lang = try XCTUnwrap(RelayLanguageCode(rawValue: langRaw))
            let source = try XCTUnwrap(item["source"] as? String)
            let args = (item["args"] as? [String]) ?? []
            let expected = try XCTUnwrap(item["expected"] as? String)
            XCTAssertEqual(lang.text(source, args), expected, "\(langRaw):\(source)")
        }
    }

    func testGoldenActivityAndAuthFailureGuard() throws {
        let golden = try loadGolden()
        let actCases = try XCTUnwrap(golden["sessionActivity"] as? [[String: Any]])
        for item in actCases {
            let text = try XCTUnwrap(item["text"] as? String)
            let expected = try XCTUnwrap(item["expectedRunning"] as? Bool)
            XCTAssertEqual(RelaySessionActivity.running(in: text), expected)
        }
        let authCases = try XCTUnwrap(golden["authFailureGuard"] as? [[String: Any]])
        for item in authCases {
            let tail = try XCTUnwrap(item["tail"] as? String)
            let expected = try XCTUnwrap(item["expectedBlocked"] as? Bool)
            XCTAssertEqual(RelayRecoveryRules.isAuthFailureBlocked(tail: tail), expected)
        }
        let expectedSSHOptions = try XCTUnwrap(golden["sshOptions"] as? [String])
        XCTAssertEqual(RelaySSHCommands.sshOptions, expectedSSHOptions)

        let transientCases = try XCTUnwrap(golden["transientDisconnectOutput"] as? [[String: Any]])
        for item in transientCases {
            let tail = try XCTUnwrap(item["tail"] as? String)
            let expected = try XCTUnwrap(item["expected"] as? Bool)
            XCTAssertEqual(RelayRecoveryRules.isTransientDisconnectOutput(tail), expected, "tail=\(tail)")
        }

        let reconnectCases = try XCTUnwrap(golden["recoveryShouldReconnect"] as? [[String: Any]])
        for item in reconnectCases {
            let exitCode = (item["exitCode"] as? NSNumber)?.int32Value
            let tail = try XCTUnwrap(item["tail"] as? String)
            let hasInstanceID = try XCTUnwrap(item["hasInstanceID"] as? Bool)
            let isPersistent = try XCTUnwrap(item["isPersistent"] as? Bool)
            let expected = try XCTUnwrap(item["expected"] as? Bool)
            XCTAssertEqual(
                RelayRecoveryRules.shouldReconnect(
                    exitCode: exitCode,
                    tail: tail,
                    hasInstanceID: hasInstanceID,
                    isPersistent: isPersistent
                ),
                expected,
                "exitCode=\(String(describing: exitCode)) tail=\(tail)"
            )
        }

        let delayCases = try XCTUnwrap(golden["recoveryRetryDelays"] as? [[String: Any]])
        XCTAssertEqual(RelayRecoveryRules.steadyRetryDelay, 60)
        for item in delayCases {
            let attempt = try XCTUnwrap(item["attempt"] as? Int)
            let expectedDelay = try XCTUnwrap(item["expectedDelay"] as? Int)
            XCTAssertEqual(RelayRecoveryRules.retryDelay(forAttempt: attempt), expectedDelay, "attempt=\(attempt)")
        }
    }

    func testThemesAndLocalizationResources() throws {
        XCTAssertEqual(RelayThemeSpec.presets.count, 12)
        XCTAssertEqual(RelayThemeSpec.presets.filter { !$0.dark }.count, 6)
        XCTAssertEqual(RelayThemeSpec.presets.filter { $0.dark }.count, 6)
        for theme in RelayThemeSpec.presets {
            XCTAssertEqual(theme.palette.count, 16, theme.id)
            let bg = try XCTUnwrap(RelayThemeSpec.hexToRGB(theme.background))
            let fg = try XCTUnwrap(RelayThemeSpec.hexToRGB(theme.foreground))
            let pal = theme.palette.compactMap(RelayThemeSpec.hexToRGB)
            XCTAssertEqual(pal.count, 16)
            XCTAssertEqual(theme.chrome, RelayThemeSpec.computeChrome(bg: bg, fg: fg, palette: pal), theme.id)
        }
        XCTAssertEqual(RelayThemeSpec.paper.localizedName(language: .english), "Mist")
        XCTAssertEqual(RelayThemeSpec.paper.localizedName(language: .simplified), "雾白")
        XCTAssertEqual(RelayThemeSpec.night.localizedName(language: .english), "Deep Sea")
        XCTAssertEqual(RelayThemeSpec.preset(named: "dracula")?.name, "Dracula")

        let loc = RelayLocalization.shared
        XCTAssertEqual(loc.languages.count, 10)
        XCTAssertEqual(loc.entries.count, 498)
        for lang in RelayLanguageCode.allCases {
            XCTAssertEqual(loc.catalog(for: lang).count, 498, lang.rawValue)
        }
    }

    func testHostReaderIncludesAndInlineParse() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relaycore-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("my conf"), withIntermediateDirectories: true)
        try """
        Include "my conf/*.conf"
        # @group Home（个人）
        # @desc 主机
        Host main
          HostName 1.2.3.4#inline-comment
          Port=2222 # trailing comment
          User = "alice"
          IdentityFile "/Users/test/my keys/id_ed25519"
        Host hashkey
          HostName = 5.6.7.8
          IdentityFile "/Users/test/my #1/id_rsa"
        """.write(to: dir.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        try "Host inc\n  HostName 10.0.0.1#c\n".write(
            to: dir.appendingPathComponent("my conf/extra.conf"),
            atomically: true,
            encoding: .utf8
        )
        var reader = RelayHostReader(folder: dir)
        let hosts = reader.load()
        XCTAssertEqual(hosts.map(\.id), ["inc", "main", "hashkey"])
        let main = try XCTUnwrap(hosts.first(where: { $0.id == "main" }))
        XCTAssertEqual(main.group, "个人")
        XCTAssertEqual(main.name, "主机")
        XCTAssertEqual(main.endpoint, "alice@1.2.3.4:2222")
        XCTAssertEqual(main.identity, "/Users/test/my keys/id_ed25519")
        XCTAssertEqual(hosts.first(where: { $0.id == "hashkey" })?.identity, "/Users/test/my #1/id_rsa")

        // Inline string parsing (iOS path)
        let inline = RelayHostReader.parse("Host prod\n  HostName 10.1.2.3\n  User ops\n  Port 2200\n")
        XCTAssertEqual(inline.count, 1)
        XCTAssertEqual(inline.first?.endpoint, "ops@10.1.2.3:2200")
        XCTAssertEqual(inline.first?.destinationFingerprint().count, 32)
    }

    func testFileQueryAndPreviewBoundaries() throws {
        let evil = "evil';touch XXX; echo '"
        let q = RemoteFileQuery(RelaySession(kind: .tmux, name: evil), path: evil, filter: evil)
        XCTAssertFalse(try q.command().contains(evil))
        XCTAssertThrowsError(
            try RemoteFileQuery(RelaySession(kind: .plain, name: "SSH"), path: String(repeating: "a", count: 9000)).command()
        )
        XCTAssertThrowsError(
            try RemoteFileQuery(RelaySession(kind: .plain, name: "SSH"), path: "/tmp/a\0b").command()
        )
        XCTAssertFalse(RelayPreviewKind.isAllowedImageDimensions(width: 10000, height: 10000))
        XCTAssertTrue(RelayPreviewKind.isAllowedImageDimensions(width: 8000, height: 8000))
        XCTAssertFalse(RelayPreviewKind.isAllowedImageDimensions(width: 0, height: 100))

        let html = Data("<!doctype html>\n<html lang=\"en\"><script>alert(1)</script></html>".utf8)
        let hardened = String(decoding: RelayPreviewKind.hardenedHTML(html), as: UTF8.self)
        XCTAssertTrue(hardened.contains("Content-Security-Policy"))
        XCTAssertTrue(hardened.contains("script-src 'none'"))
    }

    func testRecoveryNonceAndProbeTombstoneFilter() throws {
        let nonce = RelayRecoveryRules.makeMismatchNonce()
        XCTAssertTrue(nonce.hasPrefix("RelayMismatch-"))
        XCTAssertTrue(RelayRecoveryRules.matchesMismatchNonce(nonce, expected: nonce))
        XCTAssertFalse(RelayRecoveryRules.matchesMismatchNonce("RelayMismatch-other", expected: nonce))
        XCTAssertTrue(
            RelayRecoveryRules.shouldNegotiate(
                resuming: true, mismatchSeen: true, autoNegotiated: false, exitCode: 1, kind: .tmux
            )
        )
        XCTAssertFalse(
            RelayRecoveryRules.shouldNegotiate(
                resuming: true, mismatchSeen: false, autoNegotiated: false, exitCode: 1, kind: .tmux
            )
        )
        XCTAssertTrue(
            RelayRecoveryRules.isUnexpectedDisconnect(needsNegotiation: false, hasInstanceID: true, exitCode: 255)
        )
        XCTAssertFalse(
            RelayRecoveryRules.isUnexpectedDisconnect(needsNegotiation: false, hasInstanceID: true, exitCode: 0)
        )

        #if os(macOS)
        // Execute probeCommand against a fake zmx returning only ended tombstones.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relaycore-probe-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zmx = dir.appendingPathComponent("zmx")
        let script = """
        #!/bin/sh
        if [ "$1" = "list" ] && [ "$2" = "--short" ]; then
          printf 'dead1\\ndead2\\n'
        else
          printf 'name=dead1\\tpid=101\\tclients=0\\tcreated=1700000002\\tended=1700000099\\n'
        fi
        """
        try script.write(to: zmx, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: zmx.path)
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", RelaySSHCommands.probeCommand]
        p.environment = ["HOME": dir.path, "PATH": dir.path + ":/usr/bin:/bin"]
        p.standardOutput = pipe
        p.standardInput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        let inv = RelayInventory(String(decoding: data, as: UTF8.self))
        XCTAssertTrue(inv.zmx)
        XCTAssertTrue(inv.entries.filter { $0.kind == .zmx }.isEmpty)
        #endif
    }
}
