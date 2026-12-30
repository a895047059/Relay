import Foundation

public enum RelayProtocolError: Error, LocalizedError, Equatable, Sendable {
    case queryTooLong
    case cannotVerifySessionIdentity
    case missingRemotePath
    case unsafeRemotePath
    case invalidHeader
    case invalidListing

    public var errorDescription: String? {
        switch self {
        case .queryTooLong:
            return "Path or search query too long."
        case .cannotVerifySessionIdentity:
            return "Cannot verify session identity. Refresh and try again."
        case .missingRemotePath:
            return "No remote path received."
        case .unsafeRemotePath:
            return "Remote path contains special characters and was not inserted."
        case .invalidHeader:
            return "Invalid remote file protocol header."
        case .invalidListing:
            return "Invalid remote file listing."
        }
    }
}

public enum RelayPreviewKind: String, Codable, CaseIterable, Hashable, Sendable {
    case html
    case image
    case svg
    case pdf
    case text
    case quick

    public static let maxPreviewBytes: Int64 = 32 * 1024 * 1024
    public static let maxTextPreviewBytes: Int64 = 2 * 1024 * 1024
    public static let maxImagePixels: Int = 64_000_000
    public static let maxImageThumbnailPixels: Int = 3072

    public static let contentSecurityPolicy = "default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:; media-src 'none'; object-src 'none'; frame-src 'none'; child-src 'none'; form-action 'none'; base-uri 'none'; connect-src 'none'; script-src 'none'"

