import SwiftUI

/// Generated only when the workspace palette changes. Terminal ANSI colors stay independent.
struct WorkspaceColors {
    let surface,card,fog,ink,quiet,brand,jade,line,selection:Color
    let surfaceRGB,sidebarRGB,cardRGB,inkRGB,quietRGB,accentRGB:Int

    init(_ theme:TerminalTheme) {
        let bg=theme.bg
        let dark=TerminalTheme.luminance(bg)<0.179
        let edge=dark ? 0xffffff:0
        let mix=TerminalTheme.mix
        let canvas=mix(bg,dark ? 0:0xffffff,dark ? 0.06:0.30)
        let sidebar=mix(canvas,0,dark ? 0.17:0.038)
        let raised=mix(canvas,0xffffff,dark ? 0.055:0.62)
        let surfaces=[canvas,sidebar,raised,bg]
        func legible(_ value:Int,_ target:Double)->Int {
            let worst=surfaces.min{TerminalTheme.ratio(edge,$0)<TerminalTheme.ratio(edge,$1)}!
            return TerminalTheme.readable(value,on:worst,ratio:target)
        }
        func color(_ rgb:Int)->Color {Color(nsColor:TerminalTheme.rgb(rgb))}
        let text=legible(theme.fg,9)
        let muted=legible(mix(text,canvas,0.31),4.6)
        let blue=legible(theme.palette[4],5.7)
        let green=legible(theme.palette[2],4.5)
        surfaceRGB=canvas;sidebarRGB=sidebar;cardRGB=raised
        inkRGB=text;quietRGB=muted;accentRGB=blue
        surface=color(canvas);card=color(raised);fog=color(sidebar)
        ink=color(text);quiet=color(muted);brand=color(blue);jade=color(green)
        line=color(text).opacity(dark ? 0.17:0.13)
        selection=color(blue).opacity(dark ? 0.16:0.085)
    }
}
private struct WorkspaceColorsKey:EnvironmentKey {
    static let defaultValue=WorkspaceColors(.paper)
}
extension EnvironmentValues {
    var chrome:WorkspaceColors {
        get { self[WorkspaceColorsKey.self] }
        set { self[WorkspaceColorsKey.self]=newValue }
    }
}
