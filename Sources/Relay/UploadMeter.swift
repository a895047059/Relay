import SwiftUI
import SwiftTerm

/// Owned by one console. Only the thin overlay observes the per-byte updates.
@MainActor final class UploadMeter:ObservableObject {
    @Published private(set) var percent:Int?
    private var latest=0
    private var generation=0

    func begin() -> UploadReceipt.Observer {
        generation &+= 1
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
                guard let self,self.generation==current,amount>self.latest else {return}
                self.latest=min(99,amount)
                if self.percent != nil {self.percent=self.latest}
            }
        }
    }

    func finish(success:Bool) {
        generation &+= 1
        let current=generation
        guard success,percent != nil else {percent=nil;return}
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

struct UploadOverlay:View {
    @ObservedObject var meter:UploadMeter
    let terminal:RelayTerminal
    var topInset:CGFloat = 12
    @Environment(\.chrome) private var chrome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func anchorY(height:CGFloat,rows:Int,line:Int?,startRow:Int,optimalHeight:CGFloat,topInset:CGFloat = 12)->CGFloat {
        let minY:CGFloat=8
        let maxY=max(minY,height-9)
        guard rows>0,let line else {return minY}
        let cell=optimalHeight/CGFloat(rows)
        let raw=topInset+(CGFloat(startRow+line)+0.5)*cell
        return min(maxY,max(minY,raw))
    }

    @MainActor private func anchor(height:CGFloat)->CGFloat {
        let count=terminal.terminalDimensions.rows
        guard count>0 else {return 8}
        let start=max(0,count-18)
        let lines=terminal.visibleRowsText(start..<count)
        let inset=terminal.superview.map { max(0,$0.bounds.height-terminal.frame.maxY) } ?? topInset
        return Self.anchorY(height:height,rows:count,line:PromptBorder.line(in:lines),
                            startRow:start,optimalHeight:terminal.getOptimalFrameSize().height,topInset:inset)
    }

    var body:some View {
        if let value=meter.percent {
            // Follow a growing multi-line prompt, including during terminal zoom.
            TimelineView(.periodic(from:.now,by:0.25)) { _ in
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
                    .offset(y:anchor(height:frame.size.height)-7)
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(tr("Upload progress"))
            .accessibilityValue("\(value)%")
        }
    }
}
