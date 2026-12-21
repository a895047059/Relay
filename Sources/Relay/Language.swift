import SwiftUI
import os

enum RelayLanguage: String, CaseIterable, Sendable {
    case english = "en", simplified = "zh-Hans", traditional = "zh-Hant"
    case japanese = "ja", korean = "ko", german = "de", french = "fr"
    case spanish = "es", portuguese = "pt-BR", russian = "ru"

    var name: String {
        switch self {
        case .english: "English"
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .japanese: "日本語"
        case .korean: "한국어"
        case .german: "Deutsch"
        case .french: "Français"
        case .spanish: "Español"
        case .portuguese: "Português (Brasil)"
        case .russian: "Русский"
        }
    }

    // Static dictionaries are initialized lazily. No filesystem access on the UI path.
    var catalog: [String:String] {
        switch self {
        case .english: [:]
        case .simplified: Self.zhHans
        case .traditional: Self.zhHant
        case .japanese: Self.ja
        case .korean: Self.ko
        case .german: Self.de
        case .french: Self.fr
        case .spanish: Self.es
        case .portuguese: Self.ptBR
        case .russian: Self.ru
        }
    }

    func text(_ source:String, _ arguments:[CustomStringConvertible] = []) -> String {
        let format = catalog[source] ?? source
        guard !arguments.isEmpty else {return format}
        // Substitute only in the template. A filename can itself contain "{1}" or "%@".
        var remaining = format[...], result = ""
        while let start = remaining.firstIndex(of:"{") {
            guard let end = remaining[start...].firstIndex(of:"}") else { break }
            let next = remaining.index(after:end)
            if let i = Int(remaining[remaining.index(after:start)..<end]), arguments.indices.contains(i) {
                result += remaining[..<start] + arguments[i].description
                remaining = remaining[next...]
            } else {
                let advance = remaining.index(after:start)
                result += remaining[..<advance]
                remaining = remaining[advance...]
            }
        }
        return result + remaining
    }
}

@Observable final class LanguageSettings: Sendable {
    static let shared = LanguageSettings(store:.standard)
    static let key = "relay.interfaceLanguage"
    static let changed = Notification.Name("RelayInterfaceLanguageChanged")
    // Errors can be generated on transfer workers as well as on the main actor.
    private let state: OSAllocatedUnfairLock<RelayLanguage>
    init(store:UserDefaults) {
        state = .init(initialState:RelayLanguage(rawValue:store.string(forKey:Self.key) ?? "") ?? .english)
    }
    var current:RelayLanguage {
        access(keyPath:\.current)
        return state.withLock {$0}
    }
    @MainActor func select(_ language:RelayLanguage, store:UserDefaults = .standard) {
        guard current != language else {return}
        store.set(language.rawValue,forKey:Self.key)
        withMutation(keyPath:\.current) {state.withLock {$0 = language}}
        NotificationCenter.default.post(name:Self.changed,object:self)
    }
}

func tr(_ source:String, _ arguments:CustomStringConvertible...) -> String {
    LanguageSettings.shared.current.text(source,arguments)
}

struct LanguagePicker:View {
    var body:some View {
        let settings = LanguageSettings.shared
        HStack {
            Label(tr("Language"),systemImage:"globe")
            Spacer()
            Picker(tr("Language"),selection:Binding(get:{settings.current},set:{settings.select($0)})) {
                ForEach(RelayLanguage.allCases,id:\.self) {language in
                    Text(verbatim:language.name).tag(language)
                }
            }.labelsHidden().frame(width:210).accessibilityIdentifier("relay.language")
        }
    }
}

extension TerminalTheme {
    var localizedName:String {
        if self == .paper {return tr("Mist")}
        if self == .sand {return tr("Sand")}
        if self == .night {return tr("Deep Sea")}
        return name
    }
}
extension ScreenPreview {
    var localizedStatus:String? {
        switch status {
        case "待回复": tr("Needs reply")
        case "等待中": tr("Waiting")
        case "运行中": tr("Running")
        default: status
        }
    }
}

extension LoginMethod {
    var localizedName:String {
        switch self {
        case .automatic: tr("Automatic")
        case .password: tr("Password")
        case .key: tr("Private Key")
        }
    }
}
extension UpdateMode {
    var localizedName:String {
        switch self {
        case .automatic: tr("Automatic Updates")
        case .notify: tr("Notify Only")
        case .manual: tr("Manual Updates")
        }
    }
}
extension TerminalLettering {
    var localizedName:String {
        switch self {
        case .fine: tr("Fine")
        case .crisp: tr("Crisp")
        case .soft: tr("Soft")
        }
    }
}
