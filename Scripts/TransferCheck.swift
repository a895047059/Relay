import AppKit
import SwiftTerm
import CryptoKit

// Use private pasteboards, a fresh ordinary SSH PTY and generated fixture files only.
@main struct TransferCheck {
    @MainActor static func main() throws {
        let alias=CommandLine.arguments[1]
        precondition(Host.safe(alias))
        let host=Host(id:alias,name:"Check",group:"SSH")
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:1050,height:550),styleMask:[.borderless],backing:.buffered,defer:false)
        let c=Console(host:host,item:RemoteSession(kind:.plain,name:"SSH"),create:false)
        win.contentView=c.terminal
        defer {c.stop()}
        func pump(_ test:()->Bool) throws {
            let until=Date().addingTimeInterval(20)
            while Date()<until && !test() {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
            guard test() else {throw RemoteFailure("Condition timed out")}
        }
        func contains(_ text:String)->Bool {c.terminal.visibleRowsText(0..<256).joined(separator:"\n").contains(text)}
        func waitFor<T>(_ operation:@escaping () async throws -> T)throws -> T {
            var result:Result<T,Error>?
            Task { @MainActor in
                do {result = .success(try await operation())} catch {result = .failure(error)}
            }
            try pump {result != nil}
            return try result!.get()
        }
        func sha(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
        func check(_ paths:[String],_ expected:[Data],inner:String="") throws {
            guard let first=paths.first,paths.count==expected.count else {throw RemoteFailure("Path count")}
            let parent=URL(fileURLWithPath:first).deletingLastPathComponent()
            let name=parent.lastPathComponent
            guard name.hasPrefix("relay-"),UUID(uuidString:String(name.dropFirst(6))) != nil,
                  parent.path.hasSuffix("/.local/share/relay/uploads/"+name),
                  paths.allSatisfy({$0.hasPrefix(parent.path+"/")}) else {throw RemoteFailure("Unexpected batch")}
            let code = #"""
            import os,sys,hashlib,pathlib,shutil
            root=pathlib.Path.home()/'.local/share/relay/uploads'/sys.argv[1]
            assert root.is_dir() and not root.is_symlink()
            try:
                assert (root.stat().st_mode & 0o077)==0
                for arg in sys.argv[2:]:
                    p=pathlib.Path(arg)
                    assert root in p.parents
                    print(hashlib.sha256(p.read_bytes()).hexdigest())
            finally:
                shutil.rmtree(root)
            print('cleaned',not root.exists())
            """#
            let args=([name]+paths.map{$0+inner}).map(SSH.quote).joined(separator:" ")
            let out=try waitFor {try await SSH.perform(host,command:"python3 -c "+SSH.quote(code)+" "+args)}
            precondition(out.contains((expected.map(sha)+["cleaned True"]).joined(separator:"\n")))
        }

        let fm=FileManager.default
        let dir=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:dir)}
        let payload=[Data("第一份".utf8),Data([0,1,2,0xff])]
        let urls=["中文 文稿.txt","中文_文稿.txt"].map{dir.appendingPathComponent($0)}
        for (url,data) in zip(urls,payload) {try data.write(to:url)}
        let board=NSPasteboard.withUniqueName()
        defer {board.releaseGlobally()}
        c.launch()
        try pump {c.connected || c.ended}
        precondition(!c.ended)
        let capture = #"""
        import os,tty,termios,hashlib,select
        a=termios.tcgetattr(0)
        try:
            tty.setraw(0)
            os.write(1,b'\x1b[?2004h\r\nREADY'+b'_TO_TEST\r\n')
            buf=b''
            while not buf.endswith(b'\x04') and select.select([0],[],[],30)[0]:
                buf+=os.read(0,4096)
            print('\r\nDIGEST'+':'+hashlib.sha256(buf).hexdigest(),flush=True)
        finally:
            termios.tcsetattr(0,termios.TCSANOW,a)
        """#
        c.terminal.send(txt:"python3 -c "+SSH.quote(capture)+"\r")
        try pump {contains("READY_TO_TEST") && c.terminal.terminalInputStateSnapshot()?.bracketedPasteMode == true}
        precondition(c.perform(.newline))
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2,pixelsHigh:2,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:8,bitsPerPixel:32)!
        for x in 0...1 {for y in 0...1 {bitmap.setColor(.blue,atX:x,y:y)}}
        let png=bitmap.representation(using:.png,properties:[:])!
        let converted=try TransferBatch.pngData(bitmap.tiffRepresentation!,alreadyPNG:false)
        precondition(NSBitmapImageRep(data:converted)?.pixelsWide==2)
        board.clearContents()
        board.setData(png,forType:.png)
        precondition(c.pasteAttachment(board,preferImage:false))
        c.inputRevision &+= 1
        try pump {!c.sending}
        guard let image=c.pendingPaths else {throw RemoteFailure("Image missing: "+c.info)}
        try check(image.split(separator:" ").map(String.init),[png])
        c.insertPaths()
        print("PNG clipboard bytes, TIFF conversion, deferred insertion, private directory and cleanup passed")
        board.clearContents()
        precondition(board.writeObjects(urls as [NSURL]))
        precondition(c.pasteAttachment(board,preferImage:false))
        try pump {!c.sending}
        guard let files=c.pendingPaths else {throw RemoteFailure("Files missing: "+c.info)}
        try check(files.split(separator:" ").map(String.init),payload)
        c.insertPaths()
        print("Two Finder files with Chinese and conflicting names passed SHA-256 and cleanup")
        c.terminal.send(txt:"\u{4}")
        let received=["\n",image,files].map{"\u{1b}[200~"+$0+"\u{1b}[201~"}.joined()+"\u{4}"
        let digest=sha(Data(received.utf8))
        try pump {contains("DIGEST:"+digest)}
        print("PTY bytes matched Shift+Enter and two paths batches exactly, no Return")
        let folder=try waitFor {try await TransferBatch.upload(.files([dir]),to:host,allowFolders:true)}
        try check(folder,[payload[0]],inner:"/"+urls[0].lastPathComponent)
        print("Confirmed directory archive, nested name and cleanup passed")
        c.terminal.send(txt:"exit\r")
        try pump {c.ended}
    }
}
