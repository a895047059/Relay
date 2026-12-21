import SwiftUI

struct ThemePicker:View {
    @EnvironmentObject var m:Workspace
    @State private var show=false
    var body:some View {
        Tool("paintpalette",tr("Appearance · ")+m.theme.localizedName){show.toggle()}
            .popover(isPresented:$show,arrowEdge:.bottom) {
                ThemeBrowser().environmentObject(m)
                    .preferredColorScheme(m.theme.dark ? .dark:.light)
            }
    }
}

enum AppearanceTab: String, CaseIterable, Identifiable {
    case theme, text, glass
    var id:String { rawValue }
    var localizedName:String {
        switch self {
        case .theme: return tr("Theme")
        case .text: return tr("Text")
        case .glass: return tr("Glass")
        }
    }
}

struct ThemeBrowser:View {
    @EnvironmentObject var m:Workspace
    @State private var tab:AppearanceTab
    @State private var files=[URL]()
    @State private var monoFamilies:[String]=TerminalFont.cachedMonospaceFamilies() ?? []
    @State private var fontGeneration=0
    @State private var search=""
    @State private var problem=""
    @State private var library=false
    init(initialTab:AppearanceTab = .theme) {
        _tab = State(initialValue:initialTab)
    }
    private var chrome:WorkspaceColors {m.chrome}
    private var opacityPercent:Int { Int((m.effectiveTerminalOpacity * 100).rounded()) }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                Text(tr("Appearance")).font(.headline)
                Spacer()
                Text("\(m.theme.localizedName) · \(m.fontDisplayName) · \(opacityPercent)%")
                    .font(.system(size:11).monospacedDigit())
                    .foregroundStyle(chrome.quiet)
                    .lineLimit(1)
            }
            HStack(spacing:3) {
                ForEach(AppearanceTab.allCases) { item in
                    let active=tab == item
                    Button {tab=item} label:{
                        Text(item.localizedName)
                            .font(.system(size:12,weight:active ? .semibold:.medium))
                            .foregroundStyle(active ? chrome.ink:chrome.quiet)
                            .frame(maxWidth:.infinity).padding(.vertical,5.5)
                            .background(active ? chrome.card:Color.clear,in:RoundedRectangle(cornerRadius:7,style:.continuous))
                            .overlay(RoundedRectangle(cornerRadius:7,style:.continuous).strokeBorder(active ? chrome.line:Color.clear,lineWidth:0.75))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(3).background(chrome.ink.opacity(0.06),in:RoundedRectangle(cornerRadius:9,style:.continuous))

            Group {
                switch tab {
                case .theme: themeSection
                case .text: textSection
                case .glass: glassSection
                }
            }
            if !problem.isEmpty {Text(problem).font(.caption).foregroundStyle(.red)}
        }.padding(16).frame(width:448).foregroundStyle(chrome.ink).background(chrome.surface)
        .task(id:library) {
            guard library,files.isEmpty else {return}
            files=await Task.detached(priority:.utility){ TerminalTheme.ghostty() }.value
        }
        .task(id:"\(tab.rawValue)-\(fontGeneration)") {
            guard tab == .text,monoFamilies.isEmpty else {return}
            if let cached=TerminalFont.cachedMonospaceFamilies() {
                monoFamilies=cached
                return
            }
            let scanned=await Task.detached(priority:.userInitiated){ TerminalFont.scanMonospaceFamilies() }.value
            TerminalFont.storeMonospaceFamilies(scanned)
            monoFamilies=scanned
        }
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String))) { _ in
            monoFamilies=[]
            fontGeneration &+= 1
        }
    }

    private var themeSection:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:3) {
                ForEach([(false,tr("Curated")),(true,"Ghostty")],id:\.0) { isLib,label in
                    let active=library == isLib
                    Button {library=isLib} label:{
                        Text(label)
                            .font(.system(size:11.5,weight:active ? .semibold:.regular))
                            .foregroundStyle(active ? chrome.ink:chrome.quiet)
                            .frame(maxWidth:.infinity).padding(.vertical,4.5)
                            .background(active ? chrome.card:Color.clear,in:RoundedRectangle(cornerRadius:6,style:.continuous))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.padding(2.5).background(chrome.ink.opacity(0.055),in:RoundedRectangle(cornerRadius:8,style:.continuous))
            Group {
                if library {ghostty}
                else {
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:8) {
                        ForEach(TerminalTheme.presets,id:\.name){ t in
                            let selected=m.theme==t
                            Button {m.setTheme(t);problem=""} label:{
                                VStack(alignment:.leading,spacing:6) {
                                    HStack(spacing:4) {
                                        ForEach(1..<7,id:\.self){i in
                                            Circle().fill(Color(nsColor:TerminalTheme.rgb(t.palette[i]))).frame(width:8,height:8)
                                        }
                                        Spacer(minLength:0)
                                        Image(systemName:"checkmark").font(.system(size:11,weight:.bold)).opacity(selected ? 1:0)
                                    }
                                    Text(t.localizedName).font(.system(size:12,weight:.medium)).lineLimit(1).minimumScaleFactor(0.9)
                                }.padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:54,alignment:.leading)
                                    .foregroundStyle(t.foreground)
                                    .background(t.background,in:RoundedRectangle(cornerRadius:9))
                                    .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(selected ? chrome.brand:chrome.line,lineWidth:selected ? 2:1))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(t.localizedName).accessibilityAddTraits(selected ? .isSelected:[])
                        }
                    }
                }
            }.frame(height:240)
            Divider()
            HStack {
                Toggle(tr("Increase text contrast"),isOn:$m.contrast).toggleStyle(.switch).controlSize(.small)
                Spacer()
                Text(tr("Aa  0O  1l  Terminal"))
                    .font(Font(TerminalFont.resolve(family:m.fontFamily,size:13,lettering:m.lettering)))
                    .foregroundStyle(m.theme.foreground).padding(.vertical,4).padding(.horizontal,8)
                    .background(m.theme.background,in:RoundedRectangle(cornerRadius:5))
            }
        }
    }

    private var textSection:some View {
        let sortedCurated=TerminalFont.curated.filter { TerminalFont.isInstalled($0) } +
            TerminalFont.curated.filter { !TerminalFont.isInstalled($0) }
        let installedMono=monoFamilies
        let previewFont=TerminalFont.resolve(family:m.fontFamily,size:min(m.fontSize,15),lettering:m.lettering)
        let extraSpacing=CGFloat(max(0,m.lineHeight - 1.0)) * previewFont.pointSize
        return VStack(alignment:.leading,spacing:11) {
            // Live bilingual preview card
            VStack(alignment:.leading,spacing:4 + extraSpacing * 0.45) {
                HStack(spacing:6) {
                    Text(verbatim:"fn relay() -> Result<()> { // 0O 1lI != =>")
                        .font(Font(previewFont))
                        .foregroundStyle(m.theme.foreground)
                        .lineLimit(1)
                    Spacer(minLength:4)
                }
                HStack(spacing:6) {
                    Text(tr("CJK 2:1 alignment · Crisp terminal 0123456789"))
                        .font(Font(previewFont))
                        .foregroundStyle(m.theme.foreground.opacity(0.84))
                        .lineLimit(1)
                    Spacer(minLength:4)
                    Text("\(Int(m.fontSize)) pt · \(String(format:"%.1f×",m.lineHeight))")
                        .font(.system(size:10,weight:.medium).monospacedDigit())
                        .foregroundStyle(m.theme.foreground.opacity(0.65))
                }
            }.padding(.horizontal,11).padding(.vertical,9)
                .frame(maxWidth:.infinity,alignment:.leading)
                .background(m.theme.background,in:RoundedRectangle(cornerRadius:9,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:9,style:.continuous).strokeBorder(chrome.line,lineWidth:1))

            // Curated community fonts
            HStack {
                Text(tr("Recommended fonts")).font(.system(size:11,weight:.semibold)).foregroundStyle(chrome.quiet)
                Spacer()
                Text(tr("Installed first")).font(.system(size:10)).foregroundStyle(chrome.quiet.opacity(0.8))
            }
            ScrollView {
                LazyVGrid(columns:[GridItem(.flexible(),spacing:7),GridItem(.flexible(),spacing:7)],spacing:7) {
                    ForEach(sortedCurated) { preset in
                        let installed=TerminalFont.isInstalled(preset)
                        let selected=isPresetSelected(preset)
                        Button {
                            guard installed else {return}
                            m.fontFamily=preset.id
                        } label:{
                            VStack(alignment:.leading,spacing:2.5) {
                                HStack(spacing:4) {
                                    Text(verbatim:preset.displayName)
                                        .font(.system(size:12,weight:.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength:2)
                                    if selected {
                                        Image(systemName:"checkmark.circle.fill")
                                            .font(.system(size:11))
                                            .foregroundStyle(chrome.brand)
                                    } else if !installed {
                                        Text(tr("Not installed"))
                                            .font(.system(size:9.5))
                                            .foregroundStyle(chrome.quiet.opacity(0.75))
                                    }
                                }
                                Text(preset.localizedTag)
                                    .font(.system(size:10))
                                    .foregroundStyle(chrome.quiet)
                                    .lineLimit(1)
                            }.padding(.horizontal,9).padding(.vertical,6.5)
                                .frame(maxWidth:.infinity,alignment:.leading)
                                .background(selected ? chrome.selection:chrome.card.opacity(installed ? 0.9:0.45),
                                            in:RoundedRectangle(cornerRadius:8,style:.continuous))
                                .overlay(RoundedRectangle(cornerRadius:8,style:.continuous)
                                    .strokeBorder(selected ? chrome.brand:chrome.line,lineWidth:selected ? 1.5:0.75))
                                .opacity(installed ? 1:0.55)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(!installed)
                            .accessibilityLabel(preset.displayName)
                            .accessibilityAddTraits(selected ? .isSelected:[])
                    }
                }.padding(.vertical,1)
            }.frame(height:158)

            // All installed monospace fonts on this Mac
            let resolvedCurrent=TerminalFont.resolveFamilyName(for:m.fontFamily)
            let pickerFamilies: [String] = {
                if let resolvedCurrent, !installedMono.contains(resolvedCurrent) {
                    return ([resolvedCurrent] + installedMono).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                }
                return installedMono
            }()
            HStack(spacing:8) {
                Text(tr("All monospace fonts")).font(.system(size:12))
                Spacer()
                Picker(tr("All monospace fonts"),selection:fontPickerBinding(installed:pickerFamilies)) {
                    Text(tr("SF Mono (System)")).tag(TerminalFont.systemID)
                    if !pickerFamilies.isEmpty { Divider() }
                    ForEach(pickerFamilies,id:\.self) { fam in
                        Text(verbatim:fam).tag(fam)
                    }
                }.labelsHidden().frame(width:215)
            }
            Divider()
            // Size & Line height
            HStack(spacing:8) {
                Text(tr("Size")).font(.system(size:12))
                HStack(spacing:4) {
                    Button {m.zoom(-1)} label:{Image(systemName:"minus").frame(width:22,height:22)}.buttonStyle(.bordered).controlSize(.small).disabled(m.fontSize <= 10)
                    Text("\(Int(m.fontSize)) pt").font(.system(size:12,weight:.medium).monospacedDigit()).frame(minWidth:38)
                    Button {m.zoom(1)} label:{Image(systemName:"plus").frame(width:22,height:22)}.buttonStyle(.bordered).controlSize(.small).disabled(m.fontSize >= 26)
                }
                Spacer()
                Text(tr("Line height")).font(.system(size:12))
                HStack(spacing:4) {
                    ForEach(WindowSurface.lineHeightPresets,id:\.value) { item in
                        let active=abs(m.lineHeight - item.value) < 0.01
                        Button {m.lineHeight=item.value} label:{
                            Text(verbatim:item.label)
                                .font(.system(size:11,weight:active ? .semibold:.regular).monospacedDigit())
                                .padding(.horizontal,6.5).padding(.vertical,3.5)
                                .background(active ? chrome.selection:chrome.ink.opacity(0.05),in:RoundedRectangle(cornerRadius:6))
                                .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(active ? chrome.brand:Color.clear,lineWidth:1))
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Text(tr("Terminal lettering")).font(.system(size:12))
                Spacer()
                Picker(tr("Terminal lettering"),selection:$m.lettering) {
                    ForEach(TerminalLettering.allCases,id:\.self){style in Text(style.localizedName).tag(style)}
                }.labelsHidden().pickerStyle(.segmented).frame(width:208)
            }
        }
    }

    private var glassSection:some View {
        VStack(alignment:.leading,spacing:13) {
            // Miniature live glass & padding preview
            ZStack {
                LinearGradient(
                    colors:m.theme.dark
                        ? [Color(red:0.18,green:0.35,blue:0.62),Color(red:0.46,green:0.24,blue:0.56),Color(red:0.14,green:0.48,blue:0.48)]
                        : [Color(red:0.64,green:0.80,blue:0.96),Color(red:0.90,green:0.78,blue:0.93),Color(red:0.72,green:0.89,blue:0.84)],
                    startPoint:.topLeading,endPoint:.bottomTrailing
                )
                HStack(spacing:0) {
                    Rectangle().fill(chrome.fog.opacity(m.sidebarAlpha)).frame(width:76)
                        .overlay(alignment:.leading) {
                            VStack(alignment:.leading,spacing:5) {
                                RoundedRectangle(cornerRadius:2).fill(chrome.ink.opacity(0.28)).frame(width:44,height:5)
                                RoundedRectangle(cornerRadius:2).fill(chrome.brand.opacity(0.65)).frame(width:52,height:5)
                                RoundedRectangle(cornerRadius:2).fill(chrome.ink.opacity(0.18)).frame(width:38,height:5)
                            }.padding(.leading,10)
                        }
                    Rectangle().fill(chrome.line).frame(width:1)
                    ZStack(alignment:.topLeading) {
                        RoundedRectangle(cornerRadius:6,style:.continuous)
                            .fill(m.theme.background.opacity(m.effectiveTerminalOpacity))
                            .overlay(RoundedRectangle(cornerRadius:6,style:.continuous).strokeBorder(chrome.ink.opacity(m.isTranslucent ? 0.18:0.12),lineWidth:0.75))
                        VStack(alignment:.leading,spacing:3) {
                            Text(verbatim:"$ ssh prod-01 · ZMX").font(.system(size:10.5,design:.monospaced)).foregroundStyle(m.theme.foreground)
                            HStack(spacing:6) {
                                Text(verbatim:"OK")
                                    .font(.system(size:9.5,weight:.semibold,design:.monospaced))
                                    .foregroundStyle(m.theme.foreground)
                                    .padding(.horizontal,4).padding(.vertical,1)
                                    .background(Color(nsColor:TerminalTheme.rgb(m.theme.palette[2])).opacity(m.translucentCells ? m.effectiveTerminalOpacity * 0.45:0.55),in:RoundedRectangle(cornerRadius:3))
                                Text(tr("{0} · {1}%",m.glass.localizedName,opacityPercent))
                                    .font(.system(size:10,design:.monospaced))
                                    .foregroundStyle(m.theme.foreground.opacity(0.75))
                            }
                        }.padding(.horizontal,m.terminalPadding.inset.width * 0.65)
                            .padding(.vertical,m.terminalPadding.inset.height * 0.65)
                    }.padding(6)
                        .background {
                            PreviewCutout(cornerRadius:6,inset:6)
                                .fill(chrome.surface.opacity(m.chromeAlpha),style:FillStyle(eoFill:true))
                        }
                }
            }.frame(height:68).clipShape(RoundedRectangle(cornerRadius:10,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:10,style:.continuous).strokeBorder(chrome.line,lineWidth:1))

            // Glass material
            VStack(alignment:.leading,spacing:6) {
                HStack {
                    Text(tr("Frosted glass")).font(.system(size:12,weight:.medium))
                    Spacer()
                    Text(m.glass.localizedName).font(.system(size:11)).foregroundStyle(chrome.quiet)
                }
                HStack(spacing:6) {
                    ForEach(GlassStyle.allCases) { style in
                        let active=m.glass == style
                        Button {m.glass=style} label:{
                            Text(style.localizedName)
                                .font(.system(size:11.5,weight:active ? .semibold:.regular))
                                .frame(maxWidth:.infinity).padding(.vertical,5)
                                .background(active ? chrome.selection:chrome.ink.opacity(0.05),in:RoundedRectangle(cornerRadius:7))
                                .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(active ? chrome.brand:Color.clear,lineWidth:1))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }

            // Opacity slider + presets
            VStack(alignment:.leading,spacing:7) {
                HStack {
                    Text(tr("Background opacity")).font(.system(size:12,weight:.medium))
                    Spacer()
                    Text("\(opacityPercent)%").font(.system(size:12,weight:.semibold).monospacedDigit()).foregroundStyle(chrome.brand)
                }
                Slider(value:$m.backgroundOpacity,in:WindowSurface.minOpacity...WindowSurface.maxOpacity)
                    .controlSize(.small)
                HStack(spacing:6) {
                    ForEach(WindowSurface.opacityPresets,id:\.value) { item in
                        let active=abs(m.backgroundOpacity - item.value) < 0.015
                        Button {m.backgroundOpacity=item.value} label:{
                            Text(verbatim:item.label)
                                .font(.system(size:11,weight:active ? .semibold:.regular).monospacedDigit())
                                .frame(maxWidth:.infinity).padding(.vertical,4.5)
                                .background(active ? chrome.selection:chrome.ink.opacity(0.05),in:RoundedRectangle(cornerRadius:7))
                                .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(active ? chrome.brand:Color.clear,lineWidth:1))
                        }.buttonStyle(.plain)
                    }
                }
            }

            Divider()
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:2) {
                    Text(tr("Translucent colored backgrounds")).font(.system(size:12))
                    Text(tr("Let TUI panels and status bars share window opacity")).font(.system(size:10.5)).foregroundStyle(chrome.quiet)
                }
                Spacer()
                Toggle(tr("Translucent colored backgrounds"),isOn:$m.translucentCells)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }

            HStack {
                Text(tr("Terminal padding")).font(.system(size:12))
                Spacer()
                Picker(tr("Terminal padding"),selection:$m.terminalPadding) {
                    ForEach(TerminalPadding.allCases) { pad in
                        Text(pad.localizedName).tag(pad)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width:214)
            }

            HStack {
                Spacer()
                Button(tr("Reset to Solid")) {
                    m.glass = .off
                    m.backgroundOpacity = 1.0
                    m.translucentCells = true
                    m.terminalPadding = .standard
                }.buttonStyle(.plain).font(.system(size:11.5)).foregroundStyle(chrome.quiet)
                    .disabled(m.glass == .off && m.backgroundOpacity >= 0.999 && m.translucentCells && m.terminalPadding == .standard)
            }
        }
    }

    private func isPresetSelected(_ preset:CuratedFont)->Bool {
        let resolved=TerminalFont.resolveFamilyName(for:m.fontFamily)
        if preset.id.isEmpty { return resolved == nil }
        guard let resolved else { return false }
        return preset.id == m.fontFamily || preset.candidates.contains(resolved)
    }

    private func fontPickerBinding(installed:[String])->Binding<String> {
        Binding(
            get: {
                if m.fontFamily.isEmpty { return TerminalFont.systemID }
                if installed.contains(m.fontFamily) { return m.fontFamily }
                if let resolved=TerminalFont.resolveFamilyName(for:m.fontFamily),installed.contains(resolved) { return resolved }
                return TerminalFont.systemID
            },
            set: { m.fontFamily = $0 }
        )
    }

    private var ghostty:some View {
        VStack(spacing:10) {
            HStack {
                TextField(tr("Search Ghostty themes"),text:$search).textFieldStyle(.roundedBorder)
                Text(String(files.count)).foregroundStyle(chrome.quiet)
                Button(tr("Import…")){importThemeFile()}
            }
            ScrollView {
                LazyVStack(spacing:1) {
                    let filtered=files.filter{search.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(search)}
                    if filtered.isEmpty {Text(files.isEmpty ? tr("Import a local theme file"):tr("No matching themes")).foregroundStyle(.secondary).padding(.vertical,14)}
                    ForEach(filtered,id:\.self){file in
                        Button{choose(file)}label:{
                            HStack {
                                Text(file.lastPathComponent).lineLimit(1)
                                Spacer()
                                if file.lastPathComponent==m.theme.name && !TerminalTheme.presets.contains(m.theme) {Image(systemName:"checkmark").foregroundStyle(chrome.brand)}
                            }.padding(.horizontal,7).frame(height:27).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func importThemeFile() {
        let panel=NSOpenPanel()
        panel.showsHiddenFiles=true
        let hostWindow=NSApp.mainWindow ?? NSApp.windows.first(where:\.isVisible)
        let handle:(NSApplication.ModalResponse)->Void = { response in
            guard response == .OK,let url=panel.url else {return}
            if let t=TerminalTheme.read(url) {
                m.setTheme(t,file:url)
                problem=""
            } else {
                let message=tr("No valid foreground and background colors. Choose a Ghostty theme.")
                problem=message
                let alert=NSAlert()
                alert.alertStyle = .warning
                alert.messageText=message
                alert.informativeText=url.lastPathComponent
                if let w=hostWindow { alert.beginSheetModal(for:w) }
                else { alert.runModal() }
            }
        }
        if let w=hostWindow { panel.beginSheetModal(for:w,completionHandler:handle) }
        else { panel.begin(completionHandler:handle) }
    }

    private func choose(_ url:URL) {
        if let t=TerminalTheme.read(url) {m.setTheme(t,file:url);problem=""}
        else {problem=tr("No valid foreground and background colors. Choose a Ghostty theme.")}
    }
}

private struct PreviewCutout: Shape {
    let cornerRadius:CGFloat
    let inset:CGFloat
    func path(in rect:CGRect)->Path {
        var path=Path()
        path.addRect(rect)
        let inner=rect.insetBy(dx:inset,dy:inset)
        if inner.width > 0 && inner.height > 0 {
            path.addRoundedRect(in:inner,cornerSize:CGSize(width:cornerRadius,height:cornerRadius),style:.continuous)
        }
        return path
    }
}
