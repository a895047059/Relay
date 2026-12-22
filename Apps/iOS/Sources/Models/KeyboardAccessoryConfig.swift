import Foundation

enum TerminalAccessoryKey: String, Codable, CaseIterable, Identifiable, Sendable {
    case escape = "esc"
    case tab = "tab"
    case ctrl = "ctrl"
    case alt = "alt"
    case arrowUp = "up"
    case arrowDown = "down"
    case arrowLeft = "left"
    case arrowRight = "right"
    case altUp = "alt_up"
    case pipe = "pipe"
    case slash = "slash"
    case tilde = "tilde"
    case dash = "dash"
    case underscore = "underscore"
    case doubleQuote = "dquote"
    case singleQuote = "squote"
    case paste = "paste"
    case upload = "upload"
    case hideKeyboard = "hide"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .escape: return "Esc"
        case .tab: return "Tab"
        case .ctrl: return "Ctrl"
        case .alt: return "Alt"
        case .arrowUp: return "↑"
        case .arrowDown: return "↓"
        case .arrowLeft: return "←"
        case .arrowRight: return "→"
        case .altUp: return "Alt+↑"
        case .pipe: return "|"
        case .slash: return "/"
        case .tilde: return "~"
        case .dash: return "-"
        case .underscore: return "_"
        case .doubleQuote: return "\""
        case .singleQuote: return "'"
        case .paste: return "Paste"
        case .upload: return "Upload"
        case .hideKeyboard: return "Hide"
        }
    }

    var systemImage: String? {
        switch self {
        case .paste: return "doc.on.clipboard"
        case .upload: return "arrow.up.doc"
        case .hideKeyboard: return "keyboard.chevron.compact.down"
        default: return nil
        }
    }

    var accessibilityName: String {
        switch self {
        case .escape: return "Escape"
        case .tab: return "Tab"
        case .ctrl: return "Control modifier"
        case .alt: return "Alt or Option modifier"
        case .arrowUp: return "Up arrow"
        case .arrowDown: return "Down arrow"
        case .arrowLeft: return "Left arrow"
        case .arrowRight: return "Right arrow"
        case .altUp: return "Alt Up — previous prompt"
        case .pipe: return "Pipe"
        case .slash: return "Forward slash"
        case .tilde: return "Tilde"
        case .dash: return "Hyphen"
        case .underscore: return "Underscore"
        case .doubleQuote: return "Double quote"
        case .singleQuote: return "Single quote"
        case .paste: return "Paste from clipboard"
        case .upload: return "Upload photo or file"
        case .hideKeyboard: return "Dismiss keyboard"
        }
    }

    /// Sequence sent directly for non-modifier, non-action keys.
    var rawBytes: [UInt8]? {
        switch self {
        case .escape: return [0x1B]
        case .tab: return [0x09]
        case .arrowUp: return [0x1B, 0x5B, 0x41]
        case .arrowDown: return [0x1B, 0x5B, 0x42]
        case .arrowRight: return [0x1B, 0x5B, 0x43]
        case .arrowLeft: return [0x1B, 0x5B, 0x44]
        case .altUp: return [0x1B, 0x1B, 0x5B, 0x41]
        case .pipe: return Array("|".utf8)
        case .slash: return Array("/".utf8)
        case .tilde: return Array("~".utf8)
        case .dash: return Array("-".utf8)
        case .underscore: return Array("_".utf8)
        case .doubleQuote: return Array("\"".utf8)
        case .singleQuote: return Array("'".utf8)
        case .ctrl, .alt, .paste, .upload, .hideKeyboard:
            return nil
        }
    }

    static let defaultOrder: [TerminalAccessoryKey] = allCases
}

enum ModifierLatchState: Equatable, Sendable {
    case off
    case sticky // single tap: applies to next keypress then resets
    case locked // double tap: stays active until tapped again
}

struct KeyboardAccessoryPreferences: Codable, Equatable, Sendable {
    var enabledKeys: [TerminalAccessoryKey]
    var collapsed: Bool

    static let `default` = KeyboardAccessoryPreferences(
        enabledKeys: TerminalAccessoryKey.defaultOrder,
        collapsed: false
    )

    static let storageKey = "relay.ios.accessoryBar.v1"

    static func load(from defaults: UserDefaults = .standard) -> KeyboardAccessoryPreferences {
        guard let data = defaults.data(forKey: storageKey),
              let prefs = try? JSONDecoder().decode(KeyboardAccessoryPreferences.self, from: data),
              !prefs.enabledKeys.isEmpty else {
            return .default
        }
        return prefs
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
