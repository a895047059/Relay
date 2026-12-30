# Relay Cross-Platform Protocol Specification (v1)

> **Source of Truth**: Extracted from Relay macOS `1.8.7` (build `30`).
> All platforms — **macOS** (`Sources/Relay`), **iOS/iPadOS** (`Apps/iOS` via `Shared/RelayCore`), and **Android/Windows** (`Apps/CrossPlatform` Flutter) — MUST conform to this specification and pass every assertion in [`golden_cases.json`](./golden_cases.json).

---

## 1. Host Config & Identity (`Host` / `HostReader`)

### 1.1 Safe Identifier (`Host.safe`)
A host alias, address, or username is valid iff:
1. Non-empty, not `"."`, not `".."`, and does not start with `"-"`.
2. UTF-8 byte length `<= 255`.
3. Every Unicode scalar is alphanumeric (`CharacterSet.alphanumerics`) or one of `.`, `-`, `_`, `:`.
   - IPv6 literals such as `::1` are allowed.
   - Shell metacharacters, spaces, `@`, `/`, newlines, and `-oProxyCommand=...` are rejected.

### 1.2 Host Validation (`Host.valid`)
- `(Host.safe(address) || (!custom && address.isEmpty))`
- `&& (user.isEmpty || Host.safe(user))`
- `&& (port.isEmpty || (1...65535).contains(Int(port)))`

### 1.3 Destination Equality & Fingerprint
- `sameDestination(other)`: `id == other.id && address == other.address && user == other.user && port == other.port`.
- `destinationFingerprint(host)`: `SHA256([id, address, user, port, custom ? "custom" : "imported"].joined(separator: "\0"))`.
- `endpoint`: `(user.isEmpty ? "" : "\(user)@") + (address.isEmpty ? id : address) + (port.isEmpty || port == "22" ? "" : ":\(port)")`.

### 1.4 SSH Config Tokenizer (`HostReader.tokenize`)
Parses OpenSSH config lines with:
- Single (`'...'`) and double (`"..."`) quotes preserving spaces and `#` inside quotes (empty quotes emit an empty token).
- Unquoted `#` starts a comment and terminates scanning for the line.
- Whitespace splits tokens; `=` is also a separator immediately after the keyword (`Port=2222`, `User = "alice"`, `HostName = 5.6.7.8`).
- Directives:
  - `# @group <name>`: sets section group; if `<name>` contains full-width `（`, uses the substring after the last `（` with `）` removed (e.g., `Home（个人）` → `个人`).
  - `# @desc <description>`: sets display name for the next `Host` entry.
  - `Include <pattern...>`: recursively loads glob matches (relative to `~/.ssh` unless absolute or `~`-prefixed), max recursion depth `< 16`, cycle detection via symlink-resolved real path.
  - `Host <aliases...>`: accepts aliases passing `Host.safe(alias)`, deduplicated case-insensitively (`alias.lowercased()`). Wildcards (`*`, `*.lan`) are skipped.
  - `Match`: resets active host list and pending `@desc`.
  - `HostName`, `User`, `Port`, `IdentityFile`: first-value-wins for all currently active hosts (`IdentityFile` expands leading `~`).

---

## 2. Session Model, Validation & Probe (`SSH.probe` / `Inventory`)

### 2.1 Session Kinds & Names
- Kinds: `ZMX` (`zmx`), `tmux` (`tmux`), `SSH` (`plain`).
- Session ID: `"\(kind.rawValue):\(name)"` (e.g., `ZMX:dev`, `tmux:work-3`).
- `validName(name)`:
  - `name.utf8.count <= 64 && Host.safe(name) && !name.contains(":") && !name.hasPrefix(".")`
- `validName(name, for: kind)`:
  - `validName(name) && (kind != .tmux || !name.contains("."))`
  - **tmux rejects `.`** because tmux interprets `.` as a `session.window` target separator. ZMX allows `.` (e.g. `work.3`).
- `hasInstanceID`:
  - `kind != .plain && instance.utf8.count <= 80`
  - ZMX regex: `^[0-9]+-[0-9]+$` (`<pid>-<created>`)
  - tmux regex: `^[0-9]+-[0-9]+-\$[0-9]+$` (`<pid>-<session_created>-<session_id>`)

### 2.2 Shell Quoting & Remote Environment
- `shellQuote(value)`: wraps in single quotes with every `'` replaced by `'\''`:
  `'` + `value.replacing("'", "'\\''")` + `'`
