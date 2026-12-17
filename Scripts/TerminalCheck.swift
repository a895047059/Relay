import AppKit
import SwiftTerm
import Foundation
// Connect only to an explicitly supplied host with known authentication.
@main struct TerminalCheck {
    @MainActor static func main() throws {
        let host=CommandLine.arguments[1]
        precondition(Host.safe(host))
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:920,height:532),styleMask:[.borderless],backing:.buffered,defer:false)
        let c=Console(host:Host(id:host,name:"Check",group:"SSH"),item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        win.contentView=c.terminal
        let start=Date()
        func pump(_ until:()->Bool) -> Bool {
            let end=Date().addingTimeInterval(12)
            while Date()<end && !until() {
                RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            }
            return until()
        }
        func contains(_ s:String)->Bool { c.terminal.visibleRowsText(0..<256).joined(separator:"\n").contains(s) }
        defer { c.stop() }
        c.launch()
        guard pump({c.connected || c.ended}),!c.ended else {throw RemoteFailure("connection failed")}
        print("OpenSSH first output ms",Int(Date().timeIntervalSince(start)*1000),"metal",c.terminal.isUsingMetalRenderer)
        let code = #"import os,tty,termios; a=termios.tcgetattr(0);tty.setraw(0);print('\r\n\u8fdc\u7a0b\u5de5\u4f5c\u533a\r\n1 que'+'stion\r\nshift+left to an'+'swer\r\n',flush=True);k=os.read(0,64);termios.tcsetattr(0,termios.TCSANOW,a);print('got='+k.hex(),flush=True)"#
        c.terminal.send(txt:"python3 -c "+SSH.quote(code)+"\r")
        guard pump({c.question && contains("远程工作区")}) else {throw RemoteFailure("question not detected")}
        c.answer()
        guard pump({contains("got=1b5b313b3341")}) else {throw RemoteFailure("question shortcut not received")}
        print("Chinese output, question detection and Alt+Up: pass")
        c.toggleSelect()
        precondition(!c.terminal.allowMouseReporting)
        c.toggleSelect()
        precondition(c.terminal.allowMouseReporting)
        win.setContentSize(NSSize(width:680,height:421))
        c.terminal.send(txt:"printf '\\345\\256\\214\\346\\210\\220\\n'; exit\r")
        guard pump({c.ended && contains("完成")}) else {throw RemoteFailure("resize or shutdown failed")}
        print("mouse toggle, resize, SSH exit: pass")
    }
}
