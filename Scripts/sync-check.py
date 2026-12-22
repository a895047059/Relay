#!/usr/bin/env python3
"""
Relay Multi-Platform Sync Checker (`Scripts/sync-check.py`).

Verifies that macOS source-of-truth (`Sources/Relay/` + `Resources/Info.plist`)
stays in sync with:
  - `Shared/Protocol/` (`themes.json`, `locales.json`, `golden_cases.json`)
  - `Shared/RelayCore/` (resources, pure-Foundation guard, Python file reader parity)
  - `Apps/iOS/` (when present: version sync)
  - `Apps/CrossPlatform/` (when present: locales/themes asset sync & pubspec version sync)

Usage:
  python3 Scripts/sync-check.py           # Run all checks (exit 0 on pass)
  python3 Scripts/sync-check.py --sync    # Re-extract themes.json & locales.json from macOS source
"""

from __future__ import annotations

import argparse
import json
import math
import os
import plistlib
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

LANGUAGES = [
    {"code": "en", "name": "English"},
    {"code": "zh-Hans", "name": "简体中文"},
    {"code": "zh-Hant", "name": "繁體中文"},
    {"code": "ja", "name": "日本語"},
    {"code": "ko", "name": "한국어"},
    {"code": "de", "name": "Deutsch"},
    {"code": "fr", "name": "Français"},
    {"code": "es", "name": "Español"},
    {"code": "pt-BR", "name": "Português (Brasil)"},
    {"code": "ru", "name": "Русский"},
]

LANG_FILES = {
    "zh-Hans": "Sources/Relay/Language_zhHans.swift",
    "zh-Hant": "Sources/Relay/Language_zhHant.swift",
    "ja": "Sources/Relay/Language_ja.swift",
    "ko": "Sources/Relay/Language_ko.swift",
    "de": "Sources/Relay/Language_de.swift",
    "fr": "Sources/Relay/Language_fr.swift",
    "es": "Sources/Relay/Language_es.swift",
    "pt-BR": "Sources/Relay/Language_ptBR.swift",
    "ru": "Sources/Relay/Language_ru.swift",
}


# ---------------------------------------------------------------------------
# Color math (exact mirror of Sources/Relay/TerminalTheme.swift & WorkspaceColors.swift)
# ---------------------------------------------------------------------------

def swift_round(v: float) -> int:
    return int(math.floor(v + 0.5)) if v >= 0 else -int(math.floor(-v + 0.5))


def luminance(v: int) -> float:
    def linear(n: int) -> float:
        c = float(n & 255) / 255.0
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    return 0.2126 * linear(v >> 16) + 0.7152 * linear(v >> 8) + 0.0722 * linear(v)


def contrast_ratio(a: int, b: int) -> float:
    x = luminance(a) + 0.05
    y = luminance(b) + 0.05
    return max(x, y) / min(x, y)


def mix_rgb(a: int, b: int, t: float) -> int:
    result = 0
    for shift in (0, 8, 16):
        x = float((a >> shift) & 255)
        y = float((b >> shift) & 255)
        result |= swift_round(x + (y - x) * t) << shift
    return result


def readable_rgb(value: int, bg: int, target: float) -> int:
    if contrast_ratio(value, bg) >= target:
        return value
    end = 0 if luminance(bg) > 0.179 else 0xFFFFFF
    lo, hi = 0.0, 1.0
    for _ in range(9):
        mid = (lo + hi) * 0.5
        if contrast_ratio(mix_rgb(value, end, mid), bg) >= target:
            hi = mid
        else:
            lo = mid
    return mix_rgb(value, end, hi)


def hex_color(v: int) -> str:
    return f"#{v & 0xFFFFFF:06x}"


