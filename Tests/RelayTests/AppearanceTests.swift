import XCTest
@testable import Relay

final class AppearanceTests:XCTestCase {
    func testWorkspaceConsistency() {
        let presets=TerminalTheme.presets
        XCTAssertEqual(presets.filter(\.dark).count,6)
        XCTAssertEqual(presets.filter{!$0.dark}.count,6)
        XCTAssertEqual(Set(presets.map(\.name)).count,presets.count)
        for theme in presets {
            let colors=WorkspaceColors(theme)
            XCTAssertEqual(theme.palette.count,16)
            for surface in [colors.surfaceRGB,colors.sidebarRGB,colors.cardRGB] {
                XCTAssertEqual(TerminalTheme.luminance(surface)<0.179,theme.dark,theme.name)
                XCTAssertGreaterThanOrEqual(TerminalTheme.ratio(colors.inkRGB,surface),9,theme.name)
                XCTAssertGreaterThanOrEqual(TerminalTheme.ratio(colors.quietRGB,surface),4.5,theme.name)
                XCTAssertGreaterThanOrEqual(TerminalTheme.ratio(colors.accentRGB,surface),4.5,theme.name)
            }
            XCTAssertGreaterThanOrEqual(TerminalTheme.ratio(theme.selection,theme.selectedText),4.5,theme.name)
        }
    }
    func testGhosttyImportIsUnmodified() throws {
        let t=try XCTUnwrap(TerminalTheme.parse("background = #202030\nforeground = #ddddff\npalette = 4=#222233",name:"自选"))
        let c=WorkspaceColors(t)
        XCTAssertEqual(t.palette[4],0x222233)
        XCTAssertEqual(t.fg,0xddddff)
        XCTAssertNotEqual(c.accentRGB,t.palette[4])
        XCTAssertGreaterThanOrEqual(TerminalTheme.ratio(c.accentRGB,c.surfaceRGB),4.5)
    }

    func testWindowSurfaceClampingAndAlphas() {
        XCTAssertEqual(WindowSurface.clampOpacity(0.1),WindowSurface.minOpacity,accuracy:0.0001)
        XCTAssertEqual(WindowSurface.clampOpacity(1.8),WindowSurface.maxOpacity,accuracy:0.0001)
        XCTAssertEqual(WindowSurface.clampOpacity(.nan),1.0,accuracy:0.0001)
        XCTAssertEqual(WindowSurface.clampOpacity(.infinity),1.0,accuracy:0.0001)

        XCTAssertEqual(WindowSurface.clampLineHeight(0.5),WindowSurface.minLineHeight,accuracy:0.0001)
        XCTAssertEqual(WindowSurface.clampLineHeight(2.5),WindowSurface.maxLineHeight,accuracy:0.0001)
        XCTAssertEqual(WindowSurface.clampLineHeight(.nan),1.0,accuracy:0.0001)

        // Opaque fast-path
        XCTAssertFalse(WindowSurface.isTranslucent(glass:.off,opacity:1.0))
        XCTAssertEqual(WindowSurface.sidebarAlpha(glass:.off,opacity:1.0,dark:true),1.0,accuracy:0.0001)
        XCTAssertEqual(WindowSurface.chromeAlpha(glass:.off,opacity:1.0,dark:false),1.0,accuracy:0.0001)
        XCTAssertEqual(WindowSurface.terminalAlpha(glass:.off,opacity:1.0),1.0,accuracy:0.0001)

        // Frosted glass at 84%
        XCTAssertTrue(WindowSurface.isTranslucent(glass:.frosted,opacity:0.84))
        let sideDark=WindowSurface.sidebarAlpha(glass:.frosted,opacity:0.84,dark:true)
        let chromeDark=WindowSurface.chromeAlpha(glass:.frosted,opacity:0.84,dark:true)
        XCTAssertGreaterThanOrEqual(sideDark,0.32)
        XCTAssertLessThan(sideDark,chromeDark)
        XCTAssertLessThanOrEqual(chromeDark,0.84)

        // Frosted sidebar/chrome with 100% solid terminal canvas
        XCTAssertTrue(WindowSurface.isTranslucent(glass:.subtle,opacity:1.0))
        XCTAssertLessThan(WindowSurface.sidebarAlpha(glass:.subtle,opacity:1.0,dark:false),0.8)
        XCTAssertEqual(WindowSurface.terminalAlpha(glass:.subtle,opacity:1.0),1.0,accuracy:0.0001)
    }

