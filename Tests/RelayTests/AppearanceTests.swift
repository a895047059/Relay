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
}
