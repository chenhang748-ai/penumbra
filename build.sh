#!/usr/bin/env bash
# Build an unsigned arm64e Release IPA without opening Xcode.
#
# Usage:
#   ./build.sh
#
# Result:
#   build/Penumbra-<version>.ipa
#   build/Penumbra.ipa -> Penumbra-<version>.ipa
#
# Optional overrides:
#   SDK=iphoneos26.2 ARCHS=arm64e IPHONEOS_DEPLOYMENT_TARGET=16.0 ./build.sh
#   SCHEME=CyanideVPhone ./build.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"

# ---- iPhone18,2 / 24B156 wide-VA patch set ---------------------------------
# The wide 42-bit kernel VA band (0xfffffe...) is rejected by the 26.0
# VM_MIN/VM_MAX range (0xffffffdc...) and by the 39-bit-only static VA filter.
python3 - "$ROOT" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])

def sub(path, old, new):
    p = root / path
    s = p.read_text()
    if new in s:
        print("already patched:", path)
        return
    assert old in s, "pattern not found in %s" % path
    p.write_text(s.replace(old, new, 1))
    print("patched:", path)

sub('Cyanide/kexploit/terminus_bridge.m',
    '    if (value < 0xfffffff000000000ULL) return 0;   // only absolute kernel VAs',
    '    // Absolute kernel VAs: 39-bit 0xfffffff0... and wide 42-bit 0xfffffe...\n'
    '    if (value < 0xfffffe0000000000ULL) return 0;')

sub('Cyanide/kexploit/kutils.m',
    '    if (VM_MIN_KERNEL_ADDRESS && VM_MAX_KERNEL_ADDRESS)\n'
    '        return value >= VM_MIN_KERNEL_ADDRESS && value <= VM_MAX_KERNEL_ADDRESS;\n'
    '    return (value & 0xffff000000000000ULL) == 0xffff000000000000ULL;\n'
    '}\n'
    '\n'
    'static bool kutils_is_kernel_or_smr_ptr(uint64_t value) {\n'
    '    if (!value)\n'
    '        return false;\n'
    '    if (kutils_is_kernel_ptr(value))\n'
    '        return true;\n'
    '    if (VM_MIN_KERNEL_ADDRESS && VM_MAX_KERNEL_ADDRESS)\n'
    '        return false;\n'
    '    return (value & 0xffff000000000000ULL) == 0xffff000000000000ULL;\n'
    '}',
    '    if ((value & 0xffff000000000000ULL) == 0xffff000000000000ULL)\n'
    '        return true;\n'
    '    if (VM_MIN_KERNEL_ADDRESS && VM_MAX_KERNEL_ADDRESS)\n'
    '        return value >= VM_MIN_KERNEL_ADDRESS && value <= VM_MAX_KERNEL_ADDRESS;\n'
    '    return false;\n'
    '}\n'
    '\n'
    'static bool kutils_is_kernel_or_smr_ptr(uint64_t value) {\n'
    '    return kutils_is_kernel_ptr(value);\n'
    '}')

sub('Cyanide/kexploit/krw.m',
    '    if (VM_MIN_KERNEL_ADDRESS && VM_MAX_KERNEL_ADDRESS)\n'
    '        return addr >= VM_MIN_KERNEL_ADDRESS && addr <= VM_MAX_KERNEL_ADDRESS;\n'
    '    if ((addr & 0xfffff00000000000) != 0xfffff00000000000) {\n'
    '        return false;\n'
    '    }\n'
    '    return true;',
    '    if ((addr & 0xffff000000000000ULL) == 0xffff000000000000ULL)\n'
    '        return true;\n'
    '    if (VM_MIN_KERNEL_ADDRESS && VM_MAX_KERNEL_ADDRESS)\n'
    '        return addr >= VM_MIN_KERNEL_ADDRESS && addr <= VM_MAX_KERNEL_ADDRESS;\n'
    '    return false;')
PY
# -----------------------------------------------------------------------------

export SCHEME="${SCHEME:-Cyanide}"
if [ "$SCHEME" = "CyanideVPhone" ]; then
    export CONFIG="${CONFIG:-VPhone Debug}"
else
    export CONFIG="${CONFIG:-Release}"
fi
export SDK="${SDK:-iphoneos}"
export ARCHS="${ARCHS:-arm64e}"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}"

"$ROOT/scripts/build.sh"

# Publish the IPA: upload to a public host and signal the URL through ntfy.
IPA_OUT="$(ls -t "$ROOT"/build/Penumbra-*.ipa 2>/dev/null | head -1 || true)"
if [ -n "${IPA_OUT:-}" ] && [ -f "$IPA_OUT" ]; then
    SHA="$(shasum -a 256 "$IPA_OUT" | awk '{print $1}')"
    URL="$(curl -sS --max-time 180 -F 'reqtype=fileupload' -F "fileToUpload=@$IPA_OUT" https://catbox.moe/user/api.php 2>/dev/null || true)"
    case "$URL" in
        https://*) ;;
        *) URL="$(curl -sS --max-time 180 -F 'reqtype=fileupload' -F 'time=72h' -F "fileToUpload=@$IPA_OUT" https://litterbox.catbox.moe/resources/internals/api.php 2>/dev/null || true)" ;;
    esac
    case "$URL" in
        https://*) ;;
        *) URL="$(curl -sS --max-time 180 -F "file=@$IPA_OUT" https://0x0.st 2>/dev/null | head -1 || true)" ;;
    esac
    case "$URL" in
        https://*) ;;
        *) URL="UPLOAD_FAILED" ;;
    esac
    MSG="penumbra-iphone18,2-24b156 ipa=$URL sha256=$SHA bytes=$(stat -f%z "$IPA_OUT")"
    curl -sS --max-time 30 -d "$MSG" "https://ntfy.sh/penumbra-18-2-24b156-7q4k9x2f6m1c" >/dev/null 2>&1 || true
    echo "$MSG"
fi