    @MainActor func testTerminalFontResolutionAndFallbacks() {
        XCTAssertEqual(Set(TerminalFont.curated.map(\.id)).count,TerminalFont.curated.count)
        for preset in TerminalFont.curated {
            XCTAssertFalse(preset.displayName.isEmpty)
            XCTAssertFalse(preset.localizedTag.isEmpty)
        }
        XCTAssertTrue(TerminalFont.isInstalled(TerminalFont.curated[0]))

        let sysFont=TerminalFont.resolve(family:TerminalFont.systemID,size:15,lettering:.crisp)
        XCTAssertEqual(sysFont.pointSize,15,accuracy:0.01)

        // Missing/uninstalled font falls back cleanly to SF Mono in both resolution and display name
        let missingFallback=TerminalFont.resolve(family:"NonExistentCodingFont-XYZ",size:99,lettering:.fine)
        XCTAssertEqual(missingFallback.pointSize,26,accuracy:0.01)
        XCTAssertEqual(TerminalFont.displayName(for:"NonExistentCodingFont-XYZ"),"SF Mono")

        // Curated NF/CN variant priority wins even when base family is also installed
        let syntheticAvailable:Set<String>=["Maple Mono","Maple Mono NF CN","JetBrains Mono","JetBrainsMono Nerd Font Mono","Fira Code"]
        XCTAssertEqual(TerminalFont.resolveFamilyName(for:"Maple Mono",available:syntheticAvailable),"Maple Mono NF CN")
        XCTAssertEqual(TerminalFont.resolveFamilyName(for:"JetBrains Mono",available:syntheticAvailable),"JetBrainsMono Nerd Font Mono")
        XCTAssertEqual(TerminalFont.resolveFamilyName(for:"Fira Code",available:syntheticAvailable),"Fira Code")

        // Regular-only families (Menlo, Courier New, PT Mono) must NOT be promoted to Bold under .crisp
        let fm=NSFontManager.shared
        for family in ["Menlo","Courier New","PT Mono"] where TerminalFont.availableFamilies().contains(family) {
            let resolved=TerminalFont.resolve(family:family,size:14,lettering:.crisp)
            XCTAssertEqual(resolved.familyName,family)
            XCTAssertFalse(resolved.fontDescriptor.symbolicTraits.contains(.bold),"\(family) must not resolve to Bold under .crisp")
            XCTAssertLessThanOrEqual(fm.weight(of:resolved),7,"\(family) weight \(fm.weight(of:resolved)) exceeds medium range")
        }
        XCTAssertFalse(TerminalFont.fallbackFonts(for:"Menlo",size:14).isEmpty)

        // Installed monospace scan excludes proportional fonts (e.g. Arial Unicode MS), hidden fonts, and emojis
        let mono=TerminalFont.installedMonospaceFamilies()
        XCTAssertFalse(mono.isEmpty)
        XCTAssertFalse(mono.contains("Arial Unicode MS"))
        XCTAssertFalse(mono.contains(where:{$0.hasPrefix(".")}))
        XCTAssertFalse(mono.contains(where:{$0.lowercased().contains("emoji")}))
    }

