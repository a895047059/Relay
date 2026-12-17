import Foundation
import AppKit

@main struct LoginCheck {
    @MainActor static func main() throws {
        if let id=ProcessInfo.processInfo.environment["RELAY_ASK_ID"] { LoginStore.askPass(id) }
        let test=CommandLine.arguments[1]
        let port=CommandLine.arguments[2]
        let dir=URL(fileURLWithPath:test)
        func run(_ h:Host) throws {
            let p=Process()
            var env=ProcessInfo.processInfo.environment
            LoginStore.configure(h,environment:&env,interactive:false)
            p.environment=env
            p.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
            p.arguments=["-F","/dev/null","-o","UserKnownHostsFile="+test+"/known","-o","GlobalKnownHostsFile=/dev/null"]+h.batchOptions+SSH.options+h.arguments+["true"]
            p.standardInput=FileHandle.nullDevice
            let pipe=Pipe()
            p.standardOutput=pipe
            try p.run()
            let result=pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus==0,String(decoding:result,as:UTF8.self)=="verified" else { throw RemoteFailure("fixture authentication failed") }
        }
        let secret=try String(contentsOf:dir.appendingPathComponent("token"),encoding:.utf8)
        var h=Host(id:UUID().uuidString,name:"隔离验证",group:"本地",address:"127.0.0.1",user:"relay-fixture",port:port,custom:true)
        h.login = .password
        let saved=try h.finalized(from:nil,password:secret,removePassword:false)
        defer {try? LoginStore.erase(saved.secretID)}
        let encoded=try JSONEncoder().encode(saved)
        precondition(!String(decoding:encoded,as:UTF8.self).contains(secret))
        var env=[String:String]()
        LoginStore.configure(saved,environment:&env,interactive:false)
        precondition(!env.values.contains(secret) && !saved.arguments.contains(secret))
        try run(saved)
        print("Keychain login and OpenSSH helper OK")
        var key=saved
        key.login = .key;key.identity=test+"/id"
        let final=try key.finalized(from:saved,password:"",removePassword:false)
        precondition(final.secretID==nil && LoginStore.password(saved.secretID!)==nil)
        try run(final)
        print("Private key login and old secret removal OK")
    }
}
