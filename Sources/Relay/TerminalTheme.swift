import AppKit
import SwiftUI
import class SwiftTerm.LocalProcessTerminalView

struct TerminalTheme:Equatable {
    var name:String
    var bg:Int
    var fg:Int
    var cursor:Int
    var selection:Int
    var selectedText:Int
    var palette:[Int]
    static let paper=TerminalTheme(name:"雾白",bg:0xf5f6f8,fg:0x222b39,cursor:0x245ac1,selection:0xc8dcff,selectedText:0x122548,
        palette:[0x1e293b,0xb6203b,0x08663f,0x895000,0x1852aa,0x8535a5,0x00646c,0x4c5867,
                 0x606b7c,0xc22c49,0x087444,0x925700,0x1e59bf,0x9143af,0x007078,0x364456])
    static let sand=TerminalTheme(name:"暖砂",bg:0xf8f4e9,fg:0x302c27,cursor:0x99502c,selection:0xe3d5ab,selectedText:0x29261c,
        palette:[0x24251e,0xa82d26,0x396228,0x945300,0x255895,0x813372,0x006165,0x625f50,
                 0x71674f,0xad3432,0x43672c,0x83500a,0x31599a,0x803580,0x086669,0x4c463d])
    static let night=TerminalTheme(name:"深海",bg:0x19202e,fg:0xdde6f4,cursor:0x9abaff,selection:0x334d76,selectedText:0xffffff,
        palette:[0x27364b,0xff8692,0x87d7ad,0xf7cb88,0x8bb9ff,0xc7a2fb,0x72d4df,0xdce5f2,
                 0x97a6be,0xff9da8,0x9ce7bd,0xffd59e,0xa5caff,0xd9bafa,0x86e8ef,0xf0f4fb])
    // Palette values from Ghostty’s bundled iTerm2-Color-Schemes collection.
    // Only built-in variants adjust text, caret and selection for readability.
    static let presets:[TerminalTheme]=[
        paper,sand,
        adapted("GitHub Light",0xffffff,0x1f2328,0x0969da,0x1f2328,
                [0x24292f,0xcf222e,0x116329,0x4d2d00,0x0969da,0x8250df,0x1b7c83,0x6e7781,0x57606a,0xa40e26,0x1a7f37,0x633c01,0x218bff,0xa475f9,0x3192aa,0x8c959f]),
        adapted("Catppuccin Latte",0xeff1f5,0x4c4f69,0xdc8a78,0xdc8a78,
                [0xbcc0cc,0xd20f39,0x40a02b,0xdf8e1d,0x1e66f5,0xea76cb,0x179299,0x5c5f77,0xacb0be,0xe7103f,0x46b02f,0xe49931,0x3878f6,0xef95d7,0x19a1a8,0x6c6f85]),
        adapted("Rosé Pine Dawn",0xfaf4ed,0x575279,0x575279,0xdfdad9,
                [0xf2e9e1,0xb4637a,0x286983,0xea9d34,0x56949f,0x907aa9,0xd7827e,0x575279,0x9893a5,0xb4637a,0x286983,0xea9d34,0x56949f,0x907aa9,0xd7827e,0x575279]),
        adapted("Tokyo Night Day",0xe1e2e7,0x3760bf,0x3760bf,0x99a7df,
                [0xe9e9ed,0xf52a65,0x587539,0x8c6c3e,0x2e7de9,0x9854f1,0x007197,0x6172b0,0xa1a6c5,0xf52a65,0x587539,0x8c6c3e,0x2e7de9,0x9854f1,0x007197,0x3760bf]),
        night,
        adapted("GitHub Dark",0x0d1117,0xe6edf3,0x2f81f7,0xe6edf3,
                [0x484f58,0xff7b72,0x3fb950,0xd29922,0x58a6ff,0xbc8cff,0x39c5cf,0xb1bac4,0x6e7681,0xffa198,0x56d364,0xe3b341,0x79c0ff,0xd2a8ff,0x56d4dd,0xffffff]),
        adapted("Catppuccin Mocha",0x1e1e2e,0xcdd6f4,0xf5e0dc,0xf5e0dc,
                [0x45475a,0xf38ba8,0xa6e3a1,0xf9e2af,0x89b4fa,0xf5c2e7,0x94e2d5,0xbac2de,0x585b70,0xf7aec2,0xc2ecbf,0xfcd682,0xaeccfc,0xf398da,0xb1eae1,0xa6adc8]),
        adapted("Tokyo Night",0x1a1b26,0xc0caf5,0xc0caf5,0x283457,
                [0x15161e,0xf7768e,0x9ece6a,0xe0af68,0x7aa2f7,0xbb9af7,0x7dcfff,0xa9b1d6,0x414868,0xf7768e,0x9ece6a,0xe0af68,0x7aa2f7,0xbb9af7,0x7dcfff,0xc0caf5]),
        adapted("Dracula",0x282a36,0xf8f8f2,0xf8f8f2,0x44475a,
                [0x21222c,0xff5555,0x50fa7b,0xf1fa8c,0xbd93f9,0xff79c6,0x8be9fd,0xf8f8f2,0x6272a4,0xff6e6e,0x69ff94,0xffffa5,0xd6acff,0xff92df,0xa4ffff,0xffffff]),
        adapted("Nord",0x2e3440,0xd8dee9,0xeceff4,0xeceff4,
                [0x3b4252,0xbf616a,0xa3be8c,0xebcb8b,0x81a1c1,0xb48ead,0x88c0d0,0xe5e9f0,0x596377,0xbf616a,0xa3be8c,0xebcb8b,0x81a1c1,0xb48ead,0x8fbcbb,0xeceff4]),
    ]
    static func adapted(_ name:String,_ bg:Int,_ fg:Int,_ cursor:Int,_ selection:Int,_ palette:[Int])->Self {
        let text=readable(fg,on:bg,ratio:10.1)
        return Self(name:name,bg:bg,fg:text,cursor:readable(cursor,on:bg,ratio:3),
                    selection:selection,selectedText:readable(text,on:selection,ratio:4.6),palette:palette)
    }
    static func mix(_ a:Int,_ b:Int,_ t:Double)->Int {
        var result=0
        for shift in [0,8,16] {
            let x=Double((a>>shift)&255), y=Double((b>>shift)&255)
            result |= Int((x+(y-x)*t).rounded())<<shift
        }
        return result
    }
    static func ratio(_ a:Int,_ b:Int)->Double {
        let x=luminance(a)+0.05,y=luminance(b)+0.05
        return max(x,y)/min(x,y)
    }
    static func readable(_ value:Int,on bg:Int,ratio target:Double)->Int {
        guard ratio(value,bg)<target else {return value}
        let end=luminance(bg)>0.179 ? 0:0xffffff
        var lo=0.0,hi=1.0
        for _ in 0..<9 {
            let mid=(lo+hi)*0.5
            if ratio(mix(value,end,mid),bg)>=target {hi=mid} else {lo=mid}
        }
        return mix(value,end,hi)
    }
    static func rgb(_ v:Int)-> NSColor {
        NSColor(srgbRed:CGFloat((v>>16)&255)/255,green:CGFloat((v>>8)&255)/255,blue:CGFloat(v&255)/255,alpha:1)
    }
    var background:Color {Color(nsColor:Self.rgb(bg))}
    var foreground:Color {Color(nsColor:Self.rgb(fg))}
    var dark:Bool { Self.luminance(bg)<Self.luminance(fg) }
    static func luminance(_ v:Int)->Double {
        func linear(_ n:Int)->Double {
            let c=Double(n & 255)/255
            return c <= 0.04045 ? c/12.92:pow((c+0.055)/1.055,2.4)
        }
        return 0.2126*linear(v>>16)+0.7152*linear(v>>8)+0.0722*linear(v)
    }
    @MainActor func install(_ terminal:LocalProcessTerminalView,improve:Bool,opacity:Double=1.0,translucentCells:Bool=true) {
        let clamped=CGFloat(WindowSurface.clampOpacity(opacity))
        terminal.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
        terminal.nativeForegroundColor=Self.rgb(fg)
        terminal.nativeBackgroundColor=Self.rgb(bg).withAlphaComponent(clamped)
        terminal.translucentCellBackgrounds=clamped < 0.999 && translucentCells
        terminal.caretColor=Self.rgb(cursor)
        terminal.caretTextColor=Self.rgb(bg)
        terminal.selectedTextBackgroundColor=Self.rgb(selection)
        terminal.selectedTextForegroundColor=Self.rgb(selectedText)
        terminal.minimumContrastRatio=improve ? 4.5:1
        terminal.collapseBrightColorsToBase=false
        terminal.installColors(palette.map{.init(red8:UInt16($0>>16),green8:UInt16(($0>>8)&255),blue8:UInt16($0&255))})
        terminal.updateColorScheme(dark ? .dark:.light)
    }
    static func parse(_ content:String,name:String) -> TerminalTheme? {
        var values=[String:Int]()
        for row in content.split(separator:"\n") {
            let parts=row.split(separator:"=",maxSplits:2).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
            guard parts.count>=2,let raw=parts.last else {continue}
            let hex=raw.hasPrefix("#") ? String(raw.dropFirst()):raw
            guard hex.count==6,hex.allSatisfy(\.isHexDigit),let rgb=Int(hex,radix:16) else {continue}
            if parts[0]=="palette" && parts.count==3 { values["p"+parts[1]]=rgb }
            else if parts.count==2 {values[parts[0]]=rgb}
        }
        guard let bg=values["background"],let fg=values["foreground"],fg != bg else {return nil}
        var result=Self.luminance(bg)<Self.luminance(fg) ? night:paper
        result.name=name;result.bg=bg;result.fg=fg
        result.cursor=values["cursor-color"] ?? fg
        result.selection=values["selection-background"] ?? result.selection
        result.selectedText=values["selection-foreground"] ?? fg
        for i in 0..<16 {if let x=values["p"+String(i)] {result.palette[i]=x}}
        return result
    }
    static func read(_ file:URL) -> TerminalTheme? {
        let resolved=file.resolvingSymlinksInPath()
        guard let meta=try? resolved.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),
              meta.isRegularFile==true,(meta.fileSize ?? 0)<256*1024,
              let str=try? String(contentsOf:resolved,encoding:.utf8) else {return nil}
        return parse(str,name:file.lastPathComponent)
    }
    static func saved() -> TerminalTheme {
        let value=UserDefaults.standard.string(forKey:"terminalTheme") ?? ""
        if value.hasPrefix("/") {return read(URL(fileURLWithPath:value)) ?? paper}
        return presets.first{$0.name==value} ?? paper
    }
    static func ghostty() -> [URL] {
        let fm=FileManager.default
        let home=fm.homeDirectoryForCurrentUser.path
        let dirs=["\(home)/.config/ghostty/themes","\(home)/Library/Application Support/com.mitchellh.ghostty/themes","/Applications/Ghostty.app/Contents/Resources/ghostty/themes","\(home)/Applications/Ghostty.app/Contents/Resources/ghostty/themes","\(home)/Applications/Ghostty SSH.app/Contents/Resources/ghostty/themes"]
        var seen=Set<String>()
        return dirs.flatMap { (try? fm.contentsOfDirectory(at:URL(fileURLWithPath:$0),includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? [] }
            .filter {seen.insert($0.lastPathComponent).inserted}
            .sorted {$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}
    }
}


enum TerminalLettering:String,CaseIterable {
    case fine="精细",crisp="清晰",soft="柔和"
    var weight:NSFont.Weight {self == .crisp ? .medium:.regular}
    static var saved:Self {Self(rawValue:UserDefaults.standard.string(forKey:"terminalLettering") ?? "") ?? .crisp}
}
