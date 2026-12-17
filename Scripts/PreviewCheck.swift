import Foundation
import AppKit
@main struct PreviewCheck {
    static func main() async throws {
        let alias=CommandLine.arguments[1]
        guard Host.safe(alias) else {exit(1)}
        let h=Host(id:alias,name:"Check",group:"Check")
        let temp="relay-check-"+UUID().uuidString.lowercased().prefix(8)
        let create="tmux new-session -d -s \(temp) -x 100 -y 29 'printf \"下载 23%%\\n\"; read ignored; printf \"下载 75%%\\n\"; read ignored'"
        _=try await SSH.perform(h,command:create)
        let target="="+temp+":"
        let snapshot="tmux display-message -p -t \(target) '#{session_attached} #{pane_width} #{pane_height} #{pane_pid}'"
        let cleanup="tmux kill-session -t ="+temp
        do {
            let inventory=try await SSH.inspect(h)
            guard let fixture=inventory.entries.first(where:{$0.name==temp}) else {throw RemoteFailure("Missing test fixture")}
            let before=try await SSH.perform(h,command:snapshot)
            let stream=PreviewConnection(FeedKey(host:h,items:[fixture],revision:1))
            try stream.start()
            let a=try await stream.frame()
            guard a[fixture.id]?.percent==23 else {throw RemoteFailure("First preview did not show progress")}
            _=try await SSH.perform(h,command:"tmux send-keys -t "+target+" Enter")
            let b=try await stream.frame()
            stream.stop()
            guard b[fixture.id]?.percent==75 else {throw RemoteFailure("Second preview did not change")}
            let after=try await SSH.perform(h,command:snapshot)
            guard before==after && after.hasPrefix("0 100 29 ") else {throw RemoteFailure("Preview changed session")}
            print("Two real frames 23% → 75%, zero attached clients, unchanged 100x29 and PID")
        } catch {
            _=try? await SSH.perform(h,command:cleanup)
            throw error
        }
        _=try await SSH.perform(h,command:cleanup)
    }
}
