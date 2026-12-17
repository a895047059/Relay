import SwiftUI

struct ThemePicker:View {
    @EnvironmentObject var m:Workspace
    @State private var show=false
    var body:some View {
        Tool("paintpalette","窗口与终端主题 · "+m.theme.name){show.toggle()}
            .popover(isPresented:$show,arrowEdge:.bottom) {
                ThemeBrowser().environmentObject(m)
                    .preferredColorScheme(m.theme.dark ? .dark:.light)
            }
    }
}

struct ThemeBrowser:View {
    @EnvironmentObject var m:Workspace
    @State private var files=[URL]()
    @State private var search=""
    @State private var problem=""
    @State private var library=false
    private var chrome:WorkspaceColors {m.chrome}
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("窗口与终端").font(.headline)
                Spacer()
                Text(m.theme.name).foregroundStyle(chrome.quiet).lineLimit(1)
            }
            Picker("主题来源",selection:$library) {
                Text("精选").tag(false)
                Text("Ghostty").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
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
                                    Text(t.name).font(.system(size:12,weight:.medium)).lineLimit(1).minimumScaleFactor(0.9)
                                }.padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:54,alignment:.leading)
                                    .foregroundStyle(t.foreground)
                                    .background(t.background,in:RoundedRectangle(cornerRadius:9))
                                    .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(selected ? chrome.brand:chrome.line,lineWidth:selected ? 2:1))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(t.name).accessibilityAddTraits(selected ? .isSelected:[])
                        }
                    }
                }
            }.frame(height:240)
            Divider()
            HStack {
                Text("终端字形")
                Spacer()
                Picker("终端字形",selection:$m.lettering) {
                    ForEach(TerminalLettering.allCases,id:\.self){style in Text(style.rawValue).tag(style)}
                }.labelsHidden().pickerStyle(.segmented).frame(width:208)
            }
            HStack {
                Toggle("增强文字对比度",isOn:$m.contrast).toggleStyle(.switch).controlSize(.small)
                Spacer()
                Text("Aa  0O  1l  终端").font(Font(NSFont.monospacedSystemFont(ofSize:14,weight:m.lettering.weight)))
                    .foregroundStyle(m.theme.foreground).padding(.vertical,4).padding(.horizontal,8)
                    .background(m.theme.background,in:RoundedRectangle(cornerRadius:5))
            }
            if !problem.isEmpty {Text(problem).font(.caption).foregroundStyle(.red)}
        }.padding(16).frame(width:432).foregroundStyle(chrome.ink).background(chrome.surface)
        .task(id:library) {
            guard library,files.isEmpty else {return}
            files=await Task.detached(priority:.utility){ TerminalTheme.ghostty() }.value
        }
    }

    private var ghostty:some View {
        VStack(spacing:10) {
            HStack {
                TextField("搜索 Ghostty 主题",text:$search).textFieldStyle(.roundedBorder)
                Text(String(files.count)).foregroundStyle(chrome.quiet)
                Button("导入…"){let p=NSOpenPanel();p.showsHiddenFiles=true;if p.runModal() == .OK,let url=p.url {choose(url)} }
            }
            ScrollView {
                LazyVStack(spacing:1) {
                    let filtered=files.filter{search.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(search)}
                    if filtered.isEmpty {Text(files.isEmpty ? "可导入本机主题文件":"没有匹配的主题").foregroundStyle(.secondary).padding(.vertical,14)}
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

    private func choose(_ url:URL) {
        if let t=TerminalTheme.read(url) {m.setTheme(t,file:url);problem=""}
        else {problem="未找到可用的前景色和背景色，请选择 Ghostty 主题。"}
    }
}