- `environment` prefix prepended to all remote commands:
  ```sh
  export PATH="$HOME/.local/share/relay/bin:$HOME/.local/bin:$HOME/.local/share/ghostty-ssh/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; 
  ```
- Standard SSH options:
  `["-o", "ConnectTimeout=8", "-o", "TCPKeepAlive=yes", "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=6", "-o", "RemoteCommand=none"]`

### 2.3 Remote Probe (`SSH.probe`)
Remote probe script (executed over non-interactive SSH):
- Emits tab-delimited records terminated by `\n`:
  - `R_PLATFORM\t<uname -s>-<uname -m>`
  - `R_HOME\t<$HOME>`
  - If `zmx` is in `PATH`:
    - `R_HAS_Z\t1`
    - Parses `zmx list` via `awk -F '\t'`:
      - Strips leading spaces from `$1`.
      - Matches structured lines `$1~/^name=/ && $2~/^pid=[0-9]+$/ && $3~/^clients=[0-9]+$/ && $4~/^created=[0-9]+$/`.
      - Marks `seen=1` for **every** matched structured line (including tombstones!).
      - Checks fields `2..NF` for `^ended=`; **filters out** any row containing `ended=`.
      - Emits `R_Z\t<name>\t\t<clients>\t2\t<pid>-<created>` for live sessions only.
      - `END {exit !seen}`: falls back to `zmx list --short` **only** when `seen == 0` (legacy ZMX format). When all entries are `ended=` tombstones, `seen == 1` so fallback MUST NOT run and 0 ZMX entries are returned.
  - If `tmux` is in `PATH`:
    - `R_HAS_T\t1`
    - Runs `tmux list-sessions -F '#{session_name}\t#{pane_current_command}\t#{session_attached}\t#{w:#{l:☰}}\t#{pid}-#{session_created}-#{session_id}\t#{s/[\x01-\x1f]/ /g:pane_title}' 2>/dev/null` and prefixes each line with `R_T\t`.
- Ends with `exit 0`.

### 2.4 Inventory Parsing (`Inventory`)
1. Split by `\n` and **strip all trailing `\r` characters** from each line (handles CRLF PTY/SSH output).
2. Split each line by `\t`; ignore lines with `< 2` fields or unknown tags (banners/MOTD are safely ignored).
3. `R_PLATFORM`: replace `Darwin` → `macos`, `Linux` → `linux`, `arm64` → `aarch64`.
4. `R_HOME`: `fields[1]`.
5. `R_HAS_Z`: `fields[1] == "1"`.
6. `R_HAS_T`: `fields[1] == "1"`.
7. `R_Z` / `R_T`:
   - Drop if `!validName(fields[1])`.
   - `kind`: `.zmx` for `R_Z`, `.tmux` for `R_T`.
   - `program`: `fields[2]` if present else `""`.
   - `connected`: `fields.count > 3 && fields[3] != "0"`.
   - `legacySymbols`: `fields.count < 5 || fields[4] != "2"`.
   - `instance`: `fields[5]` if present else `""`.
   - `taskTitle`: only for `R_T` when `fields.count > 6`, parsed via `taskName(fields[6], program: fields[2])`.
8. `preservingOrder(of: previous)`: keeps existing session cards in their previous relative order, appending newly discovered sessions at the end.