    @MainActor func testTerminalSurroundTranslucentStripsNonOverlapping() {
        let host=Host(id:"test-host",name:"Test",group:"Test",address:"127.0.0.1",user:"u",port:"22",custom:true)
        let console=Console(host:host,item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        let surround=TerminalSurround(frame:CGRect(x:0,y:0,width:800,height:500))
        surround.console=console
        surround.addSubview(console.terminal)
        surround.fitTerminal()

        // Opaque fast-path: single background color, edge strips hidden
        surround.updateBackground(TerminalTheme.rgb(TerminalTheme.night.bg),opacity:1.0,padding:.standard)
        XCTAssertFalse(surround.edgeStripsVisible)
        XCTAssertNotNil(surround.layer?.backgroundColor)

        // Translucent mode: 4 outer strips frame terminal.frame with zero overlap and zero gap
        surround.updateBackground(TerminalTheme.rgb(TerminalTheme.night.bg),opacity:0.84,padding:.relaxed)
        XCTAssertTrue(surround.edgeStripsVisible)
        XCTAssertNil(surround.layer?.backgroundColor)
        let inner=console.terminal.frame
        let strips=surround.edgeStripFrames
        XCTAssertEqual(strips.count,4)
        var area=inner.width * inner.height
        for strip in strips {
            let inter=strip.intersection(inner)
            XCTAssertTrue(inter.isNull || inter.width == 0 || inter.height == 0,"Strip \(strip) overlaps terminal \(inner)")
            area += strip.width * strip.height
        }
        XCTAssertEqual(area,surround.bounds.width * surround.bounds.height,accuracy:1.0)

        // Switching back to 100% solid restores opaque fast-path and hides strips
        surround.updateBackground(TerminalTheme.rgb(TerminalTheme.night.bg),opacity:1.0,padding:.relaxed)
        XCTAssertFalse(surround.edgeStripsVisible)
        XCTAssertNotNil(surround.layer?.backgroundColor)

        // Zero/tiny frame guard keeps last valid terminal size
        let preservedFrame=console.terminal.frame
        surround.frame=CGRect(x:0,y:0,width:40,height:20)
        surround.fitTerminal()
        XCTAssertEqual(console.terminal.frame,preservedFrame)
        console.stop()
    }

    @MainActor func testWindowBackdropConfiguresWindowTranslucency() {
        let solid=TerminalTheme.rgb(TerminalTheme.night.bg)
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:400),styleMask:[.titled],backing:.buffered,defer:false)
        let backdrop=WindowBackdrop.BackdropView(frame:NSRect(x:0,y:0,width:600,height:400))
        win.contentView=backdrop

        backdrop.apply(glass:.off,opacity:1.0,dark:true,solidColor:solid)
        XCTAssertTrue(backdrop.isHidden)
        XCTAssertTrue(win.isOpaque)
        XCTAssertEqual(win.backgroundColor,solid)
        XCTAssertTrue(win.titlebarAppearsTransparent)

        backdrop.apply(glass:.frosted,opacity:0.84,dark:true,solidColor:solid)
        XCTAssertFalse(backdrop.isHidden)
        XCTAssertEqual(backdrop.material,.hudWindow)
        XCTAssertFalse(win.isOpaque)
        XCTAssertEqual(win.backgroundColor,.clear)

