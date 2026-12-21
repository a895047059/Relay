import XCTest
import Observation
@testable import Relay

final class LanguageTests:XCTestCase {
    @MainActor func testDefaultChangeAndRelaunch() throws {
        let suite="Relay.LanguageTests."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {defaults.removePersistentDomain(forName:suite)}
        let settings=LanguageSettings(store:defaults)
        XCTAssertEqual(settings.current,.english)
        let changed=expectation(description:"Views observing the language are invalidated")
        withObservationTracking {
            XCTAssertEqual(settings.current.text("Settings"),"Settings")
        } onChange:{changed.fulfill()}
        settings.select(.japanese,store:defaults)
        wait(for:[changed],timeout:1)
        XCTAssertEqual(LanguageSettings(store:defaults).current.text("Settings"),"設定")
        settings.select(.simplified,store:defaults)
        XCTAssertEqual(LanguageSettings(store:defaults).current.text("Settings"),"偏好设置")
        defaults.set("not-supported",forKey:LanguageSettings.key)
        XCTAssertEqual(LanguageSettings(store:defaults).current,.english)
        XCTAssertNil(defaults.persistentDomain(forName:suite)?["AppleLanguages"])
    }

    func testCatalogsAndSubstitutions() {
        let keys=Set(RelayLanguage.simplified.catalog.keys)
        XCTAssertGreaterThan(keys.count,450)
        XCTAssertEqual(RelayLanguage.allCases.count,10)
        for language in RelayLanguage.allCases where language != .english {
            XCTAssertEqual(Set(language.catalog.keys),keys)
            for (key,value) in language.catalog {
                XCTAssertFalse(value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,key)
                let tokens = { (s:String) in s.matches(of: #/\{\d+\}/#).map { String($0.output) }.sorted() }
                XCTAssertEqual(tokens(key),tokens(value),"\(language) \(key)")
                for token in ["RelayKeychain","Codex","SSH","ZMX","tmux","~/.local/share/relay/bin"] where key.contains(token) {
                    XCTAssertTrue(value.localizedCaseInsensitiveContains(token),"\(language) \(key) — \(value)")
                }
            }
        }
        XCTAssertEqual(RelayLanguage.simplified.text("Open {0}, {1}, {2}",["{1} %@","main","zsh"]),"打开 {1} %@，main，zsh")
        XCTAssertEqual(RelayLanguage.english.text("Page {0}",[5]),"Page 5")
        XCTAssertEqual(RelayLanguage.english.text("Object {key} has {0} items",[3]),"Object {key} has 3 items")
        XCTAssertEqual(RelayLanguage.english.text("Nested {{0}} test",[7]),"Nested {7} test")
        XCTAssertEqual(RelayLanguage.english.text("Unclosed {0",[1]),"Unclosed {0")
        XCTAssertEqual(RelayLanguage.german.text("Import…"),"Importieren…")
        XCTAssertEqual(RelayLanguage.portuguese.text("Download"),"Baixar")
    }

    func testLocalizedElapsedAndStableStorage() {
        XCTAssertEqual(SessionIdle.label(7380,language:.english),"Idle 2h 3m")
        XCTAssertEqual(SessionIdle.label(600,language:.japanese),"10分前")
        XCTAssertEqual(SessionIdle.label(60,language:.simplified),"未操作 1 分钟")
        XCTAssertEqual(SessionIdle.compact(0,language:.english),"now")
        XCTAssertEqual(SessionIdle.compact(300,language:.english),"5m")
        XCTAssertEqual(SessionIdle.compact(7380,language:.english),"2h")
        XCTAssertEqual(SessionIdle.compact(86400,language:.english),"1d")
        XCTAssertEqual(SessionIdle.compact(600,language:.japanese),"10分")
        XCTAssertEqual(SessionIdle.compact(3600,language:.simplified),"1时")
        XCTAssertEqual(LoginMethod(rawValue:"密码"),.password)
        XCTAssertEqual(TerminalLettering(rawValue:"精细"),.fine)
        XCTAssertEqual(TerminalTheme.night.name,"深海")
    }
}
