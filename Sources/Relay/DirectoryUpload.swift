import Foundation
import Darwin

/// Streams a bounded manifest and ordinary files to a private directory on the
/// destination filesystem. A complete tree is published with a no-replace rename.
final class DirectoryUpload: @unchecked Sendable {
    struct Item:Encodable {
        let path:String
        let size:Int64
        let source:URL
        enum CodingKeys:String,CodingKey {case path,size}
    }
    struct Batch {
        static let maxBytes:Int64 = 10*1024*1024*1024
        var items=[Item]()
        var total:Int64=0
        mutating func append(_ url:URL,as path:String,check:()->Bool) throws {
            guard check() else {throw CancellationError()}
            guard items.count<50000,path.utf8.count<8192 else {throw RemoteFailure(tr("Too many items or paths too long. Upload in smaller batches."))}
            var s=stat()
            guard lstat(url.path,&s)==0 else {throw RemoteFailure(tr("Could not read “{0}”.", url.lastPathComponent))}
            switch s.st_mode & S_IFMT {
            case S_IFDIR:
                items.append(Item(path:path,size:-1,source:url))
                for child in try FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:nil) {
                    try append(child,as:path+"/"+child.lastPathComponent,check:check)
                }
            case S_IFREG:
                guard s.st_size>=0,Self.maxBytes-total>=s.st_size else {throw RemoteFailure(tr("File too large."))}
                total+=s.st_size
                items.append(Item(path:path,size:s.st_size,source:url))
            default:throw RemoteFailure(tr("This folder contains links or special files. Select regular files instead."))
            }
        }
        static func build(_ urls:[URL],check:()->Bool) throws -> Batch {
            var batch=Batch()
            let home=NSHomeDirectory()
            let blocked:Set<String>=["/","/Users","/System","/Library","/Applications",home,home+"/.ssh",home+"/.gnupg"]
            guard (1...100).contains(urls.count) else {throw RemoteFailure(tr("Select 1 to 100 items at a time."))}
            var names=Set<String>()
            for url in urls {
                guard url.isFileURL,!blocked.contains(url.resolvingSymlinksInPath().standardizedFileURL.path),
                      names.insert(url.lastPathComponent).inserted else {throw RemoteFailure(tr("Upload items with identical names separately. Avoid system folders and the home folder."))}
                try batch.append(url,as:url.lastPathComponent,check:check)
            }
            return batch
        }
    }

    private let lock=NSLock(), process=Process()
    private var cancelled=false
    private var last=ProcessInfo.processInfo.systemUptime
    func cancel() {
        lock.withLock {
            cancelled=true
            if process.isRunning {process.terminate()}
        }
    }
    private func active()->Bool {lock.withLock{!cancelled}}
    func upload(_ files:[URL],to folder:String,host:Host,progress:@escaping @Sendable (Int64,Int64)->Void) async throws -> [String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { reply in
                DispatchQueue.global(qos:.utility).async {
                    reply.resume(with:Result {try self.send(files,folder,host,progress)})
                }
            }
        } onCancel:{self.cancel()}
    }

    private func send(_ files:[URL],_ folder:String,_ host:Host,_ progress:(Int64,Int64)->Void) throws -> [String] {
        guard folder.hasPrefix("/"),folder.utf8.count<8192 else {throw RemoteFailure(tr("Open a remote folder first."))}
        let batch=try Batch.build(files,check:active)
        let input=Pipe(),output=Pipe(),writer=input.fileHandleForWriting
        let failure=RemoteFailure(tr("Upload interrupted. Check the destination, available space and write permissions."))
        process.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
        let command=SSH.environment+"exec python3 -I -c "+SSH.quote(Self.receiver)+" "+Data(folder.utf8).base64EncodedString()
        process.arguments=host.batchOptions+SSH.options+host.arguments+[command]
        var env=ProcessInfo.processInfo.environment
        LoginStore.configure(host,environment:&env,interactive:false)
        process.environment=env
        process.standardInput=input;process.standardOutput=output;process.standardError=FileHandle.nullDevice
        _=fcntl(writer.fileDescriptor,F_SETNOSIGPIPE,1)
        try lock.withLock {
            if cancelled {throw CancellationError()}
            last=ProcessInfo.processInfo.systemUptime
            try process.run()
        }
        let timer=DispatchSource.makeTimerSource(queue:.global(qos:.utility))
        timer.schedule(deadline:.now()+45,repeating:10)
        timer.setEventHandler { [weak self] in
            guard let self else {return}
            if self.lock.withLock({ProcessInfo.processInfo.systemUptime-self.last>45}) {self.cancel()}
        }
        timer.resume()
        defer {
            timer.cancel();try? writer.close()
            if process.isRunning {process.terminate()}
        }
        var sent:Int64=0, next=0.0
        func write(_ data:Data)throws {
            guard active() else {throw CancellationError()}
            try writer.write(contentsOf:data)
            let now=ProcessInfo.processInfo.systemUptime
            lock.withLock {last=now}
            if now>=next {next=now+0.12;progress(sent,batch.total)}
        }
        for item in batch.items {
            try write(JSONEncoder().encode(item)+Data([10]))
            if item.size<0 {continue}
            let fd=open(item.source.path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK)
            guard fd>=0 else {throw failure}
            let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            defer {try? file.close()}
            var s=stat()
            guard fstat(fd,&s)==0,s.st_mode & S_IFMT == S_IFREG,s.st_size==item.size else {throw failure}
            var remaining=item.size
            while remaining>0 {
                guard let bytes=try file.read(upToCount:Int(min(remaining,262144))),!bytes.isEmpty else {throw failure}
                try write(bytes)
                remaining-=Int64(bytes.count);sent+=Int64(bytes.count)
            }
            var after=stat()
            guard fstat(fd,&after)==0,after.st_size==s.st_size,after.st_mtimespec.tv_sec==s.st_mtimespec.tv_sec,
                  after.st_mtimespec.tv_nsec==s.st_mtimespec.tv_nsec else {throw RemoteFailure(tr("File changed during transfer. Upload again."))}
        }
        try write(Data("null\n".utf8))
        try writer.close()
        lock.withLock {last=ProcessInfo.processInfo.systemUptime}
        var response=Data()
        while let data=try output.fileHandleForReading.read(upToCount:65536),!data.isEmpty {
            lock.withLock {last=ProcessInfo.processInfo.systemUptime}
            response.append(data)
            guard response.count<524288 else {throw failure}
        }
        process.waitUntilExit()
        guard process.terminationStatus==0,let names=try? JSONDecoder().decode([String].self,from:response),names.count==files.count else {throw failure}
        return names
    }

    static let receiver = #"""
