import AppKit
import CoreText
import SwiftUI

/// Native macOS WindowServer frosted-glass backdrop material.
enum GlassStyle: String, CaseIterable, Identifiable {
    case off = "off"
    case subtle = "subtle"
    case frosted = "frosted"
    case deep = "deep"

    var id: String { rawValue }

    var material: NSVisualEffectView.Material {
        switch self {
        case .off: return .windowBackground
        case .subtle: return .underWindowBackground
        case .frosted: return .hudWindow
        case .deep: return .popover
        }
    }

    var titleKey: String {
        switch self {
        case .off: return "Off"
        case .subtle: return "Subtle"
        case .frosted: return "Frosted"
        case .deep: return "Deep"
        }
    }

    var localizedName: String { tr(titleKey) }

    static func load(from store: UserDefaults = .standard) -> Self {
        Self(rawValue: store.string(forKey: "terminalGlass") ?? "") ?? .off
    }
}

/// Terminal inner margin preset (zero-cost layout inset inside TerminalSurround).
enum TerminalPadding: String, CaseIterable, Identifiable {
    case compact = "compact"
    case standard = "standard"
    case relaxed = "relaxed"

    var id: String { rawValue }

    var inset: CGSize {
        switch self {
        case .compact: return CGSize(width: 8, height: 6)
        case .standard: return CGSize(width: 14, height: 12)
        case .relaxed: return CGSize(width: 20, height: 16)
        }
    }

    var titleKey: String {
        switch self {
        case .compact: return "Compact"
        case .standard: return "Standard"
        case .relaxed: return "Relaxed"
        }
    }

    var localizedName: String { tr(titleKey) }

    static func load(from store: UserDefaults = .standard) -> Self {
        Self(rawValue: store.string(forKey: "terminalPadding") ?? "") ?? .standard
    }
}

/// Pure, allocation-free math for glass/opacity compositing across window, sidebar and terminal.
enum WindowSurface {
    static let minOpacity: Double = 0.55
    static let maxOpacity: Double = 1.00
    static let minLineHeight: Double = 1.00
    static let maxLineHeight: Double = 1.40
    static let opacityPresets: [(label: String, value: Double)] = [
        ("100%", 1.00),
        ("92%", 0.92),
        ("84%", 0.84),
        ("72%", 0.72),
    ]
    static let lineHeightPresets: [(label: String, value: Double)] = [
        ("1.0×", 1.00),
        ("1.1×", 1.10),
        ("1.2×", 1.20),
        ("1.3×", 1.30),
    ]

    static func clampOpacity(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(maxOpacity, max(minOpacity, value))
    }

    static func clampLineHeight(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(maxLineHeight, max(minLineHeight, (value * 100).rounded() / 100))
    }

    static func isTranslucent(glass: GlassStyle, opacity: Double) -> Bool {
        glass != .off || clampOpacity(opacity) < 0.999
    }

    /// Sidebar stays slightly lighter than the terminal under frosted glass, matching native macOS vibrancy.
    static func sidebarAlpha(glass: GlassStyle, opacity: Double, dark: Bool) -> Double {
        let clamped = clampOpacity(opacity)
        guard isTranslucent(glass: glass, opacity: clamped) else { return 1.0 }
        let base = glass == .off ? clamped : min(clamped, dark ? 0.76 : 0.72)
        return max(0.32, base - (glass == .off ? 0.04 : 0.08))
    }

    /// Main chrome (titlebar, toolbar, overview) blends smoothly with the backdrop while preserving readability.
    static func chromeAlpha(glass: GlassStyle, opacity: Double, dark: Bool) -> Double {
        let clamped = clampOpacity(opacity)
        guard isTranslucent(glass: glass, opacity: clamped) else { return 1.0 }
        if glass == .off { return clamped }
        return min(clamped, dark ? 0.84 : 0.82)
    }

    /// Effective Metal terminal background opacity (strictly clamped to `[minOpacity, maxOpacity]`).
    static func terminalAlpha(glass: GlassStyle, opacity: Double) -> Double {
        clampOpacity(opacity)
    }
}

/// Community-recognized coding & CJK-friendly monospace font presets + system font discovery.
struct CuratedFont: Identifiable, Equatable {
    let id: String
    let displayName: String
    let tagKey: String
    /// Ordered candidate family names (Nerd Font / CN variants preferred when installed).
    let candidates: [String]

    var localizedTag: String { tr(tagKey) }
}

