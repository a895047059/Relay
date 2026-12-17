import Foundation

/// A quiet connection need not have finished a job. Only a known run or process exit can finish.
enum SessionActivity:Equatable {
    case idle, running, unread

    static func runningLine(_ line:String)->Bool {
        let s=line.lowercased()
        return s.contains("esc to interrupt") || s.contains("esc to cancel") ||
            s.contains("esc to stop") || s.contains("ctrl+c to interrupt") ||
            s.contains("按 esc 中断") || s.contains("按 esc 取消")
    }
    static func running(in text:String)->Bool {
        text.split(whereSeparator:\.isNewline).reversed().lazy.filter{!$0.allSatisfy(\.isWhitespace)}.prefix(15).contains { runningLine(String($0)) }
    }
    func finished(viewed:Bool,exited:Bool=false)->Self {
        if viewed {return .idle}
        return exited || self == .running ? .unread:self
    }
    var acknowledged:Self { self == .unread ? .idle:self }
}

extension Console {
    func acknowledge() {
        recordAction()
        if activity == .unread { activity = activity.acknowledged;onChange?() }
    }
    func updateActivity(_ text:String) {
        updateActivity(running:SessionActivity.running(in:text))
    }
    func updateActivity(running:Bool) {
        if running {
            pendingFinish?.cancel()
            pendingFinish=nil
            if activity != .running {
                let wasUnread=activity == .unread
                activity = .running
                if wasUnread {onChange?()}
            }
        } else if activity == .running && pendingFinish == nil {
            // A TUI can erase the status line before the next paint.
            let finish=DispatchWorkItem { [weak self] in
                guard let self,!self.ended,self.pendingFinish != nil else {return}
                self.pendingFinish=nil
                self.finishActivity()
                if self.activity == .unread {self.onChange?()}
            }
            pendingFinish=finish
            DispatchQueue.main.asyncAfter(deadline:.now()+0.85,execute:finish)
        }
    }
    func finishActivity(exited:Bool=false) {
        pendingFinish?.cancel()
        pendingFinish=nil
        let next=activity.finished(viewed:isViewing?() == true,exited:exited)
        if next != activity {activity=next}
    }
}