### 2.5 Task & Live Title Extraction (`RemoteSession.taskName`, `RemoteSession.liveTitle`)
1. Take first 512 Unicode scalars, remove control characters (`Cc`/`Cf`, including `U+061C` and `U+FEFF`) and newlines, trim whitespace.
2. Strip leading decorative status/spinner glyphs (`U+2800..U+28FF` Braille spinners, `✦✧◇◆✳✴●◉○⏳▸▶✨`, and variation selectors `U+FE0E`/`U+FE0F`) followed by optional spaces.
3. Known AI coding agents: `["codex", "openai codex", "agy", "antigravity", "claude", "claude code", "gemini", "gemini cli"]` (program names: `["codex", "agy", "antigravity", "claude", "claude-code", "gemini"]`).
4. Strip recognized agent suffix (`" | "`, `" — "`, `" – "`, `" - "`, `" · "` + agent) or agent prefix (agent + `": "`, `" : "`, `" — "`, `" – "`, `" - "`, `" · "`), case-insensitively, trimming whitespace and trailing dangling separators (`-`, `—`, `–`, `|`, `·`, `:`).
5. Reject shell noise: empty string, bare agent names, bare shell/CLI names (`zsh`, `-zsh`, `bash`, `-bash`, `sh`, `-sh`, `fish`, `-fish`, `tcsh`, `csh`, `ksh`, `nu`, `pwsh`, `powershell`, `cmd`, `cmd.exe`, `ssh`, `zmx`, `tmux`, `screen`, `login`, `sudo`, `su`), `<text> <sep> <shellName>` shell titles (e.g. `Relay — zsh`), path-like titles (`~`, `.`, `..`, prefix `~/`, `/`, `~ `, `~—`, `~-`, Windows drive `C:\`/`C:/`), `user@host` / `user@host:path` shell prompts (`^[^\s@]+@[^\s/:]+(?::.*)?$`, while preserving real titles containing `@` like `Fix @MainActor crash`), or single-token hostnames ending in `.local`/`.lan`/`.home`/`.internal`/`.arpa`.
6. For `taskName(_:program:)` (used for tmux `R_T` / `ScreenPreview`): require either an agent suffix/prefix match OR `program` in the known agent program list.
7. For `liveTitle(_:program:)` (used for live terminal OSC 0 / OSC 2 title updates, including local terminals and ZMX): accept any cleaned title that passes shell-noise rejection, even when `program` is empty and no `" | agent"` suffix is present.
8. Return prefix up to 160 Unicode code points / characters (never splitting a surrogate pair).

### 2.6 Auto-Generated Session Names (`RemoteSession.randomName(excluding:)`)
- Generates a short, human-readable lowercase ASCII session name (`<word>-<digits>`, e.g. `cedar-42`) that passes `validName(_:for: .zmx)` and `validName(_:for: .tmux)` and is not in `excluding`. Falls back to `s-<hex>` if the word-digit space is saturated.

---

## 3. Session Commands & Nonce OSC Mismatch (`SessionActions`)

### 3.1 Create / Basic Attach (`SSH.command`)
- `plain` → `nil`.
- Invalid name for `kind` → `"exit 1"`.
- `tmux`:
  - `create == true`: `environment + "exec tmux new-session -s \(q)"`
  - `create == false`: `environment + "if [ -n \"${ZSH_VERSION-}\" ]; then unsetopt EQUALS; fi; exec tmux attach-session -t =\(q)"`
- `zmx`:
  - `create == true`: fails with localized `"A session with this name already exists. Refresh and open it."` and `exit 1` if `zmx list --short | grep -Fxq -- <q>`, else `exec zmx attach <q>` (plus `" codex"` if `codex == true`).
  - `create == false`: fails with localized `"Session ended. Go back and refresh the list."` and `exit 1` if absent, else `exec zmx attach <q>`.

### 3.2 Negotiated Connect (`connectCommand(allowRecreate:)`)
Single SSH round-trip negotiation used for explicit user opens/reconnects:
- Rejects `.plain` or `!validName(name, for: kind)` with `"exit 1"`.
- **tmux**:
  - `unsetopt EQUALS` under zsh.
  - `command -v tmux >/dev/null 2>&1 || exit 127`.
  - If `tmux has-session -t =<q>` succeeds → `exec tmux attach-session -t =<q>`.
  - Otherwise if `allowRecreate == true` → print localized recreate notice and `exec tmux new-session -s <q>`; else print localized ended notice and `exit 1`.
- **ZMX**:
  - `command -v zmx >/dev/null 2>&1 || exit 127`.
  - Inspects `zmx list` via `awk` (`RELAY_TARGET=<q>`) returning `live`, `ended`, or `missing`.
  - `live` → `exec zmx attach <q>`.
  - `ended` → if `allowRecreate`: `zmx kill <q> --force >/dev/null 2>&1 || true`, print recreate notice, `exec zmx attach <q>`; else print ended notice and `exit 1`.
  - Fallback for legacy zmx: `elif zmx list --short 2>/dev/null | grep -Fxq -- <q>; then exec zmx attach <q>`.
  - `missing` → recreate or exit 1 as above.

### 3.3 Strict Resume & Nonce OSC 0 Mismatch (`resumeCommand(mismatchNonce:)`)
Used for automatic session recovery & update restore so an old tab **never** attaches to a different/recreated job silently:
1. Requires `validName(entry.name)` and `entry.hasInstanceID` (otherwise `"exit 1"`).
2. Re-runs `SSH.probe` in a subshell on the same SSH connection and extracts column 6 (`instance`) matching `R_Z`/`R_T` and exact `entry.name`.
3. If `"$current" != <quoted instance>`:
   - If `mismatchNonce` is non-nil (format: `"RelayMismatch-<UUID>"`), emits OSC 0 terminal title escape:
     ```sh
     printf '\033]0;%s\007' '<mismatchNonce>'
     ```
   - Prints localized `"The original session ended or was replaced. Check the server."` and exits with status `1`.
4. Otherwise `exec zmx attach <q>` (ZMX) or `exec tmux attach-session -t '<$id>'` (tmux, using the final `-`-delimited segment of `instance`).

**Client-side Nonce Detection**:
- On OSC 0 title event, if `title == expectedMismatchNonce`, record `resumeIdentityMismatch = true` and do not display the nonce as the tab title.
- On process exit: `if resuming && resumeIdentityMismatch && !autoNegotiated && exitCode == 1 && kind != .plain` → set `needsNegotiation = true`, `disconnected = false`, and trigger one-shot negotiation UI/callback. Any other title or wrong nonce MUST NOT trigger negotiation.

### 3.4 Termination (`killCommand` / `terminationCommand`)
- Uses the exact same atomic identity guard as `resumeCommand`.
- On mismatch prints `\nRELAY_SESSION_CHANGED\n`.
- On match executes `zmx kill <q> --force` or `tmux kill-session -t <tmuxID>`, printing `\nRELAY_SESSION_ENDED\n` on success or `\nRELAY_SESSION_FAILED\n` on failure.

### 3.5 ZMX Installer (`zmxInstallCommand`)
- Supported platforms: `linux-x86_64`, `linux-aarch64`, `macos-aarch64`, `macos-x86_64`.
- Streams `<platform>.tar.gz` to stdin of: `umask 077`, extract `zmx` into `mktemp -d "$HOME/.local/share/relay/bin/.setup.XXXXXX"`, `chmod 700`, smoke-test `zmx version`, hard-link `ln` into `$HOME/.local/share/relay/bin/zmx` (atomic, refuses overwrite).

---

## 4. Remote File Protocol (`RemoteFileCommand` & `RemoteFileTransfer`)

### 4.1 Wire Invocation
- Query JSON (`FileQuery`):
  ```json
  {"kind":"ZMX|tmux|SSH","name":"...","instance":"...","cwd":"...","path":".","action":"browse|inspect|preview|download","filter":"","after":"","known":"","hint":""}
  ```
- Field limits: `path.utf8.count <= 8192`, `cwd.utf8.count <= 8192`, `filter.utf8.count <= 1024`, `!path.contains("\0")`.
- Remote command:
  ```sh
  <SSH.environment>exec python3 -I -c '<reader_script>' <base64_json>
  ```
  Zero shell interpolation of user paths, session names, or filters.

### 4.2 Response Framing
- First line (terminated by `\n`, max `1,048,576` bytes): ASCII JSON header (`ensure_ascii=True`).
- Optional raw binary payload immediately following `\n`.
- Header shapes:
  - Error: `{"error":"missing|denied|large|cwd|unsupported|failed"}`
  - Directory listing (`browse`): `{"path":"/abs/...","entries":[{"name":"...","kind":"folder|file|other","size":123,"modified":1700000000}],"fallback":false,"after":"[...]"}` (at most 200 entries per page; sorted by `(kind != "folder", name.casefold(), name)`).
  - Inspect / Non-previewable file: `{"file":"/abs/..."}`
  - Cache hit (`known` matches): `{"reuse":"<sha256>"}`
  - Preview stream: `{"size":1234,"version":"<sha256>"}` + `<size>` bytes.
  - File download stream: `{"size":1234,"name":"foo.txt"}` + `<size>` bytes.
  - Directory ZIP download stream: `{"zip":true,"name":"myproj"}` + streaming ZIP64 bytes.

### 4.3 Security & Resource Limits
- **Symlink Traversal Defense**: `resolve_path` walks each path component; upon `..`, calls `os.lstat(cur)` and returns `None` (`error="unsupported"`) if `cur` is not a real directory (`S_ISDIR`).
- **Regular File Open**: `os.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)` followed by `stat.S_ISREG(os.fstat(fd).st_mode)`.
- **Version Hash (TOCTOU Check)**: `SHA256(fsencode(path) + str((st_dev, st_ino, st_size, st_mtime_ns, st_ctime_ns)))`; verified again after streaming preview bytes.
- **ZIP Limits**:
  - `MAX_ZIP_BYTES = 1_073_741_824` (1 GiB uncompressed payload across all files)
  - `MAX_ZIP_FILES = 50_000`
  - `MAX_ZIP_DEPTH = 64`
  - Client streaming receive cap: `1 GiB + 64 MiB` (`1_140_850_688` bytes)
  - Backslashes `\` in archive components are replaced with `_`; `.`/`..`/empty become `_`; collisions become `base (2).ext`; symlinks and non-regular entries are skipped.
- **BMP Sniffing**: `len >= 18 && head[:2] == b"BM" && head[6:10] == b"\x00\x00\x00\x00" && le32(head[14:18]) in (12, 40, 52, 56, 64, 108, 124)`. Prevents plain text like `"bm25 score"` from triggering image preview.

### 4.4 Safe Local Filenames (`safeName`)
`safeName(name)` returns `true` iff ALL hold:
1. `!name.isEmpty` and `name.utf8.count <= 240`
2. `name != "." && name != ".."`
3. `!name.contains("/") && !name.contains(":")`
4. No Unicode scalar satisfies any of:
   - `CharacterSet.controlCharacters` (U+0000..U+001F, U+007F..U+009F)
   - BiDi embedding/override: `U+202A...U+202E`
   - BiDi isolate: `U+2066...U+2069`
   - BiDi marks: `U+200E` (LRM), `U+200F` (RLM), `U+061C` (ALM)

`resolvedDownloadName(headerName, queryPath, isZip)`:
- Base = non-empty `headerName` if provided, otherwise last path component of `queryPath`.
- Result = `base + (isZip ? ".zip" : "")`.

---

## 5. Remote Preview Classification & Limits (`RemotePreview`)

### 5.1 Extension Mapping (`kind(path)`)
Lowercased path extension:
- `html`: `htm`, `html`, `xhtml`, `shtml`
- `svg`: `svg`
- `image`: `png`, `apng`, `jpg`, `jpeg`, `gif`, `webp`, `tif`, `tiff`, `heif`, `heic`, `avif`, `bmp`, `ico`, `icns`, `jfif`, `jpe`, `jp2`, `psd`
- `pdf`: `pdf`
- `quick`: `doc`, `docx`, `xls`, `xlsx`, `ppt`, `pptx`, `rtf`, `pages`, `numbers`, `key`, `mp3`, `m4a`, `wav`, `aac`, `aiff`, `mov`, `m4v`, `mp4`
- `text`: `txt`, `md`, `markdown`, `json`, `jsonl`, `csv`, `tsv`, `log`, `yaml`, `yml`, `xml`, `ini`, `toml`, `conf`, `sql`, `swift`, `js`, `jsx`, `ts`, `tsx`, `css`, `rs`, `go`, `py`, `sh`, `java`, `c`, `cpp`, `h`, `rb`, `php`
- Anything else: `nil`.

### 5.2 Content Detection (`detect(prefix, path)`)
1. **Plain-text extension priority**: if `kind(path) == .text`, immediately return `.text` (prevents `.txt`/`.md`/`.xml` containing HTML/SVG/PDF text from being rendered as HTML/SVG/PDF).
2. Decode up to 4096 prefix bytes as UTF-8, lowercase, trim whitespace, newlines, and UTF-8 BOM `\u{feff}`:
   - Starts with `%pdf-` → `.pdf`
   - Starts with `<svg` or (`<?xml` and contains `<svg`) → `.svg`
   - Starts with `<!doctype html`, `<html`, `<head`, `<body`, `<meta `, `<title>`, or (`<!--` and contains `<html`) → `.html`
3. Binary image magic check (PNG, JPEG, GIF87a/89a, RIFF+WEBP, TIFF `II*\0`/`MM\0*`, strict BMP, ISO BMFF `ftyp`, ICO `\x00\x00\x01\x00`, ICNS `icns`, PSD `8BPS`) → `.image`.
4. Fallback to `kind(path)`.

### 5.3 Preview Safety Caps
- Max preview file size: **32 MiB** (`33,554,432` bytes).
- Max text preview size: **2 MiB** (`2,097,152` bytes), must be valid UTF-8 with no NUL (`0x00`) byte.
- Max image pixel count: **64,000,000** (`width > 0 && height > 0 && width <= 64_000_000 / height`, defending against decompression / pixel bombs such as 10000×10000 PNGs).
- Max thumbnail dimension: `3072` px.
- HTML static preview CSP:
  `default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:; media-src 'none'; object-src 'none'; frame-src 'none'; child-src 'none'; form-action 'none'; base-uri 'none'; connect-src 'none'; script-src 'none'`

---

## 6. Terminal File Path Parsing (`TerminalFilePath`)

### 6.1 `parse(raw, explicit: false)`
1. If `raw` starts with `file://` (case-insensitive):
   - Reject if `raw` contains `%00`.
   - Parse as URL; require `isFileURL` and `host` is `nil`, `""`, or `"localhost"` (case-insensitive).
   - Extract `url.path`.
