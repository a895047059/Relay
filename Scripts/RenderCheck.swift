import SwiftTerm
import Foundation
final class Sink:TerminalDelegate {
    func send(source:Terminal,data:ArraySlice<UInt8>) {}
}
@main struct RenderCheck {
    static func main() throws {
        // Only accepts a PTY trace generated with the isolated 97 x 35 fixture.
        let bytes=Array(try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
        let sink=Sink()
        for compatible in [false,true] {
            var options=TerminalOptions(cols:97,rows:35,regionalIndicatorWidth:.narrow)
            options.legacyTrigramWidth=compatible
            for length in [bytes.count,1,17] {
                let term=Terminal(delegate:sink,options:options)
                for offset in stride(from:0,to:bytes.count,by:length) {
                    term.feed(buffer:bytes[offset..<min(bytes.count,offset+length)])
                }
                let rows=(0..<35).map {term.getLine(row:$0)!.translateToString(trimRight:true,skipNullCellsFollowingWide:true)}
                let cursor=term.getCursorLocation()
                let first=rows[0].contains("TOP")
                let input=rows[25].contains("Ask Codex")
                let last=rows[34].contains("关窗保活")
                print("compat",compatible,"chunk",length,"top",first,"prompt",input,"last",last,"cursor",cursor)
                if compatible {
                    precondition(first && input && last && cursor.y==25 && cursor.x==2)
                    precondition(rows.filter{$0.contains("Ask Codex")}.count==1)
                    precondition(rows.filter{$0.contains("for shortcuts")}.count==1)
                }
            }
        }
    }
}
