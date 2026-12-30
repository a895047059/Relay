import SwiftUI
import SwiftTerm

/// Owned by one console. Only the thin overlay observes the per-byte updates.
@MainActor final class UploadMeter:ObservableObject {
    @Published private(set) var percent:Int?
    private(set) var sessionID=0
    private var latest=0
    private var generation=0

    func begin() -> UploadReceipt.Observer {
        generation &+= 1
        sessionID &+= 1
        let current=generation
        latest=0
        percent=nil
        // A very fast paste should not flash a progress indicator.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18) { [weak self] in
            guard let self,generation==current else {return}
            percent=latest
        }
        return { [weak self] amount in
            Task { @MainActor [weak self] in
                let clamped=min(99,amount)
                guard let self,self.generation==current,clamped>self.latest else {return}
                self.latest=clamped
                if self.percent != nil,self.percent != clamped {self.percent=clamped}
            }
        }
    }

    func finish(success:Bool) {
        generation &+= 1
        let current=generation
        guard success,percent != nil else {
            if percent != nil {percent=nil}
            return
        }
        percent=100
        DispatchQueue.main.asyncAfter(deadline:.now()+0.38) { [weak self] in
            guard let self,generation==current else {return}
            percent=nil
        }
    }
}

enum PromptBorder {
    // Prefer a real rule enclosing the prompt. A terminal can also be showing
    // a shell, a full-screen editor or scrollback, with no input box at all.
    static func line(in lines:[String]) -> Int? {
        func rule(_ text:String)->Bool {
            let core=text.trimmingCharacters(in:.whitespaces)
            return core.count>=12 && core.allSatisfy {"─━╌═-╭╮╰╯┌┐└┘".contains($0)}
        }
        for row in lines.indices.reversed() where row>0 {
            let prompt=lines[row].trimmingCharacters(in:.whitespaces)
            guard let mark=prompt.first,">❯›»".contains(mark),
                  rule(lines[row-1]),lines.dropFirst(row+1).contains(where:rule) else {continue}
            return row-1
        }
        return nil
    }
}

/// Latches the upload progress anchor once per upload so transient TUI redraws
/// never bounce the progress bar back to the top edge of the terminal.
struct UploadAnchorState:Equatable {
    private(set) var lockedY:CGFloat?
    private(set) var bottomOffset:CGFloat?
    private(set) var sampledHeight:CGFloat=0
    private(set) var sampledTopInset:CGFloat=0
    private(set) var sampledRows:Int=0
    private(set) var sampledOptimalHeight:CGFloat=0

    mutating func reset() {
        lockedY=nil
        bottomOffset=nil
        sampledHeight=0
        sampledTopInset=0
        sampledRows=0
        sampledOptimalHeight=0
    }

    mutating func resolve(height:CGFloat,rows:Int,line:Int?,startRow:Int,optimalHeight:CGFloat,topInset:CGFloat = 12)->CGFloat {
        let minY:CGFloat=8
        guard height>24 else {return minY}
        let maxY=max(minY,height-9)
        let geometryChanged=abs(height-sampledHeight)>0.5
            || abs(topInset-sampledTopInset)>0.5
            || rows != sampledRows
            || abs(optimalHeight-sampledOptimalHeight)>0.5

        if rows>0,let line {
            let candidate=UploadOverlay.anchorY(height:height,rows:rows,line:line,startRow:startRow,
                                                optimalHeight:optimalHeight,topInset:topInset)
            if let existing=lockedY {
                if geometryChanged {
                    lockedY=candidate
                    bottomOffset=height-candidate
                    sampledHeight=height
                    sampledTopInset=topInset
                    sampledRows=rows
                    sampledOptimalHeight=optimalHeight
                    return candidate
                }
                return min(maxY,max(minY,existing))
            }
            lockedY=candidate
            bottomOffset=height-candidate
            sampledHeight=height
            sampledTopInset=topInset
            sampledRows=rows
            sampledOptimalHeight=optimalHeight
            return candidate
        }

        if let offset=bottomOffset {
            let preserved=min(maxY,max(minY,height-offset))
            lockedY=preserved
            return preserved
        }
        if let existing=lockedY {
            return min(maxY,max(minY,existing))
        }
        return minY
    }
}