    public static func kind(for path: String) -> RelayPreviewKind? {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "htm", "html", "xhtml", "shtml":
            return .html
        case "svg":
            return .svg
        case "png", "apng", "jpg", "jpeg", "gif", "webp", "tif", "tiff",
             "heif", "heic", "avif", "bmp", "ico", "icns", "jfif", "jpe", "jp2", "psd":
            return .image
        case "pdf":
            return .pdf
        case "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf", "pages", "numbers", "key",
             "mp3", "m4a", "wav", "aac", "aiff", "mov", "m4v", "mp4":
            return .quick
        case "txt", "md", "markdown", "json", "jsonl", "csv", "tsv", "log",
             "yaml", "yml", "xml", "ini", "toml", "conf", "sql", "swift",
             "js", "jsx", "ts", "tsx", "css", "rs", "go", "py", "sh", "java",
             "c", "cpp", "h", "rb", "php":
            return .text
        default:
            return nil
        }
    }

    public static func isAllowedImageDimensions(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maxImagePixels / height
    }

    /// Pure-Foundation preview detection: plain-text extensions take priority over content sniffing.
    public static func detect(_ prefix: Data, path: String) -> RelayPreviewKind? {
        if kind(for: path) == .text { return .text }
        let start = String(decoding: prefix.prefix(4096), as: UTF8.self)
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        if start.hasPrefix("%pdf-") { return .pdf }
        if start.hasPrefix("<svg") || (start.hasPrefix("<?xml") && start.contains("<svg")) { return .svg }
        if ["<!doctype html", "<html", "<head", "<body", "<meta ", "<title>"].contains(where: start.hasPrefix)
            || (start.hasPrefix("<!--") && start.contains("<html")) {
            return .html
        }
        if isBinaryImageHeader(prefix) { return .image }
        return kind(for: path)
    }

    public static func isBinaryImageHeader(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(32))
        let count = bytes.count
        if count >= 8 && bytes.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) {
            return true // PNG
        }
        if count >= 3 && bytes.starts(with: [0xff, 0xd8, 0xff]) {
            return true // JPEG
        }
        if count >= 6 && (bytes.starts(with: [0x47, 0x49, 0x46, 0x38, 0x37, 0x61])
                          || bytes.starts(with: [0x47, 0x49, 0x46, 0x38, 0x39, 0x61])) {
            return true // GIF87a / GIF89a
        }
        if count >= 12
            && bytes[0...3] == [0x52, 0x49, 0x46, 0x46]
            && bytes[8...11] == [0x57, 0x45, 0x42, 0x50] {
            return true // WebP
        }
        if count >= 4 && (bytes.starts(with: [0x49, 0x49, 0x2a, 0x00])
                          || bytes.starts(with: [0x4d, 0x4d, 0x00, 0x2a])) {
            return true // TIFF
        }
        if count >= 18
            && bytes[0] == 0x42 && bytes[1] == 0x4d
            && bytes[6] == 0 && bytes[7] == 0 && bytes[8] == 0 && bytes[9] == 0 {
            let dib = UInt32(bytes[14])
                | (UInt32(bytes[15]) << 8)
                | (UInt32(bytes[16]) << 16)
                | (UInt32(bytes[17]) << 24)
            if [12, 40, 52, 56, 64, 108, 124].contains(dib) {
                return true // Strict BMP
            }
        }
        if count >= 12 && bytes[4...7] == [0x66, 0x74, 0x79, 0x70] {
            let brand = String(decoding: bytes[8..<12], as: UTF8.self)
            let imageBrands: Set<String> = [
                "heic", "heix", "hevc", "hevx", "heim", "heis", "mif1", "msf1", "avif", "avis"
            ]
            if imageBrands.contains(brand) { return true }
        }
        if count >= 4 && bytes.starts(with: [0x00, 0x00, 0x01, 0x00]) {
            return true // ICO
        }
        if count >= 4 && bytes.starts(with: [0x69, 0x63, 0x6e, 0x73]) {
            return true // ICNS
        }
        if count >= 4 && bytes.starts(with: [0x38, 0x42, 0x50, 0x53]) {
            return true // PSD
        }
        return false
    }

    public static func hardenedHTML(_ raw: Data) -> Data {
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy)\">"
        let text = String(decoding: raw, as: UTF8.self)
        var index = text.startIndex
        if text[index...].hasPrefix("\u{feff}") {
            index = text.index(after: index)
        }
        func skipIgnorable(_ i: inout String.Index) {
            while i < text.endIndex {
                let slice = text[i...]
                if let first = slice.first, first.isWhitespace {
                    i = text.index(after: i)
                } else if slice.hasPrefix("<!--"), let end = slice.range(of: "-->") {
                    i = end.upperBound
                } else {
                    break
                }
            }
        }
        skipIgnorable(&index)
        if text[index...].lowercased().hasPrefix("<!doctype"),
           let close = text[index...].firstIndex(of: ">") {
            index = text.index(after: close)
            skipIgnorable(&index)
        }
        if text[index...].lowercased().hasPrefix("<html") {
            let afterTag = text.index(index, offsetBy: 5, limitedBy: text.endIndex) ?? text.endIndex
            if afterTag == text.endIndex || text[afterTag].isWhitespace || text[afterTag] == ">" {
                if let close = text[index...].firstIndex(of: ">") {
                    index = text.index(after: close)
                }
            }
        }
        var out = String()
        out.reserveCapacity(text.count + meta.count)
        out.append(contentsOf: text[..<index])
        out.append(meta)
        out.append(contentsOf: text[index...])
        return Data(out.utf8)
    }
}

public struct RemoteFileQuery: Codable, Equatable, Sendable {
    public let kind: String
    public let name: String
    public let instance: String
    public let cwd: String
    public let path: String
    public let action: String
    public let filter: String
    public let after: String
    public var known: String
    public let hint: String

    public init(
        _ session: RelaySession,
        cwd: String = "",
        path: String = ".",
        action: String = "browse",
        filter: String = "",
        after: String = "",
        known: String = ""
    ) {
        self.hint = RelayPreviewKind.kind(for: path)?.rawValue ?? ""
        self.kind = session.kind.rawValue
        self.name = session.name
        self.instance = session.instance
        self.cwd = cwd
        self.path = path
        self.action = action
        self.filter = filter
        self.after = after
        self.known = known
    }

