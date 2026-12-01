#!/usr/bin/env bash
# ICON: derive the macOS app icon asset catalog from the committed 1024 master.
#
# The icon masters are committed in assets/icon/ (tempered.svg, tempered.icon,
# tempered-1024.png) and are the only source of the picture. An .xcassets AppIcon
# is not a source: it is a set of raster slots at the sizes macOS asks for, so it
# is generated here, from the raster master, and committed — the same house rule
# as the bundled Physical Layout and the protocol messages: generated artefacts
# are reproducible from a script and cannot silently go stale.
#
#   ./scripts/icon-codegen.sh           write Sources/Tempered/Resources/Assets.xcassets/AppIcon.appiconset
#   ./scripts/icon-codegen.sh --check   fail unless every macOS slot exists at the right pixel size
#
# Why --check asserts presence and dimensions, and not byte equality: PNG
# encoding is not byte-stable across macOS versions (different compressor, zlib
# and colour-profile handling), so a byte comparison would fail on a machine
# whose ImageIO is merely newer, and the gate would be turned off rather than
# trusted. What actually breaks the app is a missing slot, a slot at the wrong
# size, or a master that no longer exists — so those are what is checked, on
# every gate run.
#
# Downscaling is progressive (half at a time) because a single 1024 → 16 jump
# loses the small icon's edge: each step halves, so 16 and 32 come from a 32/64
# image rather than from a 1024 one.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

require_tool sips sips

MASTER="$REPO_ROOT/assets/icon/tempered-1024.png"
CATALOG_DIR="$REPO_ROOT/Sources/Tempered/Resources/Assets.xcassets"
ICONSET_DIR="$CATALOG_DIR/AppIcon.appiconset"

# Every slot macOS reads for an application icon, with the pixel size actool
# expects in it. Point sizes are the AppIcon idiom's 16/32/128/256/512 with their
# 1x and 2x variants.
SLOTS=(
    "icon_16x16.png:16"
    "icon_16x16@2x.png:32"
    "icon_32x32.png:32"
    "icon_32x32@2x.png:64"
    "icon_128x128.png:128"
    "icon_128x128@2x.png:256"
    "icon_256x256.png:256"
    "icon_256x256@2x.png:512"
    "icon_512x512.png:512"
    "icon_512x512@2x.png:1024"
)

contents_json() {
    cat <<'JSON'
{
  "images" : [
    {
      "filename" : "icon_16x16.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "16x16"
    },
    {
      "filename" : "icon_16x16@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "16x16"
    },
    {
      "filename" : "icon_32x32.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "32x32"
    },
    {
      "filename" : "icon_32x32@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "32x32"
    },
    {
      "filename" : "icon_128x128.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "128x128"
    },
    {
      "filename" : "icon_128x128@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "128x128"
    },
    {
      "filename" : "icon_256x256.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "256x256"
    },
    {
      "filename" : "icon_256x256@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "256x256"
    },
    {
      "filename" : "icon_512x512.png",
      "idiom" : "mac",
      "scale" : "1x",
      "size" : "512x512"
    },
    {
      "filename" : "icon_512x512@2x.png",
      "idiom" : "mac",
      "scale" : "2x",
      "size" : "512x512"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON
}

check() {
    local failures=0
    if [[ ! -f "$MASTER" ]]; then
        echo "icon: FAIL: the raster master is missing: ${MASTER#"$REPO_ROOT"/}" >&2
        exit 1
    fi
    for slot in "${SLOTS[@]}"; do
        local file="${slot%%:*}" size="${slot##*:}"
        local path="$ICONSET_DIR/$file"
        if [[ ! -f "$path" ]]; then
            echo "icon: FAIL: missing ${path#"$REPO_ROOT"/} (run ./scripts/icon-codegen.sh)" >&2
            failures=$((failures + 1))
            continue
        fi
        local width height
        width="$(sips -g pixelWidth "$path" | awk '/pixelWidth/ {print $2}')"
        height="$(sips -g pixelHeight "$path" | awk '/pixelHeight/ {print $2}')"
        if [[ "$width" != "$size" || "$height" != "$size" ]]; then
            echo "icon: FAIL: ${path#"$REPO_ROOT"/} is ${width}x${height}; the slot needs ${size}x${size}" >&2
            failures=$((failures + 1))
        fi
    done
    if (( failures > 0 )); then
        echo "icon: $failures slot problem(s)" >&2
        exit 1
    fi
    echo "==> icon passed: all 10 macOS slots present from $(basename "$MASTER") at 16…1024"
}

generate() {
    if [[ ! -f "$MASTER" ]]; then
        echo "error: the raster master is missing: ${MASTER#"$REPO_ROOT"/}" >&2
        exit 1
    fi

    mkdir -p "$ICONSET_DIR"

    # The halving chain: each step is made from half its own size, so the small
    # slots keep their edge. sips writes 8-bit PNGs from the 16-bit master, which
    # is what actool wants.
    local scratch
    scratch="$(mktemp -d)"
    # Expanded now, so the trap does not depend on a local that has gone out of
    # scope when the script exits.
    trap "rm -rf '$scratch'" EXIT

    sips -z 1024 1024 "$MASTER" --out "$scratch/1024.png" >/dev/null 2>&1
    local previous="$scratch/1024.png" half
    for half in 512 256 128 64 32 16; do
        sips -z "$half" "$half" "$previous" --out "$scratch/$half.png" >/dev/null 2>&1
        previous="$scratch/$half.png"
    done

    local slot file size
    for slot in "${SLOTS[@]}"; do
        file="${slot%%:*}" size="${slot##*:}"
        cp "$scratch/$size.png" "$ICONSET_DIR/$file"
    done

    contents_json > "$ICONSET_DIR/Contents.json"
    cat > "$CATALOG_DIR/Contents.json" <<'JSON'
{
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON

    echo "==> wrote ${ICONSET_DIR#"$REPO_ROOT"/} from ${MASTER#"$REPO_ROOT"/}"
}

case "${1:-}" in
    --check) check ;;
    "") generate ;;
    *)
        echo "usage: ${0##*/} [--check]" >&2
        exit 2
        ;;
esac