enum TerminalFont {
    static let systemID = ""
    static let storageKey = "terminalFont"

    static let curated: [CuratedFont] = [
        CuratedFont(
            id: systemID,
            displayName: "SF Mono",
            tagKey: "Apple Retina · Native CJK",
            candidates: []
        ),
        CuratedFont(
            id: "Maple Mono",
            displayName: "Maple Mono",
            tagKey: "2:1 CJK · Rounded · Icons",
            candidates: ["Maple Mono NF CN", "Maple Mono CN", "Maple Mono NF", "Maple Mono"]
        ),
        CuratedFont(
            id: "JetBrains Mono",
            displayName: "JetBrains Mono",
            tagKey: "High legibility · Community standard",
            candidates: [
                "JetBrainsMono Nerd Font Mono",
                "JetBrainsMono Nerd Font",
                "JetBrainsMonoNL Nerd Font Mono",
                "JetBrainsMonoNL Nerd Font",
                "JetBrains Mono",
            ]
        ),
        CuratedFont(
            id: "Sarasa Term SC",
            displayName: "Sarasa Gothic",
            tagKey: "2:1 CJK · Crisp · High density",
            candidates: ["Sarasa Term SC", "Sarasa Mono SC", "Sarasa Fixed SC"]
        ),
        CuratedFont(
            id: "Fira Code",
            displayName: "Fira Code",
            tagKey: "Clean geometry · Classic coding",
            candidates: ["FiraCode Nerd Font Mono", "FiraCode Nerd Font", "Fira Code"]
        ),
        CuratedFont(
            id: "Cascadia Code",
            displayName: "Cascadia Code",
            tagKey: "Modern terminal · Balanced",
            candidates: ["CaskaydiaCove Nerd Font Mono", "CaskaydiaMono Nerd Font Mono", "Cascadia Mono", "Cascadia Code"]
        ),
        CuratedFont(
            id: "IBM Plex Mono",
            displayName: "IBM Plex Mono",
            tagKey: "Editorial · Sharp distinction",
            candidates: ["BlexMono Nerd Font Mono", "IBM Plex Mono"]
        ),
        CuratedFont(
            id: "Geist Mono",
            displayName: "Geist Mono",
            tagKey: "Minimal · Ultra-crisp",
            candidates: ["GeistMono Nerd Font Mono", "Geist Mono"]
        ),
        CuratedFont(
            id: "Iosevka",
            displayName: "Iosevka",
            tagKey: "Slender · Fits more columns",
            candidates: ["IosevkaTerm Nerd Font Mono", "Iosevka Nerd Font Mono", "Iosevka Term", "Iosevka"]
        ),
        CuratedFont(
            id: "Monaspace Neon",
            displayName: "Monaspace Neon",
            tagKey: "GitHub · Balanced texture",
            candidates: ["MonaspiceNe Nerd Font Mono", "Monaspace Neon"]
        ),
        CuratedFont(
            id: "Menlo",
            displayName: "Menlo",
            tagKey: "macOS built-in · Classic",
            candidates: ["Menlo"]
        ),
        CuratedFont(
            id: "MesloLGS NF",
            displayName: "Meslo / Hack",
            tagKey: "Oh-My-Zsh · Powerline favorite",
            candidates: ["MesloLGS Nerd Font Mono", "MesloLGS NF", "Hack Nerd Font Mono", "Hack"]
        ),
    ]

    private static var cachedFamilies: Set<String>?
    private static var cachedMonoFamilies: [String]?
    private static var fontObserverInstalled = false

