import Foundation
import Darwin
import Observation

struct ScreenPreview:Equatable {
    var lines:[String]
    var sessionTitle:String?
    var hasMetadata=false
    static func decode(_ raw:String,tmux:Bool)->ScreenPreview {
        // The metadata trailer shares the capture's base64 envelope, outside terminal content.
        guard tmux,raw.hasSuffix("\n"),let start=raw.dropLast().lastIndex(of:"\n") else {return ScreenPreview(raw)}
        let fields=raw[raw.index(after:start)...].dropLast().split(separator:"\t",maxSplits:2,omittingEmptySubsequences:false)
        guard fields.count==3,fields[0]=="RELAY_INFO" else {return ScreenPreview(raw)}
        var preview=ScreenPreview(String(raw[..<start]))
        preview.hasMetadata=true
        preview.sessionTitle=RemoteSession.taskName(String(fields[2]),program:String(fields[1]))
        return preview
    }
    var status:String?
    var percent:Int?
    var time:String?
    private static let ansi = try! NSRegularExpression(pattern:"\u{1B}(?:\\[[0-?]*[ -/]*[@-~]|\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\))")
    private static let progress = try! NSRegularExpression(pattern:#"(?<![.\d-])(100|[1-9]?\d)%(?!\w)"#)
    private static let elapsed = try! NSRegularExpression(pattern:#"\b(?:\d+h\s*)?(?:\d+m\s*)?\d+s\b"#)
    static func match(_ re:NSRegularExpression,_ text:String)->String? {
        guard let m=re.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),let r=Range(m.range,in:text) else {return nil}
        return String(text[r])
    }
    init(_ raw:String) {
        let plain=Self.ansi.stringByReplacingMatches(in:raw,range:NSRange(raw.startIndex...,in:raw),withTemplate:"")
        let all=plain.split(whereSeparator:\.isNewline).map { String($0.prefix(520)).trimmingCharacters(in:.whitespacesAndNewlines) }.filter{!$0.isEmpty}
        let tail=all.suffix(15)
        let lower=tail.joined(separator:" ").lowercased()
        let work=tail.last(where:SessionActivity.runningLine)
        if lower.contains("to answer") || lower.contains("enter submit") || lower.contains("waiting for approval") {
            status="待回复"
        } else if let work {
            status=work.lowercased().contains("waiting for") ? "等待中":"运行中"
            time=Self.match(Self.elapsed,work)
        }
        for line in all.suffix(6).reversed() {
            let l=line.lowercased()
            if l.contains("context") || l.contains("% left") {continue}
            guard ["progress","download","upload","进度","下载","上传","完成","█","[==","[##","%|"].contains(where:l.contains)
                    || l.first?.isNumber==true && l.hasSuffix("%") else {continue}
            if let token=Self.match(Self.progress,l) { percent=Int(token.dropLast());break }
        }
        let useful=all.filter{ line in
            !line.hasPrefix("› Ask Codex") && !line.contains("for shortcuts") &&
            !line.hasPrefix("shift+← to answer") && !line.hasPrefix("GPT-") &&
            !line.allSatisfy({ "─━–_═- ".contains($0) })
        }
        lines=Array(useful.suffix(8))
    }
}

struct FeedKey:Hashable {
    let host:Host
    let items:[RemoteSession]
    let revision:Int

    // Only changes to the capture targets require a fresh SSH process.
    init(host:Host,items:[RemoteSession],revision:Int) {
        self.host=host
        self.items=items.map { RemoteSession(kind:$0.kind,name:$0.name,instance:$0.instance) }
        self.revision=revision
    }
}

struct PreviewDecoder {
    private var previous=[String:(Data,ScreenPreview)]()
    mutating func decode(_ data:Data,for id:String)->ScreenPreview {
        if let (bytes,preview)=previous[id],bytes==data {return preview}
        let result=ScreenPreview.decode(String(decoding:data,as:UTF8.self),tmux:id.hasPrefix("tmux:"))
        previous[id]=(data,result)
        return result
    }
}

// Only one outstanding frame per server. The remote process blocks on stdin between frames.
final class PreviewConnection: @unchecked Sendable {
    private final class Watch: @unchecked Sendable {
        let lock=NSLock()
        let task=Process()
        var started=false
        var stopped=false
        var exited=false
        var childPid:pid_t=0
    }
    private let watch=Watch()
    private let input=Pipe()
    private let output=Pipe()
    private let wake=Pipe()
    private let keys:[String]
    private let reader=DispatchQueue(label:"Relay.preview.read",qos:.utility)
    private var decoder=PreviewDecoder() // Accessed only on reader, bounded by one page.
    var isRunning:Bool { watch.lock.withLock { watch.started && !watch.exited && watch.task.isRunning } }

