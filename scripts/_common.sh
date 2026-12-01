#!/usr/bin/env bash
# Shared configuration for Tempered's gate scripts. Sourced, never executed.
#
# Every gate is one script, run from anywhere:
#   scripts/generate.sh  SETUP      regenerate Tempered.xcodeproj from project.yml
#   scripts/build.sh     TYPECHECK  compile the app (and both test bundles)
#   scripts/test.sh      TEST       unit tests (TemperedTests)
#   scripts/ui-test.sh   E2E        XCUITest placeholder (needs a GUI session)
#   scripts/check.sh     all of SETUP + BUILD + TEST
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$REPO_ROOT/Tempered.xcodeproj"
SCHEME="Tempered"
CONFIG="${CONFIG:-Debug}"
DERIVED_DATA="${DERIVED_DATA:-$REPO_ROOT/.build/DerivedData}"
DESTINATION="${DESTINATION:-platform=macOS}"

require_tool() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "error: '$1' not found on PATH (install with: brew install $2)" >&2
        exit 1
    fi
}

require_project() {
    if [[ ! -d "$PROJECT" ]]; then
        echo "error: $PROJECT is missing; run scripts/generate.sh first" >&2
        exit 1
    fi
}

xcodebuild_run() {
    xcodebuild \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -destination "$DESTINATION" \
        -derivedDataPath "$DERIVED_DATA" \
        "$@"
}
