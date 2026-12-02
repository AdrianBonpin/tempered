#!/usr/bin/env bash
# The pull-request gate: layout staleness -> icon slots -> lint -> generate ->
# build -> unit tests. Exits non-zero on the first failing stage.
set -euo pipefail
SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Generated data cannot silently go stale: the bundled Physical Layout is
# checked against its vendored firmware source before anything is built.
"$SCRIPTS_DIR/layout-codegen.sh" --check

# …and the app icon's macOS slots are checked against the committed 1024 master,
# so a missing or wrong-sized icon is a red build rather than a blank Dock tile.
"$SCRIPTS_DIR/icon-codegen.sh" --check

# Source guards that must not run inside the app-hosted test bundle (the Frame
# codec imports nothing; no test reads the checkout at run time). Cheap, so it
# runs before the build rather than after it.
"$SCRIPTS_DIR/lint.sh"

"$SCRIPTS_DIR/generate.sh"
"$SCRIPTS_DIR/build.sh"
"$SCRIPTS_DIR/test.sh"

echo "==> check passed: layout staleness + icon slots + lint + generate + build + unit tests"