        backdrop.apply(glass:.off,opacity:1.0,dark:false,solidColor:TerminalTheme.rgb(TerminalTheme.paper.bg))
        XCTAssertTrue(backdrop.isHidden)
        XCTAssertTrue(win.isOpaque)
        XCTAssertEqual(backdrop.appearance?.name,.aqua)
    }

    @MainActor func testWorkspaceAppearancePersistenceAndGlassNudge() throws {
        let suite="Relay.AppearanceTests."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {defaults.removePersistentDomain(forName:suite)}

        let model=Workspace(store:defaults)
        XCTAssertEqual(model.glass,.off)
        XCTAssertEqual(model.backgroundOpacity,1.0,accuracy:0.0001)
        XCTAssertEqual(model.fontFamily,TerminalFont.systemID)
        XCTAssertEqual(model.lineHeight,1.0,accuracy:0.0001)
        XCTAssertTrue(model.translucentCells)
        XCTAssertEqual(model.terminalPadding,.standard)

        // Turning glass on at 100% nudges opacity to 0.86 for instant feedback
        model.glass = .frosted
        XCTAssertEqual(model.backgroundOpacity,0.86,accuracy:0.0001)

        // Custom opacity is preserved when switching glass styles
        model.backgroundOpacity = 0.72
        model.glass = .deep
        XCTAssertEqual(model.backgroundOpacity,0.72,accuracy:0.0001)

        model.fontFamily = "Menlo"
        model.fontSize = 16
        model.lineHeight = 1.2
        model.translucentCells = false
        model.terminalPadding = .compact

        // Live console inherits all appearance properties
        let host=Host(id:"test-host",name:"Test",group:"Test",address:"127.0.0.1",user:"u",port:"22",custom:true)
        let console=model.makeConsole(host,RemoteSession(kind:.plain,name:"SSH"),create:false,codex:false)
        XCTAssertEqual(Double(console.terminal.backgroundOpacity),0.72,accuracy:0.01)
        XCTAssertFalse(console.terminal.translucentCellBackgrounds)
        XCTAssertEqual(Double(console.terminal.lineSpacing),1.2,accuracy:0.01)
        XCTAssertEqual(console.terminal.font.familyName,"Menlo")
        XCTAssertEqual(console.terminal.font.pointSize,16,accuracy:0.01)
        console.stop()

        // Persists across relaunch
        let reloaded=Workspace(store:defaults)
        XCTAssertEqual(reloaded.glass,.deep)
        XCTAssertEqual(reloaded.backgroundOpacity,0.72,accuracy:0.0001)
        XCTAssertEqual(reloaded.fontFamily,"Menlo")
        XCTAssertEqual(reloaded.fontSize,16,accuracy:0.0001)
        XCTAssertEqual(reloaded.lineHeight,1.2,accuracy:0.0001)
        XCTAssertFalse(reloaded.translucentCells)
        XCTAssertEqual(reloaded.terminalPadding,.compact)
    }

    func testScanMonospaceFamiliesRunsOffMainThreadSafely() async {
        let families=await Task.detached(priority:.userInitiated) {
            TerminalFont.scanMonospaceFamilies()
        }.value
        XCTAssertFalse(families.isEmpty)
        XCTAssertTrue(families.contains("Menlo"))
        XCTAssertFalse(families.contains("Arial Unicode MS"))
        XCTAssertFalse(families.contains(where:{$0.hasPrefix(".")}))
        XCTAssertFalse(families.contains(where:{$0.lowercased().contains("emoji")}))
        XCTAssertFalse(families.contains(where:{$0.lowercased().contains("propo")}))
    }

    func testGhosttySymlinkAndInvalidThemes() throws {
        let fm=FileManager.default
        let dir=fm.temporaryDirectory.appendingPathComponent("RelayThemeTest-"+UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? fm.removeItem(at:dir)}

        let target=dir.appendingPathComponent("real-theme")
        try "background = #1a1b26\nforeground = #c0caf5\n".write(to:target,atomically:true,encoding:.utf8)
        let link=dir.appendingPathComponent("LinkedTheme")
        try fm.createSymbolicLink(at:link,withDestinationURL:target)

        let parsed=try XCTUnwrap(TerminalTheme.read(link))
        XCTAssertEqual(parsed.name,"LinkedTheme")
        XCTAssertEqual(parsed.bg,0x1a1b26)
        XCTAssertEqual(parsed.fg,0xc0caf5)

        let invalid=dir.appendingPathComponent("broken")
        try "background = #111111\nforeground = #111111\n".write(to:invalid,atomically:true,encoding:.utf8)
        XCTAssertNil(TerminalTheme.read(invalid))
    }

    @MainActor func testWorkspaceCorruptUserDefaultsSelfHeals() throws {
        let suite="Relay.CorruptAppearanceTests."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {defaults.removePersistentDomain(forName:suite)}

        defaults.set(0.0,forKey:"terminalOpacity")
        defaults.set(10.0,forKey:"terminalLineHeight")
        defaults.set("invalid-glass",forKey:"terminalGlass")
        defaults.set("invalid-padding",forKey:"terminalPadding")
        defaults.set(999.0,forKey:"terminalSize")

        let model=Workspace(store:defaults)
        XCTAssertEqual(model.backgroundOpacity,WindowSurface.minOpacity,accuracy:0.0001)
        XCTAssertEqual(model.effectiveTerminalOpacity,WindowSurface.minOpacity,accuracy:0.0001)
        XCTAssertEqual(model.lineHeight,WindowSurface.maxLineHeight,accuracy:0.0001)
        XCTAssertEqual(model.glass,.off)
        XCTAssertEqual(model.terminalPadding,.standard)
        XCTAssertEqual(model.fontSize,26,accuracy:0.0001)
    }

    func testCardGridPaginationClamping() {
        XCTAssertEqual(CardGrid.clampedPage(2,pages:2),1)
        XCTAssertEqual(CardGrid.clampedPage(-3,pages:2),0)
        XCTAssertEqual(CardGrid.clampedPage(5,pages:0),0)
        // When pages shrinks from 3 -> 2 while page == 2, one step back goes directly to page 0.
        XCTAssertEqual(CardGrid.stepPage(2,delta:-1,pages:2),0)
        XCTAssertEqual(CardGrid.stepPage(2,delta:1,pages:2),1)
        XCTAssertEqual(CardGrid.stepPage(0,delta:-1,pages:2),0)
    }
}