2. Else:
   - Reject if `raw` contains `://` or starts with `//`.
   - If `!explicit`:
     - Trim trailing characters in `，。；、.,;！？」）】`.
     - Strip trailing line/column suffix matching regex `:[0-9]+(?:[:-][0-9]+)?:?$` (handles `:42`, `:42:`, `:42:10`, `:42:10:`, `:122-128`).
3. Post-validation:
   - Reject if empty, `"/"`, UTF-8 bytes `> 8192`, contains any Unicode control character, contains `":"`, or starts with `"-"`.
4. Path recognition:
   - Accept if starts with `~/`, `/`, `./`, `../`, OR (`contains("/") && !ext.isEmpty`), OR `ext` in `["dmg","zip","tar","gz","tgz","7z","rar","pdf","doc","docx","xlsx","xls","csv","ppt","pptx","txt","md","json","mp4","mov","mp3","svg"]`, OR `RemotePreview.kind(path) != nil`.
   - Otherwise return `nil` (so strings like `2026/12/17` are rejected).

### 6.2 `resolve(link, explicit, row, offset, previousRows: [], isDimOrItalic: false)`
- First evaluate `isThinkingContext(row, previousRows: previousRows, isDimOrItalic: isDimOrItalic)`. If `true`, immediately return `nil` (suppressing both implicit and explicit OSC-8 file paths while preserving ordinary `http`/`https`/`mailto` links).
- If `link` is present and (`explicit` or `link.contains("://")`), return `parse(link, explicit: explicit)` directly (e.g., an explicit `https://...` OSC-8 hyperlink returns `nil` without falling through to row text).
- Tokenize `row` with `(?:"([^"]+)"|'([^']+)'|\`([^\`]+)\`|[^\s\[\]<>(){}「」【】（）。，、；：“”"'`]+)` and evaluate the match containing UTF-16 `offset` (capture groups 1..3 first, then full match).
- Fallback to `link.flatMap { parse($0) }`.

### 6.3 `isThinkingContext(row, previousRows: [], isDimOrItalic: false)`
Detects whether a terminal row sits in an LLM thinking / reasoning / tool-trace layer so file paths inside collapsed or expanded thought summaries do not show a pointing hand or trigger file previews. Rules are evaluated strictly in order:
1. **Style layer**: If `isDimOrItalic == true` (SGR 2 dim / SGR 3 italic / muted gray `ansi256(8)`, `ansi256(240...247)`, or low-saturation gray RGB `hi - lo <= 18 && lo >= 90 && hi <= 170`, never `.defaultColor`) → return `true`.
2. **Direct tool-tree line (`isDirectToolTreeLine`)**: Strip leading space/tab. If prefixed with `"└ "`, `"├ "`, `"⎿ "`, `"╰ "`, or equal to `"├"`, `"└"`, `"⎿"` → return `true` (excludes `├──` / `└──` so `tree` command output is not suppressed).
3. **Single-line thinking / tool header (`isThinkingBlockHeader`)**: Strip leading space/tab and at most one leading marker scalar (Braille spinner `U+2800...U+28FF` or `•◦‣∙·▸▾▶▼▷▽*✳✻✽✶✢●⏺`) plus whitespace to obtain `(hadMarker, body)` and `lower = body.lowercased()`:
   - Thought / thinking headers (with or without marker): `lower` is `"thought"` or starts with `"thought for "`, `"thought ("`, `"thought:"`; or starts with `"thinking"` followed by end-of-string or a character in `" .…(:-—"`; or `body` starts with `"已思考"`, `"思考中"`, `"思考过程"`, `"正在思考"` → return `true`.
   - Tool summary headers (**requires `hadMarker == true`** so normal prose is never excluded): `lower` is `"explored"` or starts with `"explored "`, `"explored("`, or starts with any of `["read ", "read(", "searched ", "searched(", "edited ", "edited(", "edit(", "ran ", "ran(", "used ", "used(", "write(", "grep(", "glob(", "bash("]` → return `true`.
4. **Vertical bar continuation line (`isThinkingBarLine` + `hasThinkingAncestor`)**:
   - `isThinkingBarLine`: strip leading space/tab; must equal `"│"` or start with `"│ "`, AND the remainder after the leading `"│"` must NOT contain `"│"` (excludes box-drawing table rows like `"│ file │ ok │"` / `"│ file │"`) and must NOT contain `"├──"` or `"└──"` (excludes `tree` non-final branch rows like `"│   ├── ..."` / `"│   └── ..."`).
   - When `isThinkingBarLine(row)` is `true`, return `hasThinkingAncestor(previousRows)`: scan `previousRows` in reverse (skip at most 2 consecutive whitespace-only lines; return `false` on shell prompt `"$ "`/`"% "`/`"❯ "`; return `true` on `isThinkingBlockHeader` or `isDirectToolTreeLine`; continue on `isThinkingBarLine` or `leadingIndent > 0`; otherwise return `false`).
5. **Multi-line thinking block lookback**: Only when `leadingIndent(row) > 0` (`" "` = +1, `"\t"` = +4) and `previousRows` is non-empty, scan `previousRows` in reverse (up to 24 preceding rows):
   - More than 2 consecutive whitespace-only lines → return `false`.
   - First non-empty line at index `idx` with `prevIndent < rowIndent`: if it matches Rule 2 or Rule 3 → return `true`; if `isThinkingBarLine(prev)` → return `hasThinkingAncestor(previousRows[..<idx])`; otherwise → return `false`.
   - Any peer/deeper line starting with `"$ "`, `"% "`, or `"❯ "` → return `false`.
   - If scan finishes without match → return `false`.

---

## 7. Session Recovery & Activity State Machine (`SessionRecovery` / `SessionActivity`)

### 7.1 Recovery States & Transitions
- **Two-tier backoff & steady keepalive schedule**:
  - Fast backoff delays: `[2, 5, 15, 30, 60]` seconds, coalesced by `host.id` (multiple tabs on one host share one read-only `SSH.probe`).
  - Steady-state low-frequency probing: once `attempt >= defaultRetryDelays.count`, recovery **never permanently gives up**; it continues lightweight coalesced probes at `steadyRetryDelay = 60` seconds (`retryPending` stays `true`) until the session resumes, the host destination changes, auth fails, or the user closes the tab.
  - Empty / platform-less probe responses (e.g. relay/NAT transient drop) are classified as `temporary = true` and MUST NOT terminate auto-reconnect.
- **Process termination (`exitCode`)**:
  - `resuming && resumeIdentityMismatch && !autoNegotiated && exitCode == 1 && kind != .plain` → `needsNegotiation = true`, `disconnected = false`.
  - Otherwise for persistent non-local sessions (`!isLocal && kind != .plain && !needsNegotiation && exitCode != 0`): mark `disconnected = true` when `exitCode` is `nil`, `255`, `129`, or `130`, OR when the last 12 non-empty terminal rows contain a transient disconnect marker (case-insensitive):
    - `"closed by remote host"`, `"Broken pipe"`, `"Connection reset"`, `"Connection timed out"`, `"Operation timed out"`, `"Connection refused"`, `"No route to host"`, `"Network is unreachable"`, `"kex_exchange_identification"`.
    - This applies even if `instance` has not finished syncing yet (`instance.isEmpty`).
  - Clean exit (`exitCode == 0`) or non-persistent `.plain` SSH → neither `disconnected` nor `retryPending`.
- **Auth / Host-Key Failure Guard**:
  - Inspect last 12 non-empty visible terminal rows. If they contain any of:
    - `"Permission denied"`
    - `"Host key verification"`
    - `"IDENTIFICATION HAS CHANGED"`
    - `"Too many authentication failures"`
  - Mark `authBlocked = true` and do **NOT** schedule auto-retry (`retryPending = false`, `reconnectAttempts = 0`). Entering the tab or returning the app to foreground MUST NOT retry while `authBlocked == true`.
- **Network Return / Wake / Enter Tab / App Foreground**:
  - **Network return / system wake**: resets `reconnectAttempts = 0`, marks non-`authBlocked` disconnected persistent tabs `retryPending = true`, cancels any sleeping timer for their `host.id`, and triggers an immediate probe.
  - **Enter disconnected tab (`reconnectOnEnter`)**: immediately resets `reconnectAttempts = 0`, marks `retryPending = true`, clears stale offline suspension if needed, cancels any sleeping timer for `host.id`, and triggers an immediate probe.
  - **App foreground (`appBecameActive`)**: debounced at `5` seconds per `host.id`; cancels sleeping timers and immediately probes all non-`authBlocked` disconnected persistent tabs.
- **Probe Match Policy**:
  - When `hasInstanceID` is true, prefer exact `id == tab.id && instance == tab.instance`, then same `id` with valid `hasInstanceID`. When `instance` is empty, match `id == tab.id && hasInstanceID`.
  - If absent → transition to `needsNegotiation = true`, `disconnected = false`, `retryPending = false` (never auto-recreate).
- **Snapshot Persistence**:
  - Storage key `openSessions.v2` (migrating from `updateSessions.v1`).
  - Downgrade protection: if `snapshot.buildNumber > currentBuild`, keep monitoring active but disable writes (`writable = false`).
  - Unavailable hosts (e.g., SSH config not yet mounted) are preserved in snapshot without duplicating once the host returns.

### 7.2 Activity & Idle Time (`SessionActivity` / `SessionIdle`)
- Running indicators (last 15 non-empty lines, case-insensitive):
  - `esc to interrupt`, `esc to cancel`, `esc to stop`, `ctrl+c to interrupt`, `按 esc 中断`, `按 esc 取消`.
- Transitions:
  - `finished(viewed: true)` → `.idle`
  - `finished(viewed: false, exited: true)` → `.unread`
  - `finished(viewed: false, exited: false)` → `.unread` if `.running`, else unchanged
  - `acknowledged`: `.unread` → `.idle`
- `SessionIdle.label(elapsed, language)` (floor minutes = `Int(max(0, elapsed) / 60)`):
  - `minutes == 0` → `tr("Just now")`
  - `hours >= 24` → `tr("Idle {0}d", [hours / 24])`
  - `hours > 0` → `tr("Idle {0}h", [hours]) + (minutes % 60 == 0 ? "" : tr(" {0}m", [minutes % 60]))`
  - else → `tr("Idle {0}m", [minutes])`
- `SessionIdle.compact(elapsed, language)`:
  - `minutes == 0` → `tr("now")`
  - `hours >= 24` → `tr("{0}d", [hours / 24])`
  - `hours > 0` → `tr("{0}h", [hours])`
  - else → `tr("{0}m", [minutes])`

---

## 8. Themes (`themes.json`) & Localization (`locales.json`)

### 8.1 Built-in Themes
- 12 built-in themes in [`themes.json`](./themes.json): 6 light (`paper`, `sand`, `github-light`, `catppuccin-latte`, `rose-pine-dawn`, `tokyo-night-day`) and 6 dark (`night`, `github-dark`, `catppuccin-mocha`, `tokyo-night`, `dracula`, `nord`).
- Each theme includes terminal `background`, `foreground`, `cursor`, `selection`, `selectedText`, 16-color ANSI `palette`, and derived UI `chrome` (`surface`, `sidebar`, `card`, `ink`, `quiet`, `accent`, `jade`, `lineOpacity`, `selectionOpacity`).
- Three built-in themes localize their display name via `localizedKey`: `雾白` (`Mist`), `暖砂` (`Sand`), `深海` (`Deep Sea`).

### 8.2 Localization (`locales.json`)
- Default language: `en` (English).
- 10 languages: `en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `de`, `fr`, `es`, `pt-BR`, `ru`.
- 498 entries keyed by exact English source string; every language maps all 498 keys.
- **Safe Template Substitution**:
  - Single left-to-right pass over the template string only — substituted argument values are **never** re-scanned (so an argument containing `"{1} %@"` stays literal).
  - For each `{` found, look for the next `}`:
    - If no `}` exists, append the remainder verbatim and stop (e.g., `"Unclosed {0"` → `"Unclosed {0"`).
    - If substring between `{` and `}` parses as a valid index into `arguments`, emit `arguments[i]` and continue after `}`.
    - Otherwise emit only the `{` character and advance by 1 character (so `"Object {key} has {0} items"` → `"Object {key} has 3 items"`, and `"Nested {{0}} test"` → `"Nested {7} test"`).