struct UploadOverlay:View {
    struct TypographyKey:Equatable {
        var fontSize:Double=14
        var lineHeight:Double=1.0
        var fontFamily:String=""
    }
    @ObservedObject var meter:UploadMeter
    let terminal:RelayTerminal
    var topInset:CGFloat = 12
    var typography:TypographyKey = TypographyKey()
    @Environment(\.chrome) private var chrome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchorState=UploadAnchorState()
    @State private var resolvedY:CGFloat=8
    @State private var anchored=false
    @State private var lastSessionID:Int = -1
    @State private var lastHeight:CGFloat=0
    @State private var lastTopInset:CGFloat = -1
    @State private var lastTypography=TypographyKey()

    static func anchorY(height:CGFloat,rows:Int,line:Int?,startRow:Int,optimalHeight:CGFloat,topInset:CGFloat = 12)->CGFloat {
        let minY:CGFloat=8
        let maxY=max(minY,height-9)
        guard rows>0,let line else {return minY}
        let cell=optimalHeight/CGFloat(rows)
        let raw=topInset+(CGFloat(startRow+line)+0.5)*cell
        return min(maxY,max(minY,raw))
    }

    @MainActor private func sampleAnchorIfNeeded(height:CGFloat,force:Bool=false) {
        guard height>24 else {return}
        let sessionChanged=lastSessionID != meter.sessionID
        let geometryChanged=abs(height-lastHeight)>0.5
            || abs(topInset-lastTopInset)>0.5
            || typography != lastTypography
        guard force || !anchored || sessionChanged || geometryChanged else {return}
        if sessionChanged { anchorState.reset() }
        lastSessionID=meter.sessionID
        lastHeight=height
        lastTopInset=topInset
        lastTypography=typography
        let count=terminal.terminalDimensions.rows
        let start=max(0,count-18)
        let lines=count>0 ? terminal.visibleRowsText(start..<count) : []
        resolvedY=anchorState.resolve(height:height,rows:count,line:PromptBorder.line(in:lines),
                                      startRow:start,optimalHeight:terminal.getOptimalFrameSize().height,topInset:topInset)
        anchored=true
    }

    var body:some View {
        Group {
            if let value=meter.percent {
                GeometryReader { frame in
                    HStack(spacing:0) {
                        GeometryReader { track in
                            Capsule().fill(chrome.brand.opacity(0.23))
                                .overlay(alignment:.leading) {
                                    Capsule().fill(chrome.brand.opacity(0.92))
                                        .frame(width:track.size.width*CGFloat(value)/100)
                                        .animation(reduceMotion ? nil:.linear(duration:0.14),value:value)
                                }
                        }.frame(height:2)
                        Text(verbatim:"\(value)%")
                            .font(.system(size:10,weight:.semibold).monospacedDigit())
                            .foregroundStyle(chrome.brand)
                            .frame(width:38,height:14)
                            .background(chrome.surface,in:Capsule())
                    }
                    .frame(height:14)
                    .padding(.horizontal,14)
                    .offset(y:resolvedY-7)
                    .opacity(anchored ? 1:0)
                    .animation(nil,value:resolvedY)
                    .animation(nil,value:anchored)
                    .onAppear { sampleAnchorIfNeeded(height:frame.size.height,force:true) }
                    .onChange(of:frame.size.height) { _,nextHeight in sampleAnchorIfNeeded(height:nextHeight) }
                    .onChange(of:topInset) { _,_ in sampleAnchorIfNeeded(height:frame.size.height) }
                    .onChange(of:typography) { _,_ in
                        let currentHeight=frame.size.height
                        sampleAnchorIfNeeded(height:currentHeight)
                        DispatchQueue.main.async {
                            guard meter.percent != nil else {return}
                            sampleAnchorIfNeeded(height:currentHeight,force:true)
                        }
                    }
                    .onChange(of:meter.sessionID) { _,_ in sampleAnchorIfNeeded(height:frame.size.height,force:true) }
                }
                .allowsHitTesting(false)
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(tr("Upload progress"))
                .accessibilityValue("\(value)%")
            }
        }
        .onChange(of:meter.percent == nil) { _,hidden in
            if hidden {
                anchorState.reset()
                anchored=false
                lastSessionID = -1
                lastHeight=0
                lastTopInset = -1
                lastTypography=TypographyKey()
            }
        }
    }
}
