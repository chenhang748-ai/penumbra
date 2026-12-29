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

export SCHEME="${SCHEME:-Cyanide}"
if [ "$SCHEME" = "CyanideVPhone" ]; then
    export CONFIG="${CONFIG:-VPhone Debug}"
else
    export CONFIG="${CONFIG:-Release}"
fi
export SDK="${SDK:-iphoneos}"
export ARCHS="${ARCHS:-arm64e}"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-16.0}"

# scripts/build.sh owns the one missing-resource check so direct CI builds and
# this Release wrapper cannot recurse or generate twice. An existing resource
# (including release.sh's pending entry or a local custom file) is preserved.
"$ROOT/scripts/build.sh"

# --- A19JB CI: bundle the exact-build 24B156 kernelcache + provide Cyanide.ipa ---
KC="$ROOT/ci/kernelcache"
if [ -f "$KC" ]; then
    shopt -s nullglob
    for IPA in "$ROOT"/build/Penumbra-*.ipa; do
        [ -f "$IPA" ] || continue
        STAGE="$(mktemp -d -t cyanide-kc)"
        unzip -q "$IPA" -d "$STAGE"
        cp "$KC" "$STAGE/Payload/Cyanide.app/kernelcache"
        rm -f "$IPA"
        ( cd "$STAGE" && zip -qry "$IPA" Payload )
        rm -rf "$STAGE"
        echo "==> injected 24B156 kernelcache into $IPA"
    done
    shopt -u nullglob
fi
if [ -f "$ROOT/build/Penumbra.ipa" ]; then
    rm -f "$ROOT/build/Cyanide.ipa"
    cp -L "$ROOT/build/Penumbra.ipa" "$ROOT/build/Cyanide.ipa"
    echo "==> copied build/Cyanide.ipa for alternate CI artifact paths"
fi