    @MainActor private static func installFontObserverIfNeeded() {
        guard !fontObserverInstalled else { return }
        fontObserverInstalled = true
        NotificationCenter.default.addObserver(
            forName: Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                cachedFamilies = nil
                cachedMonoFamilies = nil
            }
        }
    }

    @MainActor static func availableFamilies() -> Set<String> {
        installFontObserverIfNeeded()
        if let cachedFamilies { return cachedFamilies }
        let set = Set(NSFontManager.shared.availableFontFamilies)
        cachedFamilies = set
        return set
    }

    /// Exact monospace/Nerd-Font family phrases that may omit macOS fixedPitchFontMask metadata.
    private static let exactCodingMonoPhrases = [
        "maple mono", "jetbrainsmono", "jetbrains mono", "fira code", "firacode",
        "sarasa term", "sarasa mono", "sarasa fixed", "cascadia mono", "cascadia code",
        "caskaydia", "ibm plex mono", "blexmono", "geist mono", "geistmono",
        "iosevka", "monaspace", "monaspice", "meslolgs", "hack nerd",
        "source code pro", "inconsolata", "consolas", "nerd font mono",
    ]

    /// Pure monospace family scan safe to run off the main thread when warming cache.
    /// Uses thread-safe CoreText APIs instead of main-thread-only NSFontManager/NSFont.
    nonisolated static func scanMonospaceFamilies() -> [String] {
        let families = (CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? []
        var result = Set<String>()
        var probeChars: [UniChar] = [0x0069, 0x0057] // 'i', 'W'
        for fam in families {
            let low = fam.lowercased()
            if low.hasPrefix(".") || low.contains("emoji") || low.contains("propo") { continue }
            if exactCodingMonoPhrases.contains(where: { low.contains($0) }) {
                result.insert(fam)
                continue
            }
            let attrs = [kCTFontFamilyNameAttribute: fam] as CFDictionary
            let desc = CTFontDescriptorCreateWithAttributes(attrs)
            let ctFont = CTFontCreateWithFontDescriptor(desc, 13, nil)
            guard CTFontGetSymbolicTraits(ctFont).contains(.traitMonoSpace) else { continue }
            var glyphs: [CGGlyph] = [0, 0]
            guard CTFontGetGlyphsForCharacters(ctFont, &probeChars, &glyphs, 2),
                  glyphs[0] != 0, glyphs[1] != 0 else { continue }
            var advances: [CGSize] = [.zero, .zero]
            CTFontGetAdvancesForGlyphs(ctFont, .horizontal, &glyphs, &advances, 2)
            if abs(advances[0].width - advances[1].width) < 0.01 {
                result.insert(fam)
            }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    @MainActor static func cachedMonospaceFamilies() -> [String]? {
        installFontObserverIfNeeded()
        return cachedMonoFamilies
    }

    @MainActor static func storeMonospaceFamilies(_ families: [String]) {
        installFontObserverIfNeeded()
        cachedMonoFamilies = families
    }

    /// Discovers installed monospace & developer fonts on this Mac (cached until system fonts change).
    @MainActor static func installedMonospaceFamilies() -> [String] {
        installFontObserverIfNeeded()
        if let cachedMonoFamilies { return cachedMonoFamilies }
        let scanned = scanMonospaceFamilies()
        cachedMonoFamilies = scanned
        return scanned
    }

    static func resolveFamilyName(for id: String, available: Set<String>) -> String? {
        if id.isEmpty { return nil }
        if let preset = curated.first(where: { $0.id == id }) {
            if let preferred = preset.candidates.first(where: { available.contains($0) }) {
                return preferred
            }
        }
        if available.contains(id) { return id }
        return nil
    }

    @MainActor static func resolveFamilyName(for id: String) -> String? {
        resolveFamilyName(for: id, available: availableFamilies())
    }

    @MainActor static func isInstalled(_ preset: CuratedFont) -> Bool {
        if preset.id.isEmpty { return true }
        return resolveFamilyName(for: preset.id) != nil
    }

    @MainActor static func displayName(for storedID: String) -> String {
        if storedID.isEmpty { return "SF Mono" }
        guard let resolved = resolveFamilyName(for: storedID) else { return "SF Mono" }
        if let preset = curated.first(where: { $0.id == storedID || $0.candidates.contains(resolved) }) {
            return preset.displayName
        }
        return resolved
    }

    /// Resolves the primary NSFont respecting TerminalLettering weight without accidentally promoting
    /// Regular-only families (such as Menlo, Courier New, PT Mono) to Bold.
    @MainActor static func resolve(family storedID: String, size: Double, lettering: TerminalLettering) -> NSFont {
        let clampedSize = CGFloat(max(10, min(26, size)))
        guard let family = resolveFamilyName(for: storedID) else {
            return .monospacedSystemFont(ofSize: clampedSize, weight: lettering.weight)
        }
        let fm = NSFontManager.shared
        let isValidNonBold: (NSFont) -> Bool = { font in
            font.familyName == family
                && !font.fontDescriptor.symbolicTraits.contains(.bold)
                && fm.weight(of: font) <= 7
        }
        if lettering == .crisp {
            let descriptor = NSFontDescriptor(fontAttributes: [
                .family: family,
                .traits: [NSFontDescriptor.TraitKey.weight: NSFont.Weight.medium],
            ])
            if let weighted = NSFont(descriptor: descriptor, size: clampedSize), isValidNonBold(weighted) {
                return weighted
            }
            if let managed = fm.font(withFamily: family, traits: [], weight: 6, size: clampedSize), isValidNonBold(managed) {
                return managed
            }
        }
        if let regular = fm.font(withFamily: family, traits: [], weight: 5, size: clampedSize), isValidNonBold(regular) {
            return regular
        }
        return NSFont(name: family, size: clampedSize) ?? .monospacedSystemFont(ofSize: clampedSize, weight: lettering.weight)
    }

    /// Pairs Latin-only monospace fonts with a crisp CJK fallback so mixed CJK/Latin lines stay aligned.
    @MainActor static func fallbackFonts(for storedID: String, size: Double) -> [NSFont] {
        guard let family = resolveFamilyName(for: storedID) else { return [] }
        let low = family.lowercased()
        let cjkIndicators = [" cn", " sc", " tc", " hk", " jp", " kr", "cjk", "sarasa", "wenkai", "pingfang", "hiragino", "source han"]
        if cjkIndicators.contains(where: { low.contains($0) }) {
            return []
        }
        let available = availableFamilies()
        let clampedSize = CGFloat(max(10, min(26, size)))
        let localeFallback: String
        switch LanguageSettings.shared.current {
        case .traditional: localeFallback = "PingFang TC"
        case .japanese: localeFallback = "Hiragino Sans"
        case .korean: localeFallback = "Apple SD Gothic Neo"
        default: localeFallback = "PingFang SC"
        }
        for candidate in ["Maple Mono NF CN", "Maple Mono CN", "Sarasa Term SC", "Sarasa Mono SC", localeFallback, "PingFang SC"] {
            if candidate != family, available.contains(candidate),
               let f = NSFontManager.shared.font(withFamily: candidate, traits: [], weight: 5, size: clampedSize) ?? NSFont(name: candidate, size: clampedSize) {
                return [f]
            }
        }
        return []
    }

    static func saved(from store: UserDefaults = .standard) -> String {
        store.string(forKey: storageKey) ?? systemID
    }
}

/// GPU-composited native NSVisualEffectView host that configures window translucency without SwiftUI blur overhead.
struct WindowBackdrop: NSViewRepresentable {
    let glass: GlassStyle
    let opacity: Double
    let dark: Bool
    let solidColor: NSColor

    func makeNSView(context: Context) -> BackdropView {
        let view = BackdropView()
        view.apply(glass: glass, opacity: opacity, dark: dark, solidColor: solidColor)
        return view
    }

    func updateNSView(_ nsView: BackdropView, context: Context) {
        nsView.apply(glass: glass, opacity: opacity, dark: dark, solidColor: solidColor)
    }

    final class BackdropView: NSVisualEffectView {
        private var currentGlass: GlassStyle = .off
        private var currentOpacity: Double = 1.0
        private var currentDark: Bool = false
        private var currentSolid: NSColor = .windowBackgroundColor

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            blendingMode = .behindWindow
            state = .followsWindowActiveState
            isEmphasized = false
            autoresizingMask = [.width, .height]
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureWindow()
        }

        func apply(glass: GlassStyle, opacity: Double, dark: Bool, solidColor: NSColor) {
            currentGlass = glass
            currentOpacity = WindowSurface.clampOpacity(opacity)
            currentDark = dark
            currentSolid = solidColor
            let desiredAppearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            if appearance?.name != desiredAppearance?.name { appearance = desiredAppearance }
            if glass == .off {
                if !isHidden { isHidden = true }
            } else {
                if material != glass.material { material = glass.material }
                if isHidden { isHidden = false }
            }
            configureWindow()
        }

        private func configureWindow() {
            guard let window else { return }
            let translucent = WindowSurface.isTranslucent(glass: currentGlass, opacity: currentOpacity)
            let opaqueChanged = window.isOpaque == translucent
            if opaqueChanged {
                window.isOpaque = !translucent
            }
            let targetBg: NSColor = translucent ? .clear : currentSolid
            if window.backgroundColor != targetBg {
                window.backgroundColor = targetBg
            }
            if !window.titlebarAppearsTransparent {
                window.titlebarAppearsTransparent = true
            }
            if opaqueChanged {
                window.hasShadow = true
                window.invalidateShadow()
            }
        }
    }
}