import os,sys,base64,tempfile,json,ctypes,errno
dest=os.fsdecode(base64.b64decode(sys.argv[1]))
os.chdir(dest)
os.umask(0o077)
stream=sys.stdin.buffer
MAX_BYTES=10*1024*1024*1024
MAX_ITEMS=50000
lib=ctypes.CDLL(None,use_errno=True)
_renamex=getattr(lib,'renamex_np',None) if sys.platform=='darwin' else None
if _renamex is not None:
    _renamex.argtypes=[ctypes.c_char_p,ctypes.c_char_p,ctypes.c_uint]
    _renamex.restype=ctypes.c_int
_renameat2=getattr(lib,'renameat2',None) if sys.platform.startswith('linux') else None
if _renameat2 is not None:
    _renameat2.argtypes=[ctypes.c_int,ctypes.c_char_p,ctypes.c_int,ctypes.c_char_p,ctypes.c_uint]
    _renameat2.restype=ctypes.c_int
def _fallback_exclusive(src,name,is_dir):
    if not is_dir:
        try:
            os.link(src,name)
        except FileExistsError:
            return False
        except OSError as e:
            if e.errno not in (errno.EPERM,errno.EXDEV,errno.EOPNOTSUPP,errno.ENOSYS,errno.EINVAL):
                raise
        else:
            os.unlink(src)
            return True
    try:
        os.lstat(name)
        return False
    except FileNotFoundError:
        pass
    os.rename(src,name)
    return True
def exclusive(src,name,is_dir):
    if _renamex is not None:
        rc=_renamex(os.fsencode(src),os.fsencode(name),4)
        if rc==0:return True
        err=ctypes.get_errno()
        if err==errno.EEXIST:return False
        if err not in (errno.ENOSYS,errno.EINVAL,errno.EOPNOTSUPP):
            raise OSError(err,'rename')
    elif _renameat2 is not None:
        rc=_renameat2(-100,os.fsencode(src),-100,os.fsencode(name),1)
        if rc==0:return True
        err=ctypes.get_errno()
        if err==errno.EEXIST:return False
        if err not in (errno.ENOSYS,errno.EINVAL,errno.EOPNOTSUPP):
            raise OSError(err,'rename')
    return _fallback_exclusive(src,name,is_dir)
with tempfile.TemporaryDirectory(prefix='.relay-',dir='.') as stage:
    top=[]
    count=0
    received=0
    while True:
        row=json.loads(stream.readline(65536))
        if row is None: break
        count+=1
        if count>MAX_ITEMS: raise ValueError()
        path,size=row['path'],row['size']
        if any(c in ('','.','..') for c in path.split('/')): raise ValueError()
        if size<-1: raise ValueError()
        if '/' not in path:top.append((path,size==-1))
        target=os.path.join(stage,path)
        if size==-1:
            os.mkdir(target)
            continue
        if size>MAX_BYTES-received: raise ValueError()
        with open(target,'xb') as f:
            while size:
                block=stream.read(min(262144,size))
                if not block:raise EOFError()
                f.write(block)
                size-=len(block)
                received+=len(block)
    result=[]
    published=[]
    try:
        for name,is_dir in top:
            base,ext=(name,'') if is_dir else os.path.splitext(name)
            for index in range(1,10001):
                candidate=name if index==1 else base+' ('+str(index)+')'+ext
                if exclusive(os.path.join(stage,name),candidate,is_dir):
                    result.append(candidate)
                    published.append((os.path.join(stage,name),candidate))
                    break
            else:raise FileExistsError()
    except Exception:
        for orig,cand in reversed(published):
            try: os.rename(cand,orig)
            except OSError: pass
        raise
    print(json.dumps(result))
"""#
}