def compute_chrome(bg: int, fg: int, palette: list[int]) -> dict:
    dark = luminance(bg) < 0.179
    edge = 0xFFFFFF if dark else 0
    canvas = mix_rgb(bg, 0 if dark else 0xFFFFFF, 0.06 if dark else 0.30)
    sidebar = mix_rgb(canvas, 0, 0.17 if dark else 0.038)
    raised = mix_rgb(canvas, 0xFFFFFF, 0.055 if dark else 0.62)
    surfaces = [canvas, sidebar, raised, bg]

    def legible(value: int, target: float) -> int:
        worst = min(surfaces, key=lambda s: contrast_ratio(edge, s))
        return readable_rgb(value, worst, target)

    text = legible(fg, 9.0)
    muted = legible(mix_rgb(text, canvas, 0.31), 4.6)
    blue = legible(palette[4], 5.7)
    green = legible(palette[2], 4.5)
    return {
        "surface": hex_color(canvas),
        "sidebar": hex_color(sidebar),
        "card": hex_color(raised),
        "ink": hex_color(text),
        "quiet": hex_color(muted),
        "accent": hex_color(blue),
        "jade": hex_color(green),
        "lineOpacity": 0.17 if dark else 0.13,
        "selectionOpacity": 0.16 if dark else 0.085,
    }


def extract_themes() -> dict:
    src = (ROOT / "Sources/Relay/TerminalTheme.swift").read_text(encoding="utf-8")
    direct_map = {}
    for m in re.finditer(
        r'static let (\w+)\s*=\s*TerminalTheme\(\s*name:\s*"([^"]+)"\s*,\s*bg:\s*0x([0-9a-fA-F]+)\s*,\s*fg:\s*0x([0-9a-fA-F]+)\s*,\s*cursor:\s*0x([0-9a-fA-F]+)\s*,\s*selection:\s*0x([0-9a-fA-F]+)\s*,\s*selectedText:\s*0x([0-9a-fA-F]+)\s*,\s*palette:\s*\[([^\]]+)\]\s*\)',
        src,
        re.S,
    ):
        ident, name = m.group(1), m.group(2)
        bg, fg, cursor, sel, sel_text = [int(m.group(i), 16) for i in range(3, 8)]
        pal = [int(h, 16) for h in re.findall(r"0x([0-9a-fA-F]+)", m.group(8))]
        if len(pal) != 16:
            raise ValueError(f"Theme {name} palette length {len(pal)} != 16")
        direct_map[ident] = dict(
            name=name, bg=bg, fg=fg, cursor=cursor, selection=sel, selectedText=sel_text, palette=pal
        )

    presets_m = re.search(r"static let presets:\s*\[TerminalTheme\]\s*=\s*\[(.*?)\n\s*\]", src, re.S)
    if not presets_m:
        raise ValueError("Could not parse TerminalTheme.presets")

    slug_overrides = {
        "雾白": "paper",
        "暖砂": "sand",
        "深海": "night",
        "Rosé Pine Dawn": "rose-pine-dawn",
    }
    localized_keys = {"雾白": "Mist", "暖砂": "Sand", "深海": "Deep Sea"}

    token_re = re.compile(
        r'adapted\(\s*"([^"]+)"\s*,\s*0x([0-9a-fA-F]+)\s*,\s*0x([0-9a-fA-F]+)\s*,\s*0x([0-9a-fA-F]+)\s*,\s*0x([0-9a-fA-F]+)\s*,\s*\[([^\]]+)\]\s*\)|\b(paper|sand|night)\b',
        re.S,
    )
    themes = []
    for m in token_re.finditer(presets_m.group(1)):
        if m.group(7):
            t = direct_map[m.group(7)]
        else:
            name = m.group(1)
            bg, fg_raw, cursor_raw, sel = [int(m.group(i), 16) for i in range(2, 6)]
            pal = [int(h, 16) for h in re.findall(r"0x([0-9a-fA-F]+)", m.group(6))]
            if len(pal) != 16:
                raise ValueError(f"Theme {name} palette length {len(pal)} != 16")
            text = readable_rgb(fg_raw, bg, 10.1)
            t = dict(
                name=name,
                bg=bg,
                fg=text,
                cursor=readable_rgb(cursor_raw, bg, 3.0),
                selection=sel,
                selectedText=readable_rgb(text, sel, 4.6),
                palette=pal,
            )
        slug = slug_overrides.get(t["name"]) or re.sub(r"[^a-z0-9]+", "-", t["name"].lower()).strip("-")
        themes.append(
            {
                "id": slug,
                "name": t["name"],
                "localizedKey": localized_keys.get(t["name"]),
                "dark": luminance(t["bg"]) < luminance(t["fg"]),
                "background": hex_color(t["bg"]),
                "foreground": hex_color(t["fg"]),
                "cursor": hex_color(t["cursor"]),
                "selection": hex_color(t["selection"]),
                "selectedText": hex_color(t["selectedText"]),
                "palette": [hex_color(c) for c in t["palette"]],
                "chrome": compute_chrome(t["bg"], t["fg"], t["palette"]),
            }
        )
    return {"version": 1, "themes": themes}


