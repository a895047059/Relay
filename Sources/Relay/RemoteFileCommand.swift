import Foundation

struct FileQuery: Encodable {
    let kind, name, instance, cwd, path, action, filter, after: String
    var known=""
    let hint:String
    init(_ session: RemoteSession, cwd: String = "", path: String = ".", action: String = "browse",
         filter: String = "", after: String = "") {
        hint=RemotePreview.kind(path)?.rawValue ?? ""
        kind=session.kind.rawValue; name=session.name; instance=session.instance
        self.cwd=cwd; self.path=path; self.action=action; self.filter=filter; self.after=after
    }

    func command() throws -> String {
        guard path.utf8.count <= 8192, cwd.utf8.count <= 8192, filter.utf8.count <= 1024,
              !path.contains("\0") else { throw RemoteFailure(tr("Path or search query too long.")) }
        let input=try JSONEncoder().encode(self).base64EncodedString()
        return SSH.environment + "exec python3 -I -c " + SSH.quote(Self.reader) + " " + input
    }

    // No shell interpolation, remote installation, temporary archive or recursive directory scan on open.
    static let reader = #"""
import base64,sys,os,stat,json,subprocess,heapq,urllib.parse,shutil
q=json.loads(base64.b64decode(sys.argv[1]))
out=sys.stdout.buffer
home=os.path.expanduser('~')
def header(**data):
    out.write(json.dumps(data,ensure_ascii=True,separators=(',',':')).encode()+b'\n')
    out.flush()
def run(*args):
    return subprocess.check_output(args,timeout=4,stderr=subprocess.DEVNULL).decode('utf8').rstrip('\n')
def current():
    instance=q['instance']
    try:
        if q['kind']=='tmux':
            spec='#{pid}-#{session_created}-#{session_id}\t#{pane_current_path}'
            key,path=run('tmux','display-message','-p','-t','='+q['name']+':',spec).split('\t',1)
            if not instance or instance==key:
                return path
        if q['kind']=='ZMX':
            for line in run('zmx','list').splitlines():
                d=dict(field.split('=',1) for field in line.lstrip().split('\t') if '=' in field)
                if d.get('name')!=q['name'] or (instance and instance!=d['pid']+'-'+d['created']):
                    continue
                pid=str(int(d['pid']))
                try:
                    if sys.platform=='darwin':
                        return next(x[1:] for x in run('/usr/sbin/lsof','-a','-p',pid,'-d','cwd','-Fn').splitlines() if x.startswith('n/'))
                    return os.readlink('/proc/'+pid+'/cwd')
                except Exception:
                    return urllib.parse.unquote(urllib.parse.urlsplit(d.get('cwd','')).path)
    except Exception:
        pass
    return q['cwd']

def listing(path,fallback):
    def entries():
        with os.scandir(path) as it:
            for item in it:
                n=item.name
                if query and query not in n.casefold(): continue
                try:
                    typ='folder' if item.is_dir(follow_symlinks=False) else ('file' if item.is_file(follow_symlinks=False) else 'other')
                    n.encode('utf8')
                except (OSError,UnicodeError): continue
                key=(typ!='folder',n.casefold(),n)
                if not after or key>after:
                    yield key,typ
    query=q['filter'].casefold()
    after=tuple(json.loads(q['after'])) if q['after'] else None
    page=heapq.nsmallest(201,entries())
    rows=[]
    for key,typ in page[:200]:
        n=key[2]
        try:
            s=os.lstat(os.path.join(path,n))
            rows.append(dict(name=n,kind=typ,size=s.st_size,modified=int(s.st_mtime)))
        except OSError: pass
    header(path=path,entries=rows,fallback=fallback,after=json.dumps(page[199][0]) if len(page)>200 else '')

def opened(path):
    fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    f=os.fdopen(fd,'rb')
    if not stat.S_ISREG(os.fstat(fd).st_mode):
        raise ValueError()
    return f

def archive(path):
    import zipfile
    if path=='/': raise ValueError()
    def fail(e): raise e
    header(zip=True)
    with zipfile.ZipFile(out,'w',allowZip64=True) as z:
        for root,dirs,files in os.walk(path,onerror=fail,followlinks=False):
            if stat.S_ISLNK(os.lstat(root).st_mode): raise ValueError()
            rel=os.path.relpath(root,os.path.dirname(path))
            if '\\' in rel: raise ValueError()
            z.writestr(rel+'/',b'')
            for n in files:
                full=os.path.join(root,n)
                if not stat.S_ISREG(os.lstat(full).st_mode): continue
                if '\\' in n: raise ValueError()
                with opened(full) as f:
                    info=zipfile.ZipInfo.from_file(full,os.path.join(rel,n))
                    with z.open(info,'w',force_zip64=info.file_size>=2**31-1) as dst:
                        shutil.copyfileobj(f,dst,262144)
                    if f.tell()!=os.fstat(f.fileno()).st_size: raise ValueError()

def main():
    p=q['path']
    fallback=False
    if p=='~' or p.startswith('~/'): p=os.path.expanduser(p)
    if not os.path.isabs(p):
        base=current()
        if not base or not os.path.isabs(base) or not os.path.isdir(base):
            if p!='.': return header(error='cwd')
            base=home; fallback=True
        p=os.path.join(base,p)
    path=os.path.normpath(p)
    mode=os.lstat(path).st_mode
    if stat.S_ISDIR(mode):
        if q['action']=='download': archive(os.path.realpath(path))
        else: listing(os.path.realpath(path),fallback)
    elif stat.S_ISREG(mode) and q['action']!='browse':
        if q['action']=='inspect':return header(file=path)
        with opened(path) as f:
            info=os.fstat(f.fileno())
            size=info.st_size
            if q['action']=='preview' or (q['action']=='download' and q.get('known')):
                import hashlib
                def version(s):
                    return hashlib.sha256(os.fsencode(path)+str((s.st_dev,s.st_ino,s.st_size,s.st_mtime_ns,s.st_ctime_ns)).encode()).hexdigest()
                token=version(info)
                if token==q.get('known'): return header(reuse=token)
                if q['action']=='download':
                    header(size=size)
                    return shutil.copyfileobj(f,out,262144)
                if size>33554432 or (q.get('hint')=='text' and size>2097152): return header(file=path)
                if not q.get('hint'):
                    head=f.read(4096)
                    start=head.lstrip(b'\xef\xbb\xbf \t\r\n').lower()
                    if not (start.startswith((b'<!doctype html',b'<html',b'<head',b'<body',b'<meta ',b'<title>',b'<svg',b'%pdf-',b'gif8',b'bm',b'\x89png',b'\xff\xd8\xff',b'ii*',b'mm\x00*')) or
                            (start.startswith(b'<!--') and b'<html' in start) or
                            (start.startswith(b'<?xml') and b'<svg' in start) or head[8:12]==b'WEBP' or head[4:8]==b'ftyp'):
                        return header(file=path)
                    f.seek(0)
                header(size=size,version=token)
                shutil.copyfileobj(f,out,262144)
                if version(os.fstat(f.fileno()))!=token: raise ValueError()
            else:
                header(size=size)
                shutil.copyfileobj(f,out,262144)
    else: header(error='unsupported')
try: main()
except FileNotFoundError: header(error='missing');sys.exit(1)
except PermissionError: header(error='denied');sys.exit(1)
except Exception: header(error='failed');sys.exit(1)
"""#
}
