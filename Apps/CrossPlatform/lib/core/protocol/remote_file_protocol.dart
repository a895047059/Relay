import 'dart:convert';

import 'package:path/path.dart' as p;

import '../models/remote_file.dart';
import '../models/session.dart';
import 'ssh_commands.dart';

/// 100% parity implementation of macOS Relay 1.8.7 `RemoteFileCommand.swift` & `RemoteFileTransfer.swift`
/// safety rules.
class FileQuery {
  FileQuery({
    required RemoteSession session,
    this.cwd = '',
    this.path = '.',
    this.action = 'browse',
    this.filter = '',
    this.after = '',
    this.known = '',
  })  : kind = session.kind.rawValue,
        name = session.name,
        instance = session.instance,
        hint = PreviewKind.fromPath(path)?.rawValue ?? '';

  final String kind;
  final String name;
  final String instance;
  final String cwd;
  final String path;
  final String action;
  final String filter;
  final String after;
  final String known;
  final String hint;

  static const int maxZipBytes = 1024 * 1024 * 1024 + 64 * 1024 * 1024;

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'name': name,
        'instance': instance,
        'cwd': cwd,
        'path': path,
        'action': action,
        'filter': filter,
        'after': after,
        'known': known,
        'hint': hint,
      };

  String buildCommand() {
    if (utf8.encode(path).length > 8192 ||
        utf8.encode(cwd).length > 8192 ||
        utf8.encode(filter).length > 1024 ||
        path.contains('\x00')) {
      throw const RemoteFailure('Path or search query too long.');
    }
    final payload = base64Encode(utf8.encode(jsonEncode(toJson())));
    return '${SSHCommands.environment}exec python3 -I -c ${SSHCommands.shellQuote(readerScript)} $payload';
  }

  /// Validates a filename for safe local saving: matches macOS Relay 1.8.7 `RemoteFileTransfer.safeName(_:)`,
  /// blocking empty, >240 UTF-8 bytes, `.`/`..`, `/`, `:`, control chars, and BiDi override/isolate characters.
  static bool safeName(String name) {
    if (name.isEmpty ||
        utf8.encode(name).length > 240 ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains(':')) {
      return false;
    }
    for (final v in name.runes) {
      if ((v >= 0x00 && v <= 0x1F) || (v >= 0x7F && v <= 0x9F)) {
        return false;
      }
      if ((v >= 0x202A && v <= 0x202E) ||
          (v >= 0x2066 && v <= 0x2069) ||
          v == 0x200E ||
          v == 0x200F ||
          v == 0x061C) {
        return false;
      }
    }
    return true;
  }

  static String resolvedDownloadName({
    String? headerName,
    required String queryPath,
    required bool isZip,
  }) {
    final base = (headerName != null && headerName.isNotEmpty)
        ? headerName
        : p.posix.basename(queryPath);
    return base + (isZip ? '.zip' : '');
  }

  /// Verbatim Python 3 streaming protocol from macOS Relay 1.8.7 `RemoteFileCommand.swift`.
  static const String readerScript = r'''
import base64,sys,os,stat,json,subprocess,heapq,urllib.parse,shutil
q=json.loads(base64.b64decode(sys.argv[1]))
out=sys.stdout.buffer
home=os.path.expanduser('~')
MAX_ZIP_BYTES=1024*1024*1024
MAX_ZIP_FILES=50000
MAX_ZIP_DEPTH=64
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
                pid_raw=d.get('pid','')
                created_raw=d.get('created','')
                if d.get('name')!=q['name'] or not pid_raw.isdigit() or (instance and instance!=pid_raw+'-'+created_raw):
                    continue
                pid=str(int(pid_raw))
                try:
                    if sys.platform=='darwin':
                        return next(x[1:] for x in run('/usr/sbin/lsof','-a','-p',pid,'-d','cwd','-Fn').splitlines() if x.startswith('n/'))
                    return os.readlink('/proc/'+pid+'/cwd')
                except Exception:
                    return urllib.parse.unquote(urllib.parse.urlsplit(d.get('cwd','')).path)
    except Exception:
        pass
    return q['cwd']

def utf8_ok(s):
    try:
        s.encode('utf8')
        return True
    except UnicodeError:
        return False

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
        f.close()
        raise ValueError()
    return f

def safe_component(name,used):
    clean=name.replace('\\','_')
    if clean in ('','.','..'): clean='_'
    if clean not in used:
        used.add(clean)
        return clean
    base,ext=os.path.splitext(clean)
    for i in range(2,100000):
        cand=base+' ('+str(i)+')'+ext
        if cand not in used:
            used.add(cand)
            return cand
    raise ValueError()

def archive(path):
    import zipfile,time
    if path=='/': raise ValueError()
    base_name=os.path.basename(path)
    if not base_name or not utf8_ok(base_name): raise ValueError()
    safe_root=base_name.replace('\\','_')
    if safe_root in ('','.','..'): raise ValueError()
    def fail(e): raise e
    header(zip=True,name=safe_root)
    file_count=0
    total_bytes=0
    dir_map={path:safe_root}
    with zipfile.ZipFile(out,'w',allowZip64=True) as z:
        for root,dirs,files in os.walk(path,onerror=fail,followlinks=False):
            if stat.S_ISLNK(os.lstat(root).st_mode): raise ValueError()
            arc_root=dir_map[root]
            depth=arc_root.count('/')
            if depth>MAX_ZIP_DEPTH: raise ValueError()
            z.writestr(arc_root+'/',b'')
            used=set()
            kept=[]
            for d in dirs:
                if not utf8_ok(d): continue
                full_d=os.path.join(root,d)
                try:
                    if not stat.S_ISDIR(os.lstat(full_d).st_mode): continue
                except OSError: continue
                if depth+1>MAX_ZIP_DEPTH: raise ValueError()
                kept.append(d)
                dir_map[full_d]=arc_root+'/'+safe_component(d,used)
            dirs[:]=kept
            for n in files:
                if not utf8_ok(n): continue
                full=os.path.join(root,n)
                try:
                    if not stat.S_ISREG(os.lstat(full).st_mode): continue
                except OSError: continue
                file_count+=1
                if file_count>MAX_ZIP_FILES: raise ValueError()
                arc_name=arc_root+'/'+safe_component(n,used)
                with opened(full) as f:
                    st=os.fstat(f.fileno())
                    if not stat.S_ISREG(st.st_mode): continue
                    if st.st_size<0 or st.st_size>MAX_ZIP_BYTES-total_bytes: raise ValueError()
                    dt=time.localtime(st.st_mtime)[:6]
                    if dt[0]<1980: dt=(1980,1,1,0,0,0)
                    info=zipfile.ZipInfo(arc_name,dt)
                    info.external_attr=(st.st_mode & 0xFFFF) << 16
                    info.file_size=st.st_size
                    copied=0
                    with z.open(info,'w',force_zip64=st.st_size>=2**31-1) as dst:
                        rem=st.st_size
                        while rem>0:
                            buf=f.read(min(262144,rem))
                            if not buf: break
                            dst.write(buf)
                            nread=len(buf)
                            rem-=nread
                            copied+=nread
                            total_bytes+=nread
                            if total_bytes>MAX_ZIP_BYTES: raise ValueError()
                    if copied!=st.st_size or os.fstat(f.fileno()).st_size!=st.st_size: raise ValueError()

def resolve_path(p):
    parts=p.split('/')
    cur='/' if p.startswith('/') else ''
    for part in parts:
        if not part or part=='.':
            continue
        if part=='..':
            if cur and cur!='/':
                st=os.lstat(cur)
                if not stat.S_ISDIR(st.st_mode):
                    return None
                cur=os.path.dirname(cur) or '/'
            continue
        cur=os.path.join(cur,part) if cur else part
    return os.path.normpath(cur or '/')

def is_bmp(head):
    return (len(head)>=18 and head[:2]==b'BM' and head[6:10]==b'\x00\x00\x00\x00' and
            int.from_bytes(head[14:18],'little') in (12,40,52,56,64,108,124))

def sniff_previewable(head):
    if (head.startswith((b'GIF87a',b'GIF89a',b'\x89PNG\r\n\x1a\n',b'\xff\xd8\xff',b'II*\x00',b'MM\x00*')) or
        is_bmp(head) or (head[:4]==b'RIFF' and head[8:12]==b'WEBP') or head[4:8]==b'ftyp'):
        return True
    start=head.lstrip(b'\xef\xbb\xbf \t\r\n').lower()
    return (start.startswith((b'<!doctype html',b'<html',b'<head',b'<body',b'<meta ',b'<title>',b'<svg',b'%pdf-')) or
            (start.startswith(b'<!--') and b'<html' in start) or
            (start.startswith(b'<?xml') and b'<svg' in start))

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
    path=resolve_path(p)
    if path is None:
        return header(error='unsupported')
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
                    header(size=size,name=os.path.basename(path))
                    return shutil.copyfileobj(f,out,262144)
                hint=q.get('hint')
                if hint=='text' and size>2097152:
                    return header(error='large') if size>33554432 else header(file=path)
                if not hint:
                    head=f.read(4096)
                    if not sniff_previewable(head):
                        return header(file=path)
                    f.seek(0)
                if size>33554432:
                    return header(error='large')
                header(size=size,version=token)
                shutil.copyfileobj(f,out,262144)
                if version(os.fstat(f.fileno()))!=token: raise ValueError()
            else:
                header(size=size,name=os.path.basename(path))
                shutil.copyfileobj(f,out,262144)
    else: header(error='unsupported')
try: main()
except FileNotFoundError: header(error='missing');sys.exit(1)
except PermissionError: header(error='denied');sys.exit(1)
except Exception: header(error='failed');sys.exit(1)
''';
}