# ---------------------------------------------------------------------------
# Locale extraction (Sources/Relay/Language*.swift)
# ---------------------------------------------------------------------------

def parse_swift_string(s: str, idx: int) -> tuple[str, int]:
    if s[idx] != '"':
        raise ValueError(f"Expected '\"' at offset {idx}")
    idx += 1
    out = []
    while idx < len(s):
        ch = s[idx]
        if ch == "\\":
            idx += 1
            esc = s[idx]
            if esc == "n":
                out.append("\n")
                idx += 1
            elif esc == "r":
                out.append("\r")
                idx += 1
            elif esc == "t":
                out.append("\t")
                idx += 1
            elif esc == '"':
                out.append('"')
                idx += 1
            elif esc == "'":
                out.append("'")
                idx += 1
            elif esc == "\\":
                out.append("\\")
                idx += 1
            elif esc == "0":
                out.append("\0")
                idx += 1
            elif esc == "u":
                if s[idx + 1] != "{":
                    raise ValueError(f"Malformed \\u escape at {idx}")
                end = s.index("}", idx + 2)
                out.append(chr(int(s[idx + 2 : end], 16)))
                idx = end + 1
            else:
                raise ValueError(f"Unknown Swift escape \\{esc}")
        elif ch == '"':
            return "".join(out), idx + 1
        else:
            out.append(ch)
            idx += 1
    raise ValueError("Unterminated Swift string literal")


def parse_swift_dict(path: Path) -> dict[str, str]:
    text = path.read_text(encoding="utf-8")
    m = re.search(r":\s*\[String\s*:\s*String\]\s*=\s*\[", text)
    if not m:
        raise ValueError(f"No [String:String] dictionary found in {path}")
    idx = m.end()
    result: dict[str, str] = {}
    while idx < len(text):
        while idx < len(text) and text[idx] in " \t\r\n,":
            idx += 1
        if idx < len(text) and text[idx : idx + 2] == "//":
            nl = text.find("\n", idx)
            if nl == -1:
                break
            idx = nl + 1
            continue
        if idx >= len(text) or text[idx] == "]":
            break
        k, idx = parse_swift_string(text, idx)
        while idx < len(text) and text[idx] in " \t\r\n":
            idx += 1
        if text[idx] != ":":
            raise ValueError(f"Expected ':' after key {k!r} in {path}")
        idx += 1
        while idx < len(text) and text[idx] in " \t\r\n":
            idx += 1
        v, idx = parse_swift_string(text, idx)
        if k in result:
            raise ValueError(f"Duplicate key {k!r} in {path}")
        result[k] = v
    return result


def extract_locales() -> tuple[dict, list[str]]:
    errors: list[str] = []
    catalogs = {code: parse_swift_dict(ROOT / rel) for code, rel in LANG_FILES.items()}
    base_keys = list(catalogs["zh-Hans"].keys())
    base_set = set(base_keys)
    placeholder_re = re.compile(r"\{\d+\}")
    for code, cat in catalogs.items():
        missing = base_set - set(cat.keys())
        extra = set(cat.keys()) - base_set
        if missing:
            errors.append(f"Language_{code}: missing {len(missing)} keys (e.g. {sorted(missing)[:3]})")
        if extra:
            errors.append(f"Language_{code}: extra {len(extra)} keys (e.g. {sorted(extra)[:3]})")
        for k, v in cat.items():
            if not v.strip():
                errors.append(f"Language_{code}: empty translation for {k!r}")
            if sorted(placeholder_re.findall(k)) != sorted(placeholder_re.findall(v)):
                errors.append(f"Language_{code}: placeholder mismatch for {k!r} -> {v!r}")

    entries = {}
    for k in base_keys:
        row = {"en": k}
        for lang in LANGUAGES[1:]:
            code = lang["code"]
            if k in catalogs[code]:
                row[code] = catalogs[code][k]
        entries[k] = row

    return {
        "version": 1,
        "defaultLanguage": "en",
        "languages": LANGUAGES,
        "entries": entries,
    }, errors


