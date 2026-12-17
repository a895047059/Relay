import SwiftUI

struct RunningBars:View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var active
    private let heights:[[CGFloat]]=[[5,12,7],[10,6,12],[7,10,4],[12,5,9]]
    private func bars(_ phase:Int)->some View {
        HStack(alignment:.center,spacing:2) {
            ForEach(0..<3,id:\.self) { i in
                Capsule().frame(width:2.5,height:12).scaleEffect(x:1,y:heights[phase][i]/12)
            }
        }.frame(width:14,height:14)
    }
    var body:some View {
        Group {
            if reduceMotion || active == .inactive { bars(0) }
            else {
                PhaseAnimator(0..<heights.count) { phase in
                    bars(phase)
                } animation: { _ in .easeInOut(duration:0.32) }
            }
        }.accessibilityElement(children:.ignore)
    }
}

enum SessionIdle {
    static func label(_ elapsed:TimeInterval)->String {
        let minutes=Int(max(0,elapsed)/60)
        if minutes==0 {return "刚刚操作"}
        let hours=minutes/60
        if hours>=24 {return "未操作 \(hours/24) 天"}
        if hours>0 {return "未操作 \(hours) 小时"+(minutes%60==0 ? "":" \(minutes%60) 分")}
        return "未操作 \(minutes) 分钟"
    }
}
