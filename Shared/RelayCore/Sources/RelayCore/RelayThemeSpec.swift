import Foundation

public struct RelayThemeChrome: Codable, Equatable, Hashable, Sendable {
    public let surface: String
    public let sidebar: String
    public let card: String
    public let ink: String
    public let quiet: String
    public let accent: String
    public let jade: String
    public let lineOpacity: Double
    public let selectionOpacity: Double

    public init(
        surface: String,
        sidebar: String,
        card: String,
        ink: String,
        quiet: String,
        accent: String,
        jade: String,
        lineOpacity: Double,
        selectionOpacity: Double
    ) {
        self.surface = surface
        self.sidebar = sidebar
        self.card = card
        self.ink = ink
        self.quiet = quiet
        self.accent = accent
        self.jade = jade
        self.lineOpacity = lineOpacity
        self.selectionOpacity = selectionOpacity
    }
}

public struct RelayThemeSpec: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let localizedKey: String?
    public let dark: Bool
    public let background: String
    public let foreground: String
    public let cursor: String
    public let selection: String
    public let selectedText: String
    public let palette: [String]
    public let chrome: RelayThemeChrome

    public init(
        id: String,
        name: String,
        localizedKey: String? = nil,
        dark: Bool,
        background: String,
        foreground: String,
        cursor: String,
        selection: String,
        selectedText: String,
        palette: [String],
        chrome: RelayThemeChrome
    ) {
        self.id = id
        self.name = name
        self.localizedKey = localizedKey
        self.dark = dark
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.selection = selection
        self.selectedText = selectedText
        self.palette = palette
        self.chrome = chrome
    }

    public func localizedName(language: RelayLanguageCode = .english) -> String {
        if let localizedKey {
            return language.text(localizedKey)
        }
        return name
    }

    private struct ThemesBundleFile: Codable {
        let version: Int
        let themes: [RelayThemeSpec]
    }

    public static let presets: [RelayThemeSpec] = {
        guard let url = Bundle.module.url(forResource: "themes", withExtension: "json", subdirectory: "Resources")
                ?? Bundle.module.url(forResource: "themes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ThemesBundleFile.self, from: data) else {
            return []
        }
        return decoded.themes
    }()

    public static var paper: RelayThemeSpec {
        presets.first(where: { $0.id == "paper" }) ?? presets[0]
    }

    public static var sand: RelayThemeSpec {
        presets.first(where: { $0.id == "sand" }) ?? paper
    }

    public static var night: RelayThemeSpec {
        presets.first(where: { $0.id == "night" }) ?? paper
    }

    public static func preset(named nameOrID: String) -> RelayThemeSpec? {
        presets.first(where: { $0.name == nameOrID || $0.id == nameOrID })
    }

    public static func hexToRGB(_ hex: String) -> Int? {
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard cleaned.count == 6, cleaned.allSatisfy(\.isHexDigit) else { return nil }
        return Int(cleaned, radix: 16)
    }

    public static func rgbToHex(_ value: Int) -> String {
        String(format: "#%06x", value & 0xffffff)
    }

    public static func luminance(_ value: Int) -> Double {
        func linear(_ n: Int) -> Double {
            let c = Double(n & 255) / 255.0
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(value >> 16) + 0.7152 * linear(value >> 8) + 0.0722 * linear(value)
    }

    public static func contrastRatio(_ a: Int, _ b: Int) -> Double {
        let x = luminance(a) + 0.05
        let y = luminance(b) + 0.05
        return max(x, y) / min(x, y)
    }

    public static func mix(_ a: Int, _ b: Int, _ t: Double) -> Int {
        var result = 0
        for shift in [0, 8, 16] {
            let x = Double((a >> shift) & 255)
            let y = Double((b >> shift) & 255)
            result |= Int((x + (y - x) * t).rounded()) << shift
        }
        return result
    }

    public static func readable(_ value: Int, on bg: Int, ratio target: Double) -> Int {
        guard contrastRatio(value, bg) < target else { return value }
        let end = luminance(bg) > 0.179 ? 0 : 0xffffff
        var lo = 0.0, hi = 1.0
        for _ in 0..<9 {
            let mid = (lo + hi) * 0.5
            if contrastRatio(mix(value, end, mid), bg) >= target {
                hi = mid
            } else {
                lo = mid
            }
        }
        return mix(value, end, hi)
    }

    public static func computeChrome(bg: Int, fg: Int, palette: [Int]) -> RelayThemeChrome {
        let isDark = luminance(bg) < 0.179
        let edge = isDark ? 0xffffff : 0
        let canvas = mix(bg, isDark ? 0 : 0xffffff, isDark ? 0.06 : 0.30)
        let sidebar = mix(canvas, 0, isDark ? 0.17 : 0.038)
        let raised = mix(canvas, 0xffffff, isDark ? 0.055 : 0.62)
        let surfaces = [canvas, sidebar, raised, bg]
        func legible(_ value: Int, _ target: Double) -> Int {
            let worst = surfaces.min { contrastRatio(edge, $0) < contrastRatio(edge, $1) }!
            return readable(value, on: worst, ratio: target)
        }
        let text = legible(fg, 9)
        let muted = legible(mix(text, canvas, 0.31), 4.6)
        let blue = legible(palette.count > 4 ? palette[4] : fg, 5.7)
        let green = legible(palette.count > 2 ? palette[2] : fg, 4.5)
        return RelayThemeChrome(
            surface: rgbToHex(canvas),
            sidebar: rgbToHex(sidebar),
            card: rgbToHex(raised),
            ink: rgbToHex(text),
            quiet: rgbToHex(muted),
            accent: rgbToHex(blue),
            jade: rgbToHex(green),
            lineOpacity: isDark ? 0.17 : 0.13,
            selectionOpacity: isDark ? 0.16 : 0.085
        )
    }

    public static func parseGhosttyTheme(_ content: String, name: String) -> RelayThemeSpec? {
        var values = [String: Int]()
        for row in content.split(separator: "\n") {
            let parts = row.split(separator: "=", maxSplits: 2)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count >= 2, let raw = parts.last, let rgb = hexToRGB(raw) else { continue }
            if parts[0] == "palette" && parts.count == 3 {
                values["p" + parts[1]] = rgb
            } else if parts.count == 2 {
                values[parts[0]] = rgb
            }
        }
        guard let bg = values["background"], let fg = values["foreground"], fg != bg else { return nil }
        let isDark = luminance(bg) < luminance(fg)
        let fallback = isDark ? night : paper
        var pal = fallback.palette.compactMap(hexToRGB)
        for i in 0..<16 {
            if let override = values["p\(i)"] {
                pal[i] = override
            }
        }
        let cursor = values["cursor-color"] ?? fg
        let selection = values["selection-background"] ?? hexToRGB(fallback.selection) ?? fg
        let selectedText = values["selection-foreground"] ?? fg
        return RelayThemeSpec(
            id: "custom-" + name.lowercased(),
            name: name,
            localizedKey: nil,
            dark: isDark,
            background: rgbToHex(bg),
            foreground: rgbToHex(fg),
            cursor: rgbToHex(cursor),
            selection: rgbToHex(selection),
            selectedText: rgbToHex(selectedText),
            palette: pal.map(rgbToHex),
            chrome: computeChrome(bg: bg, fg: fg, palette: pal)
        )
    }
}