    convenience init(_ key:FeedKey) {
        var env=ProcessInfo.processInfo.environment
        LoginStore.configure(key.host,environment:&env,interactive:false)
        self.init(
            executable:"/usr/bin/ssh",
            arguments:key.host.batchOptions+SSH.options+key.host.arguments+[Self.script(key.items)],
            environment:env,
            keys:key.items.map(\.id)
        )
    }

    init(executable:String,arguments:[String],environment:[String:String]?=nil,keys:[String]) {
        self.keys=keys
        watch.task.executableURL=URL(fileURLWithPath:executable)
        watch.task.arguments=arguments
        if let environment {watch.task.environment=environment}
        watch.task.standardInput=input
        watch.task.standardOutput=output
        watch.task.standardError=FileHandle.nullDevice
        _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
    }

    deinit { stop() }

    static func script(_ entries:[RemoteSession]) -> String {
        var rows=[String]()
        for (i,entry) in entries.enumerated() where RemoteSession.validName(entry.name) && entry.kind != .plain {
            let target=SSH.quote("="+entry.name+":")
            let source=entry.kind == .tmux
              ? "tmux capture-pane -p -t \(target) \\; display-message -p -t \(target) "+SSH.quote("RELAY_INFO\t#{pane_current_command}\t"+SSH.paneTitle)
              : "zmx history --screen "+SSH.quote(entry.name)
            rows.append("printf 'RELAY_\(i):'; \(source) 2>/dev/null | tail -c 24576 | base64 | tr -d '\\r\\n'; printf '\\n'")
        }
        return SSH.environment+"while IFS= read -r tick; do\n"+rows.joined(separator:"\n")+"\nprintf 'RELAY_END\\n' || exit; done"
    }
    func start() throws {
        watch.lock.lock();defer{watch.lock.unlock()}
        guard !watch.stopped,!watch.started else {throw CancellationError()}
        let w=watch
        watch.task.terminationHandler={ _ in
            w.lock.withLock { w.exited=true }
        }
        try watch.task.run()
        watch.started=true
        watch.childPid=watch.task.processIdentifier
    }
    func stop() {
        let w=watch
        let escalatePid:pid_t? = w.lock.withLock {
            guard !w.stopped else {return nil}
            w.stopped=true
            try? input.fileHandleForWriting.close()
            try? wake.fileHandleForWriting.close()
            guard w.started,!w.exited,w.task.isRunning else {return nil}
            let pid=w.childPid
            w.task.terminate()
            return pid > 1 ? pid : nil
        }
        if let pid=escalatePid {
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+0.5) {
                w.lock.withLock {
                    if !w.exited && w.task.isRunning && w.task.processIdentifier == pid {
                        _ = Darwin.kill(pid,SIGKILL)
                    }
                }
            }
        }
    }
    func frame(timeoutSeconds:Double=18) async throws -> [String:ScreenPreview] {
        try await withCheckedThrowingContinuation { continuation in
            reader.async { [self] in
                do {
                    try watch.lock.withLock {
                        guard !watch.stopped else { throw CancellationError() }
                        try input.fileHandleForWriting.write(contentsOf:Data("read\n".utf8))
                    }
                    var bytes=Data()
                    let marker=Data("RELAY_END\n".utf8)
                    let outFd=output.fileHandleForReading.fileDescriptor
                    let wakeFd=wake.fileHandleForReading.fileDescriptor
                    let deadline=ContinuousClock.now + .milliseconds(Int64(max(0.05,timeoutSeconds)*1000))
                    var buffer=[UInt8](repeating:0,count:16384)
                    while true {
                        let remaining=deadline - ContinuousClock.now
                        let remainingMs=Int64(remaining.components.seconds)*1000 + Int64(remaining.components.attoseconds/1_000_000_000_000_000)
                        if remainingMs<=0 {
                            stop()
                            throw RemoteFailure(tr("Preview connection closed"))
                        }
                        var fds=[
                            pollfd(fd:outFd,events:Int16(POLLIN),revents:0),
                            pollfd(fd:wakeFd,events:Int16(POLLIN),revents:0),
                        ]
                        let ready=Darwin.poll(&fds,2,Int32(min(Int64(Int32.max),max(1,remainingMs))))
                        if ready<0 {
                            if errno == EINTR {continue}
                            throw RemoteFailure(tr("Preview connection closed"))
                        }
                        if ready==0 {
                            stop()
                            throw RemoteFailure(tr("Preview connection closed"))
                        }
                        if fds[1].revents != 0 {
                            throw CancellationError()
                        }
                        if fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL) != 0 {
                            let count=Darwin.read(outFd,&buffer,buffer.count)
                            if count<0 {
                                if errno == EINTR {continue}
                                throw RemoteFailure(tr("Preview connection closed"))
                            }
                            if count==0 { throw RemoteFailure(tr("Preview connection closed")) }
                            guard bytes.count+count<=4_200_000 else { throw RemoteFailure(tr("Preview connection closed")) }
                            bytes.append(contentsOf:buffer[..<count])
                            if bytes.suffix(marker.count).elementsEqual(marker) { break }
                        }
                    }
                    var dict=[String:ScreenPreview]()
                    for row in String(decoding:bytes,as:UTF8.self).split(separator:"\n") where row.hasPrefix("RELAY_") {
                        let halves=row.dropFirst(6).split(separator:":",maxSplits:1,omittingEmptySubsequences:false)
                        guard halves.count==2,let i=Int(halves[0]),keys.indices.contains(i),
                              let data=Data(base64Encoded:String(halves[1])) else {continue}
                        dict[keys[i]]=decoder.decode(data,for:keys[i])
                    }
                    continuation.resume(returning:dict)
                } catch {continuation.resume(throwing:error)}
            }
        }
    }
}

