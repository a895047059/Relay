import Foundation

public enum RelayLanguageCode: String, CaseIterable, Codable, Hashable, Sendable {
    case english = "en"
    case simplified = "zh-Hans"
    case traditional = "zh-Hant"
    case japanese = "ja"
    case korean = "ko"
    case german = "de"
    case french = "fr"
    case spanish = "es"
    case portuguese = "pt-BR"
    case russian = "ru"

    public var displayName: String {
        switch self {
        case .english: return "English"
        case .simplified: return "简体中文"
        case .traditional: return "繁體中文"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .german: return "Deutsch"
        case .french: return "Français"
        case .spanish: return "Español"
        case .portuguese: return "Português (Brasil)"
        case .russian: return "Русский"
        }
    }

    public func text(_ source: String, _ arguments: [CustomStringConvertible] = []) -> String {
        RelayLocalization.shared.text(source, language: self, arguments: arguments)
    }
}

public struct RelayLanguageInfo: Codable, Equatable, Hashable, Sendable {
    public let code: String
    public let name: String
}

private struct LocalesBundleFile: Codable {
    let version: Int
    let defaultLanguage: String
    let languages: [RelayLanguageInfo]
    let entries: [String: [String: String]]
}

public struct RelayLocalization: Sendable {
    public static let shared: RelayLocalization = {
        guard let url = Bundle.module.url(forResource: "locales", withExtension: "json", subdirectory: "Resources")
                ?? Bundle.module.url(forResource: "locales", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(LocalesBundleFile.self, from: data) else {
            return RelayLocalization(languages: [], entries: [:])
        }
        return RelayLocalization(languages: decoded.languages, entries: decoded.entries)
    }()

    public let languages: [RelayLanguageInfo]
    public let entries: [String: [String: String]]

    public init(languages: [RelayLanguageInfo], entries: [String: [String: String]]) {
        self.languages = languages
        self.entries = entries
    }

    public var allKeys: Set<String> {
        Set(entries.keys)
    }

    public func catalog(for language: RelayLanguageCode) -> [String: String] {
        var result = [String: String]()
        result.reserveCapacity(entries.count)
        let code = language.rawValue
        for (key, map) in entries {
            if let value = map[code] {
                result[key] = value
            }
        }
        return result
    }

    public func text(
        _ source: String,
        language: RelayLanguageCode = .english,
        arguments: [CustomStringConvertible] = []
    ) -> String {
        let template: String
        if language == .english {
            template = source
        } else {
            template = entries[source]?[language.rawValue] ?? source
        }
        return Self.format(template, arguments: arguments)
    }

    /// Single-pass placeholder substitution. Never re-expands substituted arguments.
    public static func format(_ template: String, arguments: [CustomStringConvertible]) -> String {
        guard !arguments.isEmpty else { return template }
        var remaining = template[...]
        var result = ""
        while let start = remaining.firstIndex(of: "{") {
            guard let end = remaining[start...].firstIndex(of: "}") else { break }
            let next = remaining.index(after: end)
            if let index = Int(remaining[remaining.index(after: start)..<end]),
               arguments.indices.contains(index) {
                result += remaining[..<start] + arguments[index].description
                remaining = remaining[next...]
            } else {
                let advance = remaining.index(after: start)
                result += remaining[..<advance]
                remaining = remaining[advance...]
            }
        }
        return result + remaining
    }
}
