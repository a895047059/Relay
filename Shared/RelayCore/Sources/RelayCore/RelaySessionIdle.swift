import Foundation

public enum RelaySessionIdle: Sendable {
    public static func label(_ elapsed: TimeInterval, language: RelayLanguageCode = .english) -> String {
        let minutes = Int(max(0, elapsed) / 60)
        if minutes == 0 { return language.text("Just now") }
        let hours = minutes / 60
        if hours >= 24 { return language.text("Idle {0}d", [hours / 24]) }
        if hours > 0 {
            let suffix = minutes % 60 == 0 ? "" : language.text(" {0}m", [minutes % 60])
            return language.text("Idle {0}h", [hours]) + suffix
        }
        return language.text("Idle {0}m", [minutes])
    }

    public static func compact(_ elapsed: TimeInterval, language: RelayLanguageCode = .english) -> String {
        let minutes = Int(max(0, elapsed) / 60)
        if minutes == 0 { return language.text("now") }
        let hours = minutes / 60
        if hours >= 24 { return language.text("{0}d", [hours / 24]) }
        if hours > 0 { return language.text("{0}h", [hours]) }
        return language.text("{0}m", [minutes])
    }
}