@MainActor @Observable final class PreviewSlot {
    let instance:String
    private(set) var value:ScreenPreview?
    @ObservationIgnored private var skippedBlank=false
    init(instance:String) { self.instance=instance }

    func accept(_ incoming:ScreenPreview?) {
        // A terminal may be captured between clearing the screen and repainting it.
        let next=incoming ?? ScreenPreview("")
        if next.lines.isEmpty,next.status==nil,next.percent==nil,
           let value,!value.lines.isEmpty,!skippedBlank {
            skippedBlank=true
            return
        }
        skippedBlank=false
        if value != next {value=next}
    }
}

@MainActor @Observable final class PreviewFeed {
    private var host:Host?
    private var slots=[String:PreviewSlot]()
    private(set) var offline=false
    private(set) var updated:Date?
    @ObservationIgnored private var generation=UUID()
    @ObservationIgnored private var activeConnection:PreviewConnection?

    func slot(_ entry:RemoteSession,on host:Host)->PreviewSlot? {
        guard self.host==host,let slot=slots[entry.id],slot.instance==entry.instance else {return nil}
        return slot
    }

    func prepare(_ key:FeedKey) {
        var next=[String:PreviewSlot]()
        for entry in key.items {
            next[entry.id]=slot(entry,on:key.host) ?? PreviewSlot(instance:entry.instance)
        }
        if host != key.host || next.count != slots.count || next.contains(where:{slots[$0.key] !== $0.value}) {
            let hostChanged = host != key.host
            host=key.host
            slots=next
            if (hostChanged || next.isEmpty),updated != nil {updated=nil}
        }
        if offline {offline=false}
    }

    func receive(_ data:[String:ScreenPreview],at date:Date) {
        for (id,slot) in slots {slot.accept(data[id])}
        updated=date
    }

    func stop() {
        generation=UUID()
        activeConnection?.stop()
        activeConnection=nil
    }

    func run(_ key:FeedKey) async {
        guard !Task.isCancelled else {return}
        let current=UUID();generation=current
        activeConnection?.stop();activeConnection=nil
        prepare(key)
        guard !key.items.isEmpty else {return}
        let connection=PreviewConnection(key)
        activeConnection=connection
        defer {
            connection.stop()
            if activeConnection === connection { activeConnection=nil }
        }
        do {
            try await withTaskCancellationHandler(operation:{
                try await Task.detached(priority:.utility){try connection.start()}.value
                while !Task.isCancelled {
                    let data=try await connection.frame()
                    guard !Task.isCancelled,generation==current else {return}
                    receive(data,at:Date())
                    try await Task.sleep(for:.milliseconds(1600))
                }
            },onCancel:{connection.stop()})
        } catch {
            if !Task.isCancelled && generation==current {offline=true}
        }
    }
}
