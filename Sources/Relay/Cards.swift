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
    static func clampedPage(_ page:Int,pages:Int)->Int {
        max(0,min(page,max(1,pages)-1))
    }
    static func stepPage(_ page:Int,delta:Int,pages:Int)->Int {
        clampedPage(clampedPage(page,pages:pages)+delta,pages:pages)
    }
    var pages:Int {max(1,(entries.count+11)/12)}
    var shown:[RemoteSession] {Array(entries.dropFirst(Self.clampedPage(page,pages:pages)*12).prefix(12))}
    var body:some View {
        let current=Self.clampedPage(page,pages:pages)
        let key=visible && m.active==nil ? FeedKey(host:host,items:live ? shown:[],revision:m.revision):nil
        VStack(alignment:.leading,spacing:13) {
            HStack(spacing:7) {
                PreviewClock(feed:feed,live:live,reconnect:{m.revision+=1})
                Spacer()
                if pages>1 {
                    Tool("chevron.left",tr("Previous Page")){page=Self.stepPage(page,delta:-1,pages:pages)}.disabled(current==0)
                    Text("\(current+1) / \(pages)").monospacedDigit()
                    Tool("chevron.right",tr("Next Page")){page=Self.stepPage(page,delta:1,pages:pages)}.disabled(current+1>=pages)
                }
                Button {live.toggle()} label:{
                    Label(live ? tr("Hide Preview"):tr("Show Preview"),systemImage:live ? "eye.slash":"eye")
                }.buttonStyle(.plain)
            }.font(.system(size:12)).foregroundStyle(chrome.quiet).frame(height:29)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:312,maximum:690),spacing:16)],spacing:16) {
                ForEach(shown) { entry in
                    let openConsole=m.consoles.last{$0.host.sameDestination(as:host) && $0.item.id==entry.id}
                    SessionCardHost(base:entry,openConsole:openConsole,slot:live ? feed.slot(entry,on:host):nil,
                                    theme:m.theme,hidden:!live,offline:feed.offline) {m.open(host,$0)}
                        .modifier(SessionOptions(target:.init(host:host,entry:entry),card:true))
                }
            }.transaction { $0.animation = nil }
        }
        .task(id:key){if let key {await feed.run(key)}}
        .onChange(of:pages) { _,next in
            let clamped=Self.clampedPage(page,pages:next)
            if page != clamped {page=clamped}
        }
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didMiniaturizeNotification)) {_ in visible=false}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didDeminiaturizeNotification)) {_ in visible=true}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didHideNotification)) {_ in visible=false}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didUnhideNotification)) {_ in visible=true}
    }
}

private struct SessionCardHost:View {
    let base:RemoteSession
    let openConsole:Console?
    let slot:PreviewSlot?
    let theme:TerminalTheme
    let hidden:Bool
    let offline:Bool
    let action:(RemoteSession)->Void
    var body:some View {
        if let openConsole {
            ObservedSessionCard(base:base,console:openConsole,slot:slot,theme:theme,hidden:hidden,offline:offline,action:action)
        } else {
            SessionCard(base:base,slot:slot,theme:theme,opened:false,hidden:hidden,offline:offline,action:action)
        }
    }
}

private struct ObservedSessionCard:View {
    let base:RemoteSession
    @ObservedObject var console:Console
    let slot:PreviewSlot?
    let theme:TerminalTheme
    let hidden:Bool
    let offline:Bool
    let action:(RemoteSession)->Void
    var body:some View {
        let opened = !console.ended
        let presented:RemoteSession = {
            guard opened,let title=RemoteSession.taskName(console.title) else {return base}
            var view=base;view.taskTitle=title;return view
        }()
        SessionCard(base:presented,slot:slot,theme:theme,opened:opened,hidden:hidden,offline:offline,action:action)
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
            if !live {Text(tr("Preview hidden"))}
            else if feed.offline {
                Text(tr("Preview disconnected")).foregroundStyle(.orange)
                Button(tr("Reconnect"),action:reconnect)
            } else if let date=feed.updated {
                Text(tr("Live Preview"))
                Text(date,format:.dateTime.hour().minute().second()).monospacedDigit()
            } else {Text(tr("Reading terminal…"))}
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
                        let activity=offline ? nil:preview?.localizedStatus
                        Text(activity ?? "").font(.system(size:12,weight:.medium)).lineLimit(1)
                            .foregroundStyle(preview?.status=="待回复" ? Color.orange:chrome.jade).minimumScaleFactor(0.75)
                            .frame(width:72,alignment:.trailing)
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
                            Text(offline ? tr("Preview unavailable"):preview==nil ? tr("Getting output…"):tr("No output yet"))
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
                        Text("\(progress)%").monospacedDigit().frame(minWidth:32,alignment:.trailing)
                    } else if !offline,let elapsed=preview?.time {
                        Image(systemName:"clock")
                        Text(elapsed).monospacedDigit()
                    } else if opened {Text(tr("Open here"))}
                    else {Text(entry.connected ? tr("Attached"):tr("Detached"))}
                }.font(.system(size:12)).monospacedDigit().lineLimit(1).foregroundStyle(chrome.quiet).padding(.horizontal,15).frame(height:37)
            }.frame(minWidth:0,maxWidth:.infinity).frame(height:hidden ? 89:263).contentShape(Rectangle())
                .background(chrome.card,in:RoundedRectangle(cornerRadius:14))
                .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(hovered ? chrome.brand.opacity(0.6):chrome.line))
                .transaction { $0.animation = nil }
        }.buttonStyle(.plain).onHover {hovered=$0}
            .accessibilityLabel(tr("Open {0}, {1}, {2}", entry.displayName, entry.detail, preview?.localizedStatus ?? entry.program))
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
