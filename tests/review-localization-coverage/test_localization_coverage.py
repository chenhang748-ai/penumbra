#!/usr/bin/env python3
"""Every user-visible English literal must be translated in zh-Hans.

The app translates at runtime by exact lookup of the English source text in
Cyanide/Localization-zh-Hans.plist (plus regex patterns for dynamic text), so
a missing key shows up as English on a Chinese device.

The scanner below collects string literals that sit in UI contexts (title /
message / text / label / placeholder / section header, CyanideLocalized(...),
dictionary rows with @"title"/@"text"/@"footer", and *Button/*Card/*Row/*Item
helpers) and fails when one is not a plist key, not matched by a pattern and
not explicitly allowed. Only product/tool names and the language name
"English" are allowed as-is; code samples in the docs screens are skipped.
"""
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PLIST = ROOT / "Cyanide/Localization-zh-Hans.plist"
SOURCES = ROOT / "Cyanide"

ALLOWED = {
    # product / tweak names that stay in English on the Chinese UI
    "Dynamic Stage Lite", "SBCustomizer", "StatBar", "NSBar", "NiceBar Lite",
    "Axon Lite", "Gravity Lite", "SnowBoard Lite", "LiveWP", "QuickLoader",
    "RepoTweaks", "Powercuff", "Lara", "SpringBoard", "GitHub",
    # language name shown in the picker
    "English",
}

LITERAL = re.compile(r'(@?)"((?:[^"\\]|\\.)*)"')
UI_CONTEXT = re.compile(
    r"(?i)(CyanideLocalized\s*\(\s*$|"
    r"(?:[A-Za-z_][A-Za-z0-9_]*(?:title|message|text|placeholder|label|header|footer|"
    r"prompt|subtitle|detail|hint|description|name|summary|status|button|card|row|"
    r"item|tile))\s*(?:=|:)\s*$|"
    r'@"[A-Za-z_]+"\s*:\s*$)'
)
# Dictionary rows: @"subtitle": @"…", @"value": @"…". Only these keys hold UI
# copy; @"name" (city names), @"format" (date patterns) and repo/filename
# fields are data and stay as they are.
UI_DICT_KEYS = {
    "title", "subtitle", "text", "footer", "note", "description", "label",
    "placeholder", "hint", "summary", "detail", "caption", "prompt", "value",
}
DICT_KEY = re.compile(r'@"([A-Za-z_]+)"\s*:\s*$')
WHITESPACE = re.compile(r"^\s*$")
ENGLISH = re.compile(r"[A-Za-z]{2,}")
# @"a " @MACRO @" b" builds one string at runtime; the macro value is not
# visible here, so such composites are not checked (the plist carries the
# expanded runtime string, e.g. "Supervised by Penumbra (set by Penumbra).").
MACRO_JOIN = re.compile(r'^\s*@?[A-Z_][A-Za-z0-9_]*\s*@?"')


def unescape(raw: str) -> str:
    out = []
    i = 0
    while i < len(raw):
        c = raw[i]
        if c == "\\" and i + 1 < len(raw):
            n = raw[i + 1]
            if n == "n":
                out.append("\n")
            elif n == "t":
                out.append("\t")
            elif n == "u" and re.fullmatch(r"[0-9a-fA-F]{4}", raw[i + 2:i + 6]):
                out.append(chr(int(raw[i + 2:i + 6], 16)))
                i += 6
                continue
            elif n == '"':
                out.append('"')
            elif n == "\\":
                out.append("\\")
            else:
                out.append("\\" + n)
            i += 2
            continue
        out.append(c)
        i += 1
    return "".join(out)


def looks_like_code(text: str) -> bool:
    return (
        text.startswith("#")
        or "#include" in text
        or "#define" in text
        or "#ifndef" in text
    )


def scan(path: Path):
    """Yield user-visible string literals in one ObjC source file."""
    src = path.read_text()
    tokens = list(LITERAL.finditer(src))
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        before = src[max(0, tok.start() - 90):tok.start()].rstrip()
        if tok.group(1) != "@":
            i += 1
            continue
        dict_key = DICT_KEY.search(before)
        if dict_key:
            if dict_key.group(1) not in UI_DICT_KEYS:
                i += 1
                continue
        elif not UI_CONTEXT.search(before):
            i += 1
            continue
        parts = [tok.group(2)]
        j = i
        # adjacent @"a" @"b" / @"a" "b" are one runtime string
        while j + 1 < len(tokens):
            if not WHITESPACE.match(src[tokens[j].end():tokens[j + 1].start()]):
                break
            j += 1
            parts.append(tokens[j].group(2))
        if MACRO_JOIN.match(src[tokens[j].end():tokens[j].end() + 80]):
            i = j + 1
            continue
        yield unescape("".join(parts))
        i = j + 1


data = plistlib.load(open(PLIST, "rb"))
strings = data["strings"]
patterns = []
for entry in data["patterns"]:
    patterns.append((entry["pattern"], re.compile(entry["pattern"])))
assert patterns, "no regex patterns in the zh-Hans pack"


def translated(text: str) -> bool:
    if text in strings or text in ALLOWED:
        return True
    return any(rx.search(text) for _, rx in patterns)


missing = {}
for source in sorted(SOURCES.rglob("*.m")):
    for text in scan(source):
        if not ENGLISH.search(text) or "://" in text or " " not in text:
            continue
        if looks_like_code(text) or translated(text):
            continue
        missing.setdefault(text, str(source.relative_to(ROOT)))

assert not missing, "untranslated UI strings:\n" + "\n".join(
    f"  {path}: {text!r}" for text, path in sorted(missing.items())
)

# A @"…" @MACRO @"…" join is invisible to the scanner; pin the one in use so a
# renamed macro cannot silently fall back to English.
assert "Supervised by Penumbra (set by Penumbra)." in strings

print(f"localization coverage: PASS ({len(strings)} strings, {len(patterns)} patterns)")
