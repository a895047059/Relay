import SwiftUI

struct CardGrid:View {
    @Environment(\.chrome) private var chrome
    @EnvironmentObject var m:Workspace
    let host:Host
    let entries:[RemoteSession]
    private var feed:PreviewFeed {m.previewFeed}
    @AppStorage("cardLive") private var live=true
    @State private var visible=true
    @State private var page=0
    var pages:Int {max(1,(entries.count+11)/12)}
    var shown:[RemoteSession] {Array(entries.dropFirst(min(page,pages-1)*12).prefix(12))}
    var body:some View {
        let key=visible && m.active==nil ? FeedKey(host:host,items:live ? shown:[],revision:m.revision):nil
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing:7) {
                PreviewClock(feed:feed,live:live,reconnect:{m.revision+=1})
                Spacer()
                if pages>1 {
                    Tool("chevron.left","上一页"){page=max(0,page-1)}.disabled(page==0)
                    Text("\(min(page+1,pages)) / \(pages)")
                    Tool("chevron.right","下一页"){page=min(page+1,pages-1)}.disabled(page+1>=pages)
                }
                Button {live.toggle()} label:{
                    Label(live ? "隐藏预览":"显示预览",systemImage:live ? "eye.slash":"eye")
                }.buttonStyle(.plain)
            }.font(.system(size:12)).foregroundStyle(chrome.quiet).frame(height:29)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:312,maximum:690),spacing:16)],spacing:16) {
                ForEach(shown) { entry in
                    let opened=m.consoles.contains{$0.host.sameDestination(as:host) && $0.item.id==entry.id && !$0.ended}
                    SessionCard(base:m.presented(entry,on:host),slot:live ? feed.slot(entry,on:host):nil,
                                theme:m.theme,opened:opened,hidden:!live,offline:feed.offline) {m.open(host,$0)}
                        .modifier(SessionOptions(target:.init(host:host,entry:entry),card:true))
                }
            }
        }
        .task(id:key){if let key {await feed.run(key)}}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didMiniaturizeNotification)) {_ in visible=false}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didDeminiaturizeNotification)) {_ in visible=true}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didHideNotification)) {_ in visible=false}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didUnhideNotification)) {_ in visible=true}
    }
}

// Reading the timestamp here keeps the polling heartbeat out of the grid.
private struct PreviewClock:View {
    @Environment(\.chrome) private var chrome
    let feed:PreviewFeed
    let live:Bool
    let reconnect:()->Void
    var body:some View {
        HStack(spacing:7) {
            Circle().fill(live && !feed.offline && feed.updated != nil ? chrome.jade:chrome.quiet.opacity(0.45))
                .frame(width:6,height:6)
            if !live {Text("预览已隐藏")}
            else if feed.offline {
                Text("预览已断开").foregroundStyle(.orange)
                Button("重新连接",action:reconnect)
            } else if let date=feed.updated {
                Text("实时预览")
                Text(date,format:.dateTime.hour().minute().second()).monospacedDigit()
            } else {Text("正在读取终端…")}
        }.lineLimit(1)
    }
}

private struct SessionCard:View {
    @Environment(\.chrome) private var chrome
    let base:RemoteSession
    let slot:PreviewSlot?
    let theme:TerminalTheme
    let opened:Bool
    let hidden:Bool
    let offline:Bool
    let action:(RemoteSession)->Void
    @State private var hovered=false
    private func presented(_ preview:ScreenPreview?)->RemoteSession {
        var result=base
        if let preview,preview.hasMetadata {result.taskTitle=preview.sessionTitle}
        return result
    }
    var body:some View {
        let preview=slot?.value
        let entry=presented(preview)
        Button {action(entry)} label:{
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:8) {
                    Image(systemName:"terminal").font(.system(size:14,weight:.medium)).foregroundStyle(chrome.quiet)
                    Text(verbatim:entry.displayName).font(.system(size:14,weight:.semibold)).lineLimit(2)
                        .multilineTextAlignment(.leading).help(entry.displayName)
                        .frame(maxWidth:.infinity,alignment:.leading)
                    if !hidden {
                        let activity=offline ? nil:preview?.status
                        Text(activity ?? "").font(.system(size:12,weight:.medium)).lineLimit(1)
                            .foregroundStyle(activity=="待回复" ? Color.orange:chrome.jade).frame(width:40)
                    }
                    Image(systemName:"arrow.up.left.and.arrow.down.right").font(.system(size:12)).foregroundStyle(hovered ? chrome.brand:chrome.quiet)
                }.padding(.leading,15).padding(.trailing,46).frame(height:52)
                if !hidden {
                    ZStack(alignment:.topLeading) {
                        theme.background
                        if let preview,!preview.lines.isEmpty {
                            PreviewText(lines:preview.lines).equatable()
                                .padding(.horizontal,12).padding(.vertical,10).foregroundStyle(theme.foreground)
                        } else {
                            Text(offline ? "预览不可用":preview==nil ? "正在获取输出…":"暂无输出")
                                .font(.callout).foregroundStyle(theme.foreground.opacity(0.75)).padding(13)
                        }
                    }.frame(maxWidth:.infinity).frame(height:174).clipped()
                        .clipShape(RoundedRectangle(cornerRadius:8)).padding(.horizontal,8)
                }
                HStack(spacing:6) {
                    Text(entry.detail).lineLimit(1)
                    Spacer(minLength:2)
                    if !offline,let progress=preview?.percent {
                        ProgressView(value:Double(progress),total:100).progressViewStyle(.linear).frame(width:74)
                        Text("\(progress)%").monospacedDigit()
                    } else if !offline,let elapsed=preview?.time {
                        Image(systemName:"clock")
                        Text(elapsed).monospacedDigit()
                    } else if opened {Text("本机已打开")}
                    else {Text(entry.connected ? "已有连接":"已分离")}
                }.font(.system(size:12)).monospacedDigit().lineLimit(1).foregroundStyle(chrome.quiet).padding(.horizontal,15).frame(height:37)
            }.frame(minWidth:0,maxWidth:.infinity).contentShape(Rectangle())
                .background(chrome.card,in:RoundedRectangle(cornerRadius:14))
                .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(hovered ? chrome.brand.opacity(0.6):chrome.line))
        }.buttonStyle(.plain).onHover {hovered=$0}
            .accessibilityLabel("打开 \(entry.displayName)，\(entry.detail)，\(preview?.status ?? entry.program)")
    }
}

// A CJK glyph or a spinner on one line must not move the following lines.
private struct PreviewText:View,Equatable {
    let lines:[String]
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            ForEach(lines.indices,id:\.self) { i in
                Text(verbatim:lines[i]).lineLimit(1).truncationMode(.tail)
                    .frame(minWidth:0,maxWidth:.infinity,alignment:.leading)
                    .frame(height:19)
            }
        }.font(.system(size:12,design:.monospaced))
    }
}
