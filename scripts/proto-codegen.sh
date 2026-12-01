#!/usr/bin/env bash
# PROTOCOL CODEGEN: turn the pinned ZMK Studio protos into committed Swift types.
#
#   ./scripts/proto-codegen.sh           rewrite Sources/Tempered/Protocol/Generated
#   ./scripts/proto-codegen.sh --check   fail if the committed output is stale
#
# ---------------------------------------------------------------------------
# The pin
# ---------------------------------------------------------------------------
#   repo    danielsvane/zmk-studio-messages (the @customkeyboards fork the
#           Temper firmware builds; it carries upstream zmkfirmware's messages
#           plus the fork's combos and custom-behaviour extensions)
#   branch  customkeyboards
#   commit  d06625ce4a13e72d949f987b765145acafd9e15b
#   root    proto/zmk          (protos import each other by bare name, so
#                               `protoc -I proto/zmk` is required)
#
# The protos are vendored verbatim under proto/zmk (see proto/README.md), not
# fetched here: regeneration is offline, and the pin is a commit SHA that cannot
# move under a build the way a branch tip can. Upstream provenance, blob hashes
# and the vendoring rationale live in proto/README.md.
#
# ---------------------------------------------------------------------------
# Toolchain, and the SwiftProtobuf compatibility decision
# ---------------------------------------------------------------------------
#   * The Swift generator must be `protoc-gen-swift` **1.41.0**, built from the
#     pinned tag apple/swift-protobuf@1.41.0. SwiftProtobuf's generated code is
#     only supported against the matching runtime, and 1.41.0 is the runtime the
#     spec names; project.yml pins the same version with `exactVersion`. The two
#     move together or not at all — do not bump SwiftProtobuf past 1.41.0
#     without regenerating these messages and saying so.
#   * `protoc` itself is only the driver: it parses the .proto files and hands
#     the plugin a descriptor. 36.2 (libprotoc 36.2) produced the committed
#     output; a different protoc that accepts these proto3 files yields the same
#     descriptor, and the generated header records neither version. The plugin
#     is the part that must stay pinned.
#
# Build the pinned generator once (no release binaries are published for it):
#
#   git clone --depth 1 --branch 1.41.0 https://github.com/apple/swift-protobuf.git
#   cd swift-protobuf && swift build -c release --product protoc-gen-swift
#   export PATH="$PWD/.build/release:$PATH"
#
# ---------------------------------------------------------------------------
# Determinism
# ---------------------------------------------------------------------------
# The output is a pure function of the vendored .proto files and the plugin
# version: no timestamps, no absolute paths, no hash-ordered dictionaries. The
# generated header names the .proto by basename only, so two runs on a clean
# tree are byte-identical — `--check` (and running this twice) proves it.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

SWIFT_PROTOBUF_VERSION="1.41.0"
PROTO_ROOT="$REPO_ROOT/proto/zmk"
OUT_DIR="$REPO_ROOT/Sources/Tempered/Protocol/Generated"

# Exactly the files protoc-gen-swift must produce: core, behaviors and keymap
# (upstream), meta and studio (the envelope), combos (fork).
EXPECTED_FILES=(
    behaviors.pb.swift
    combos.pb.swift
    core.pb.swift
    keymap.pb.swift
    meta.pb.swift
    studio.pb.swift
)

usage() {
    cat <<'EOF'
PROTOCOL CODEGEN: turn the pinned ZMK Studio protos into committed Swift types.

  ./scripts/proto-codegen.sh           rewrite Sources/Tempered/Protocol/Generated
  ./scripts/proto-codegen.sh --check   fail if the committed output is stale

The pin, required protoc-gen-swift version and determinism guarantee are
recorded in this script's header; proto/README.md covers the vendored protos.
EOF
}

mode="generate"
case "${1:-}" in
    "") ;;
    --check) mode="check" ;;
    -h|--help) usage; exit 0 ;;
    *) echo "error: unknown argument '$1' (try --help)" >&2; exit 2 ;;
esac

require_tool protoc "protobuf"
if ! command -v protoc-gen-swift >/dev/null 2>&1; then
    cat >&2 <<EOF
error: 'protoc-gen-swift' not found on PATH.

The committed messages are generated with protoc-gen-swift $SWIFT_PROTOBUF_VERSION;
build the pinned generator and put it on PATH:

  git clone --depth 1 --branch $SWIFT_PROTOBUF_VERSION https://github.com/apple/swift-protobuf.git
  cd swift-protobuf && swift build -c release --product protoc-gen-swift
  export PATH="\$PWD/.build/release:\$PATH"
EOF
    exit 1
fi

plugin_version="$(protoc-gen-swift --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
if [[ "$plugin_version" != "$SWIFT_PROTOBUF_VERSION" ]]; then
    echo "error: protoc-gen-swift is ${plugin_version:-unknown}, expected exactly $SWIFT_PROTOBUF_VERSION" >&2
    echo "       (see the toolchain note in ${BASH_SOURCE[0]##*/})" >&2
    exit 1
fi

proto_files=("$PROTO_ROOT"/*.proto)
if [[ ${#proto_files[@]} -eq 0 ]]; then
    echo "error: no .proto files under $PROTO_ROOT; proto/README.md explains what belongs there" >&2
    exit 1
fi

generate_into() {
    local destination="$1"
    rm -rf "$destination"
    mkdir -p "$destination"
    # Include root is proto/zmk: the protos import each other by bare name.
    protoc \
        --proto_path="$PROTO_ROOT" \
        --swift_out="$destination" \
        "${proto_files[@]}"
    for file in "${EXPECTED_FILES[@]}"; do
        if [[ ! -f "$destination/$file" ]]; then
            echo "error: protoc-gen-swift did not produce $file" >&2
            exit 1
        fi
    done
}

if [[ "$mode" == "check" ]]; then
    scratch="$(mktemp -d)"
    trap 'rm -rf "$scratch"' EXIT
    echo "==> checking committed protocol messages against proto/zmk"
    generate_into "$scratch"
    if ! diff -ru "$OUT_DIR" "$scratch"; then
        echo "error: committed protocol messages are stale; run scripts/proto-codegen.sh" >&2
        exit 1
    fi
    echo "==> committed protocol messages are up to date"
    exit 0
fi

echo "==> protoc $SWIFT_PROTOBUF_VERSION (protoc $(protoc --version | awk '{print $2}'))"
echo "==> generating Swift messages from proto/zmk (pin d06625ce4a13e72d949f987b765145acafd9e15b)"
generate_into "$OUT_DIR"
echo "==> wrote ${#EXPECTED_FILES[@]} message files to ${OUT_DIR#$REPO_ROOT/}"