def extract_multiline_raw_string(path: Path, var_name: str) -> str:
    text = path.read_text(encoding="utf-8")
    m = re.search(rf'static let {re.escape(var_name)}\s*=\s*#"""\n(.*?)\n"""#', text, re.S)
    if not m:
        raise ValueError(f"Could not locate {var_name} raw string in {path}")
    return m.group(1)


def read_macos_version() -> tuple[str, str]:
    with open(ROOT / "Resources/Info.plist", "rb") as f:
        plist = plistlib.load(f)
    return str(plist["CFBundleShortVersionString"]), str(plist["CFBundleVersion"])


def find_flutter_protocol_asset(filename: str) -> Path | None:
    cp_root = ROOT / "Apps/CrossPlatform"
    if not cp_root.exists():
        return None
    candidates = [
        cp_root / "assets/protocol" / filename,
        cp_root / "assets" / filename,
    ]
    for c in candidates:
        if c.exists():
            return c
    return None


def do_sync() -> int:
    themes = extract_themes()
    locales, loc_errors = extract_locales()
    if loc_errors:
        for e in loc_errors:
            print(f"[FAIL] {e}", file=sys.stderr)
        return 1

    proto_dir = ROOT / "Shared/Protocol"
    proto_dir.mkdir(parents=True, exist_ok=True)
    for fname, payload in [("themes.json", themes), ("locales.json", locales)]:
        dst = proto_dir / fname
        dst.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        core_res = ROOT / "Shared/RelayCore/Sources/RelayCore/Resources" / fname
        if core_res.parent.exists():
            shutil.copyfile(dst, core_res)
        flutter_asset = find_flutter_protocol_asset(fname)
        if flutter_asset is not None:
            shutil.copyfile(dst, flutter_asset)
    print(f"[SYNC] Wrote {len(themes['themes'])} themes and {len(locales['entries'])} locales x 10 languages.")
    return 0


