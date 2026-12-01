#!/usr/bin/env bash
# LAYOUT CODEGEN: turn the vendored Temper devicetree into the bundled Physical Layout.
#
#   ./scripts/layout-codegen.sh           rewrite Sources/Tempered/Device/Generated
#   ./scripts/layout-codegen.sh --check   fail if the committed output is stale
#
# ---------------------------------------------------------------------------
# The pin
# ---------------------------------------------------------------------------
#   repo    AdrianBonpin/temper-case-and-config (the Temper firmware)
#   branch  prod
#   commit  f7b1b4f109fd01c37d68036bd844f8741dc9507f
#   path    boards/shields/temper/temper.dtsi
#   blob    ed964142eb5e6e48c59cd0b080f5828e003ee423
#   node    physical_layout0, display-name "Default Layout", 36 keys
#
# The dtsi is vendored verbatim under firmware/ (see firmware/README.md), not
# fetched here: regeneration is offline, CI needs no sibling firmware checkout,
# and the pin is a commit SHA that cannot move underneath a build the way a
# branch tip can. Upstream provenance, the blob hash and the verification
# recipe live in firmware/README.md.
#
# ---------------------------------------------------------------------------
# What "the declared Physical Layout" is
# ---------------------------------------------------------------------------
# ZMK's Zephyr `key_physical_attrs` binding, one cell per key:
#
#   <&key_physical_attrs w h x y r rx ry>
#
# in centi-units (100 = one key unit) and centi-degrees (1500 = 15°), with
# rx/ry the rotation origin in centi-units. The generator reads the layout
# node's `display-name` and that keys array in declaration order, and copies the
# values unmodified into `Zmk_Keymap_PhysicalLayout` — the protocol's own shape,
# so bundled and device-reported geometry are one type. Nothing here draws
# anything: the canvas ticket owns rendering. The `matrix_transform0` RC() map is
# read only as a cross-check that it and the layout still describe the same
# number of keys.
#
# scripts/layout_codegen.py is the parser and emitter; it handles the source's
# block comments, line comments, preprocessor lines and parenthesised negative
# rotations (`(-3000)`, `(-1500)` — a naive integer scan reads those as positive
# and silently mirrors the thumb keys).
#
# ---------------------------------------------------------------------------
# Determinism
# ---------------------------------------------------------------------------
# The output is a pure function of firmware/temper.dtsi: no timestamps, no
# absolute paths, no hash-ordered collections. Two runs on a clean tree are
# byte-identical, so a diff after regenerating is a real change — a moved pin, a
# source edit, or a parser bug — and never noise.
#
# --check runs in scripts/check.sh and in CI, so a source edit without a
# regeneration is a red build rather than a stale bundle.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

SOURCE_REPO="AdrianBonpin/temper-case-and-config"
SOURCE_COMMIT="f7b1b4f109fd01c37d68036bd844f8741dc9507f"
SOURCE_PATH="boards/shields/temper/temper.dtsi"

SOURCE_FILE="$REPO_ROOT/firmware/temper.dtsi"
GENERATOR="$REPO_ROOT/scripts/layout_codegen.py"
OUT_DIR="$REPO_ROOT/Sources/Tempered/Device/Generated"
OUT_FILE="$OUT_DIR/TemperLayout.swift"

usage() {
    cat <<'EOF'
LAYOUT CODEGEN: turn the vendored Temper devicetree into the bundled Physical Layout.

  ./scripts/layout-codegen.sh           rewrite Sources/Tempered/Device/Generated
  ./scripts/layout-codegen.sh --check   fail if the committed output is stale

Reads firmware/temper.dtsi and emits TemperLayout.swift. The pin, the format it
reads and the determinism guarantee are recorded in this script's header;
firmware/README.md covers the vendored source.
EOF
}

mode="generate"
case "${1:-}" in
    "") ;;
    --check) mode="check" ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown argument '$1' (try --help)" >&2; exit 2 ;;
esac

require_tool python3 "python3"
if [[ ! -f "$SOURCE_FILE" ]]; then
    echo "error: $SOURCE_FILE is missing; firmware/README.md says where it comes from" >&2
    exit 1
fi

generate_into() {
    local destination="$1"
    python3 "$GENERATOR" \
        --source "$SOURCE_FILE" \
        --repo "$SOURCE_REPO" \
        --commit "$SOURCE_COMMIT" \
        --path "$SOURCE_PATH" \
        > "$destination"
    if [[ ! -s "$destination" ]]; then
        echo "error: the generator produced no output" >&2
        exit 1
    fi
}

if [[ "$mode" == "check" ]]; then
    scratch="$(mktemp -d)"
    trap 'rm -rf "$scratch"' EXIT
    echo "==> checking the committed Physical Layout against firmware/temper.dtsi"
    generate_into "$scratch/TemperLayout.swift"
    if [[ ! -f "$OUT_FILE" ]]; then
        echo "error: ${OUT_FILE#$REPO_ROOT/} is missing; run scripts/layout-codegen.sh" >&2
        exit 1
    fi
    if ! diff -ru "$OUT_DIR" "$scratch"; then
        echo "error: the committed Physical Layout is stale; run scripts/layout-codegen.sh" >&2
        echo "       (the source is firmware/temper.dtsi — see firmware/README.md for the pin)" >&2
        exit 1
    fi
    echo "==> the committed Physical Layout is up to date"
    exit 0
fi

mkdir -p "$OUT_DIR"
scratch_file="$(mktemp)"
trap 'rm -f "$scratch_file"' EXIT
echo "==> generating the bundled Physical Layout from firmware/temper.dtsi (pin $SOURCE_COMMIT)"
generate_into "$scratch_file"
mv "$scratch_file" "$OUT_FILE"
echo "==> wrote ${OUT_FILE#$REPO_ROOT/}"