    public func command() throws -> String {
        guard path.utf8.count <= 8192,
              cwd.utf8.count <= 8192,
              filter.utf8.count <= 1024,
              !path.contains("\0") else {
            throw RelayProtocolError.queryTooLong
        }
        let input = try JSONEncoder().encode(self).base64EncodedString()
        return RelaySSHCommands.environment
            + "exec python3 -I -c "
            + RelaySSHCommands.shellQuote(Self.pythonReader)
            + " "
            + input
    }

    public static let pythonReader = #"""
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
"""#
}

public struct RemoteFileEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    public let name: String
    public let kind: String
    public let size: Int64
    public let modified: Int64

    public var id: String { name }
    public var isFolder: Bool { kind == "folder" }
    public var isSupported: Bool { isFolder || kind == "file" }

    public init(name: String, kind: String, size: Int64, modified: Int64) {
        self.name = name
        self.kind = kind
        self.size = size
        self.modified = modified
    }
}

public struct RemoteFileListing: Codable, Equatable, Sendable {
    public let path: String
    public let after: String
    public let fallback: Bool
    public let entries: [RemoteFileEntry]

    public init(path: String, after: String, fallback: Bool, entries: [RemoteFileEntry]) {
        self.path = path
        self.after = after
        self.fallback = fallback
        self.entries = entries
    }
}

public struct RemoteFileHeader: Codable, Equatable, Sendable {
    public var size: Int64?
    public var zip: Bool?
    public var name: String?
    public var error: String?
    public var path: String?
    public var file: String?
    public var version: String?
    public var reuse: String?

    public init(
        size: Int64? = nil,
        zip: Bool? = nil,
        name: String? = nil,
        error: String? = nil,
        path: String? = nil,
        file: String? = nil,
        version: String? = nil,
        reuse: String? = nil
    ) {
        self.size = size
        self.zip = zip
        self.name = name
        self.error = error
        self.path = path
        self.file = file
        self.version = version
        self.reuse = reuse
    }
}

public enum RelayFileProtocol: Sendable {
    public static let maxHeaderBytes = 1_048_576
    public static let maxZipPayloadBytes: Int64 = 1024 * 1024 * 1024
    public static let maxZipStreamBytes: Int64 = 1024 * 1024 * 1024 + 64 * 1024 * 1024
    public static let maxZipFiles = 50_000
    public static let maxZipDepth = 64

    public static func safeName(_ name: String) -> Bool {
        !name.isEmpty
            && name.utf8.count <= 240
            && name != "."
            && name != ".."
            && !name.contains("/")
            && !name.contains(":")
            && !name.unicodeScalars.contains { scalar in
                let v = scalar.value
                return CharacterSet.controlCharacters.contains(scalar)
                    || (0x202a...0x202e).contains(v)
                    || (0x2066...0x2069).contains(v)
                    || v == 0x200e
                    || v == 0x200f
                    || v == 0x061c
            }
    }

    public static func resolvedDownloadName(
        headerName: String?,
        queryPath: String,
        isZip: Bool
    ) -> String {
        let base = (headerName?.isEmpty == false ? headerName! : (queryPath as NSString).lastPathComponent)
        return base + (isZip ? ".zip" : "")
    }

    public static func parseHeader(_ data: Data) throws -> RemoteFileHeader {
        guard data.count <= maxHeaderBytes,
              let header = try? JSONDecoder().decode(RemoteFileHeader.self, from: data) else {
            throw RelayProtocolError.invalidHeader
        }
        return header
    }

    public static func parseListing(_ data: Data) throws -> RemoteFileListing {
        guard data.count <= maxHeaderBytes,
              let listing = try? JSONDecoder().decode(RemoteFileListing.self, from: data),
              listing.path.hasPrefix("/"),
              listing.entries.count <= 200 else {
            throw RelayProtocolError.invalidListing
        }
        return listing
    }
}

public enum TerminalFilePath: Sendable {
    private static let tokens = try! NSRegularExpression(
        pattern: #"(?:"([^"]+)"|'([^']+)'|`([^`]+)`|[^\s\[\]<>(){}「」【】（）。，、；：“”"'`]+)"#
    )

    public static let knownExtensions: Set<String> = [
        "dmg", "zip", "tar", "gz", "tgz", "7z", "rar",
        "pdf", "doc", "docx", "xlsx", "xls", "csv", "ppt", "pptx",
        "txt", "md", "json", "mp4", "mov", "mp3", "svg"
    ]

    public static func parse(_ raw: String, explicit: Bool = false) -> String? {
        var path = raw
        if path.lowercased().hasPrefix("file://") {
            guard !path.contains("%00"),
                  let url = URL(string: path),
                  url.isFileURL,
                  url.host == nil || url.host?.isEmpty == true || url.host?.lowercased() == "localhost" else {
                return nil
            }
            path = url.path
        } else {
            if path.contains("://") || path.hasPrefix("//") { return nil }
            if !explicit {
                while let end = path.last, "，。；、.,;！？」）】".contains(end) {
                    path.removeLast()
                }
                path = path.replacingOccurrences(
                    of: #":[0-9]+(?:[:-][0-9]+)?:?$"#,
                    with: "",
                    options: .regularExpression
                )
            }
        }
        guard !path.isEmpty,
              path != "/",
              path.utf8.count <= 8192,
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !path.contains(":"),
              !path.hasPrefix("-") else {
            return nil
        }
        let ext = (path as NSString).pathExtension.lowercased()
        if path.hasPrefix("~/")
            || path.hasPrefix("/")
            || path.hasPrefix("./")
            || path.hasPrefix("../")
            || (path.contains("/") && !ext.isEmpty)
            || knownExtensions.contains(ext)
            || RelayPreviewKind.kind(for: path) != nil {
            return path
        }
        return nil
    }

    public static func resolve(
        link: String?,
        explicit: Bool,
        row: String,
        offset: Int,
        previousRows: [String] = [],
        isDimOrItalic: Bool = false
    ) -> String? {
        if isThinkingContext(row: row, previousRows: previousRows, isDimOrItalic: isDimOrItalic) {
            return nil
        }
        if let link, explicit || link.contains("://") {
            return parse(link, explicit: explicit)
        }
        let nsRow = row as NSString
        for match in tokens.matches(in: row, range: NSRange(location: 0, length: nsRow.length))
            where NSLocationInRange(offset, match.range) {
            for i in 1..<match.numberOfRanges where match.range(at: i).location != NSNotFound {
                if let p = parse(nsRow.substring(with: match.range(at: i))) {
                    return p
                }
            }
            if let p = parse(nsRow.substring(with: match.range)) {
                return p
            }
        }
        return link.flatMap { parse($0) }
    }

    /// Detects whether a terminal row sits in an LLM thinking / reasoning / tool-trace
    /// layer so file paths inside collapsed or expanded thought summaries do not show
    /// a pointing hand or trigger the file preview window.
    public static func isThinkingContext(
        row: String,
        previousRows: [String] = [],
        isDimOrItalic: Bool = false
    ) -> Bool {
        if isDimOrItalic { return true }
        if isDirectToolTreeLine(row) || isThinkingBlockHeader(row) { return true }
        if isThinkingBarLine(row) {
            return hasThinkingAncestor(in: previousRows[...])
        }
        let rowIndent = leadingIndent(row)
        guard rowIndent > 0, !previousRows.isEmpty else { return false }

        var consecutiveBlanks = 0
        for idx in previousRows.indices.reversed() {
            let prev = previousRows[idx]
            if prev.allSatisfy(\.isWhitespace) {
                consecutiveBlanks += 1
                if consecutiveBlanks > 2 { return false }
                continue
            }
            consecutiveBlanks = 0
            let prevIndent = leadingIndent(prev)
            if prevIndent < rowIndent {
                if isThinkingBlockHeader(prev) || isDirectToolTreeLine(prev) {
                    return true
                }
                if isThinkingBarLine(prev) {
                    return hasThinkingAncestor(in: previousRows[..<idx])
                }
                return false
            }
            if isShellPromptLine(prev) {
                return false
            }
        }
        return false
    }

    private static func leadingIndent(_ row: String) -> Int {
        var count = 0
        for scalar in row.unicodeScalars {
            if scalar == " " {
                count += 1
            } else if scalar == "\t" {
                count += 4
            } else {
                break
            }
        }
        return count
    }

    private static func isThinkingMarkerScalar(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        if (0x2800...0x28FF).contains(v) { return true }
        switch scalar {
        case "•", "◦", "‣", "∙", "·", "▸", "▾", "▶", "▼", "▷", "▽", "*", "✳", "✻", "✽", "✶", "✢", "●", "⏺":
            return true
        default:
            return false
        }
    }

    private static func stripLeadingMarker(_ trimmed: Substring) -> (hadMarker: Bool, body: Substring) {
        guard let first = trimmed.unicodeScalars.first, isThinkingMarkerScalar(first) else {
            return (false, trimmed)
        }
        var rest = trimmed.dropFirst()
        while let ch = rest.first, ch == " " || ch == "\t" {
            rest = rest.dropFirst()
        }
        return (true, rest)
    }

    private static func isDirectToolTreeLine(_ row: String) -> Bool {
        let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
        for prefix in ["└ ", "├ ", "⎿ ", "╰ "] {
            if trimmed.hasPrefix(prefix) { return true }
        }
        return trimmed == "├" || trimmed == "└" || trimmed == "⎿"
    }

    private static func isThinkingBarLine(_ row: String) -> Bool {
        let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed == "│" || trimmed.hasPrefix("│ ") else { return false }
        let rest = trimmed.dropFirst()
        if rest.contains("│") || rest.contains("├──") || rest.contains("└──") {
            return false
        }
        return true
    }

    private static func hasThinkingAncestor(in previousRows: ArraySlice<String>) -> Bool {
        var consecutiveBlanks = 0
        for prev in previousRows.reversed() {
            if prev.allSatisfy(\.isWhitespace) {
                consecutiveBlanks += 1
                if consecutiveBlanks > 2 { return false }
                continue
            }
            consecutiveBlanks = 0
            if isShellPromptLine(prev) { return false }
            if isThinkingBlockHeader(prev) || isDirectToolTreeLine(prev) {
                return true
            }
            if isThinkingBarLine(prev) || leadingIndent(prev) > 0 {
                continue
            }
            return false
        }
        return false
    }

    private static func isThinkingBlockHeader(_ row: String) -> Bool {
        let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
        guard !trimmed.isEmpty else { return false }
        let (hadMarker, body) = stripLeadingMarker(trimmed)
        let lower = body.lowercased()

        if lower.hasPrefix("thought for ") || lower == "thought" ||
            lower.hasPrefix("thought (") || lower.hasPrefix("thought:") {
            return true
        }
        if lower.hasPrefix("thinking") {
            let tail = lower.dropFirst("thinking".count)
            if tail.isEmpty || tail.first.map({ " .…(:-—".contains($0) }) == true {
                return true
            }
        }
        if body.hasPrefix("已思考") || body.hasPrefix("思考中") ||
            body.hasPrefix("思考过程") || body.hasPrefix("正在思考") {
            return true
        }

        guard hadMarker else { return false }
        if lower == "explored" || lower.hasPrefix("explored ") || lower.hasPrefix("explored(") {
            return true
        }
        for verb in [
            "read ", "read(", "searched ", "searched(", "edited ", "edited(", "edit(",
            "ran ", "ran(", "used ", "used(", "write(", "grep(", "glob(", "bash("
        ] {
            if lower.hasPrefix(verb) { return true }
        }
        return false
    }

    private static func isShellPromptLine(_ row: String) -> Bool {
        let trimmed = row.drop(while: { $0 == " " || $0 == "\t" })
        return trimmed.hasPrefix("$ ") || trimmed.hasPrefix("% ") || trimmed.hasPrefix("❯ ")
    }
}