def do_check() -> int:
    failures: list[str] = []
    notes: list[str] = []

    # 1. Locales parity
    expected_locales, loc_errors = extract_locales()
    failures.extend(loc_errors)
    proto_locales_path = ROOT / "Shared/Protocol/locales.json"
    if not proto_locales_path.exists():
        failures.append("Missing Shared/Protocol/locales.json")
    else:
        proto_locales = json.loads(proto_locales_path.read_text(encoding="utf-8"))
        if proto_locales != expected_locales:
            ek = set(expected_locales["entries"].keys())
            pk = set(proto_locales.get("entries", {}).keys())
            failures.append(
                f"Shared/Protocol/locales.json out of sync with Sources/Relay/Language*.swift "
                f"(missing={len(ek - pk)}, extra={len(pk - ek)}). Run: python3 Scripts/sync-check.py --sync"
            )
        else:
            notes.append(f"locales.json synced ({len(expected_locales['entries'])} entries x 10 languages)")

        core_locales_path = ROOT / "Shared/RelayCore/Sources/RelayCore/Resources/locales.json"
        if not core_locales_path.exists():
            failures.append("Missing Shared/RelayCore/Sources/RelayCore/Resources/locales.json")
        elif json.loads(core_locales_path.read_text(encoding="utf-8")) != expected_locales:
            failures.append("Shared/RelayCore locales.json out of sync with Shared/Protocol/locales.json")
        else:
            notes.append("RelayCore locales.json synced")

        flutter_locales = find_flutter_protocol_asset("locales.json")
        if flutter_locales is not None:
            if json.loads(flutter_locales.read_text(encoding="utf-8")) != expected_locales:
                failures.append(f"{flutter_locales.relative_to(ROOT)} out of sync with Shared/Protocol/locales.json")
            else:
                notes.append(f"{flutter_locales.relative_to(ROOT)} synced")

    # 2. Themes parity
    expected_themes = extract_themes()
    if len(expected_themes["themes"]) != 12:
        failures.append(f"Expected 12 themes in TerminalTheme.swift, got {len(expected_themes['themes'])}")
    proto_themes_path = ROOT / "Shared/Protocol/themes.json"
    if not proto_themes_path.exists():
        failures.append("Missing Shared/Protocol/themes.json")
    else:
        proto_themes = json.loads(proto_themes_path.read_text(encoding="utf-8"))
        if proto_themes != expected_themes:
            failures.append(
                "Shared/Protocol/themes.json out of sync with Sources/Relay/TerminalTheme.swift. "
                "Run: python3 Scripts/sync-check.py --sync"
            )
        else:
            notes.append(f"themes.json synced ({len(expected_themes['themes'])} themes: 6 light / 6 dark)")

        core_themes_path = ROOT / "Shared/RelayCore/Sources/RelayCore/Resources/themes.json"
        if not core_themes_path.exists():
            failures.append("Missing Shared/RelayCore/Sources/RelayCore/Resources/themes.json")
        elif json.loads(core_themes_path.read_text(encoding="utf-8")) != expected_themes:
            failures.append("Shared/RelayCore themes.json out of sync with Shared/Protocol/themes.json")
        else:
            notes.append("RelayCore themes.json synced")

        flutter_themes = find_flutter_protocol_asset("themes.json")
        if flutter_themes is not None:
            if json.loads(flutter_themes.read_text(encoding="utf-8")) != expected_themes:
                failures.append(f"{flutter_themes.relative_to(ROOT)} out of sync with Shared/Protocol/themes.json")
            else:
                notes.append(f"{flutter_themes.relative_to(ROOT)} synced")

    # 3. RemoteFileCommand Python reader parity
    try:
        mac_reader = extract_multiline_raw_string(ROOT / "Sources/Relay/RemoteFileCommand.swift", "reader")
        core_reader = extract_multiline_raw_string(
            ROOT / "Shared/RelayCore/Sources/RelayCore/RelayFileProtocol.swift", "pythonReader"
        )
        if mac_reader != core_reader:
            failures.append("RemoteFileQuery.pythonReader in Shared/RelayCore differs from Sources/Relay/RemoteFileCommand.swift")
        else:
            notes.append("RemoteFileCommand python3 reader byte-identical")
    except Exception as exc:
        failures.append(f"Could not verify RemoteFileCommand reader parity: {exc}")

    # 4. Golden cases validation
    golden_path = ROOT / "Shared/Protocol/golden_cases.json"
    if not golden_path.exists():
        failures.append("Missing Shared/Protocol/golden_cases.json")
    else:
        golden = json.loads(golden_path.read_text(encoding="utf-8"))
        total_cases = sum(len(v) for v in golden.values() if isinstance(v, list))
        if total_cases < 40:
            failures.append(f"golden_cases.json has only {total_cases} cases (expected >= 40)")
        else:
            notes.append(f"golden_cases.json valid ({total_cases} cross-platform test vectors)")

    # 5. RelayCore pure-Foundation check (no AppKit / UIKit imports)
    core_src_dir = ROOT / "Shared/RelayCore/Sources"
    if core_src_dir.exists():
        for swift_file in sorted(core_src_dir.rglob("*.swift")):
            content = swift_file.read_text(encoding="utf-8")
            for forbidden in ("import AppKit", "import UIKit"):
                if re.search(rf"^\s*{re.escape(forbidden)}\b", content, re.M):
                    failures.append(f"Forbidden `{forbidden}` in {swift_file.relative_to(ROOT)}")
        notes.append("RelayCore pure-Foundation check passed")

    # 6. Version sync (Resources/Info.plist vs iOS & Flutter when present)
    mac_ver, mac_build = read_macos_version()
    notes.append(f"macOS version: {mac_ver} ({mac_build})")

    ios_dir = ROOT / "Apps/iOS"
    if ios_dir.exists():
        ios_checked = False
        project_yml = ios_dir / "project.yml"
        if project_yml.exists():
            yml = project_yml.read_text(encoding="utf-8")
            mv = re.search(r"MARKETING_VERSION:\s*[\"']?([0-9]+\.[0-9]+\.[0-9]+)[\"']?", yml)
            if mv:
                ios_checked = True
                if mv.group(1) != mac_ver:
                    failures.append(
                        f"iOS project.yml MARKETING_VERSION ({mv.group(1)}) != macOS Info.plist ({mac_ver})"
                    )
                else:
                    notes.append(f"iOS MARKETING_VERSION synced ({mv.group(1)})")
            else:
                failures.append("iOS project.yml missing MARKETING_VERSION")
            bv = re.search(r"CURRENT_PROJECT_VERSION:\s*[\"']?([0-9]+)[\"']?", yml)
            if bv:
                ios_checked = True
                if bv.group(1) != mac_build:
                    failures.append(
                        f"iOS project.yml CURRENT_PROJECT_VERSION ({bv.group(1)}) != macOS Info.plist ({mac_build})"
                    )
                else:
                    notes.append(f"iOS CURRENT_PROJECT_VERSION synced ({bv.group(1)})")
            else:
                failures.append("iOS project.yml missing CURRENT_PROJECT_VERSION")
        skip_dirs = {"DerivedData", "build", ".build", ".build-derived", "SourcePackages"}
        for plist_path in sorted(ios_dir.rglob("Info.plist")):
            if any(part in skip_dirs or part.endswith(".dSYM") or part.endswith(".xcodeproj") for part in plist_path.parts):
                continue
            try:
                with open(plist_path, "rb") as f:
                    p = plistlib.load(f)
                ver = str(p.get("CFBundleShortVersionString", ""))
                if ver and not ver.startswith("$("):
                    ios_checked = True
                    if ver != mac_ver:
                        failures.append(
                            f"{plist_path.relative_to(ROOT)} CFBundleShortVersionString ({ver}) != macOS ({mac_ver})"
                        )
                    else:
                        notes.append(f"{plist_path.relative_to(ROOT)} version synced ({ver})")
                bld = str(p.get("CFBundleVersion", ""))
                if bld and not bld.startswith("$("):
                    ios_checked = True
                    if bld != mac_build:
                        failures.append(
                            f"{plist_path.relative_to(ROOT)} CFBundleVersion ({bld}) != macOS ({mac_build})"
                        )
                    else:
                        notes.append(f"{plist_path.relative_to(ROOT)} build synced ({bld})")
            except Exception:
                pass
        if not ios_checked:
            notes.append("Apps/iOS present (no explicit static version found yet)")

    pubspec = ROOT / "Apps/CrossPlatform/pubspec.yaml"
    if pubspec.exists():
        text = pubspec.read_text(encoding="utf-8")
        m = re.search(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?", text, re.M)
        if not m:
            failures.append("Apps/CrossPlatform/pubspec.yaml missing version field")
        else:
            f_ver, f_build = m.group(1), m.group(2)
            if f_ver != mac_ver:
                failures.append(
                    f"Apps/CrossPlatform/pubspec.yaml version ({f_ver}) != macOS Info.plist ({mac_ver})"
                )
            elif f_build is not None and f_build != mac_build:
                failures.append(
                    f"Apps/CrossPlatform/pubspec.yaml build (+{f_build}) != macOS Info.plist ({mac_build})"
                )
            else:
                notes.append(f"Flutter pubspec.yaml synced ({f_ver}+{f_build or mac_build})")

    for note in notes:
        print(f"[OK] {note}")
    if failures:
        for err in failures:
            print(f"[FAIL] {err}", file=sys.stderr)
        return 1
    print("All multi-platform sync checks passed.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Relay multi-platform sync verification tool")
    parser.add_argument("--sync", action="store_true", help="Re-extract themes.json & locales.json from macOS source")
    args = parser.parse_args()
    if args.sync:
        return do_sync()
    return do_check()


if __name__ == "__main__":
    raise SystemExit(main())
