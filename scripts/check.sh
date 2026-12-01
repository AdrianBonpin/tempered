#!/usr/bin/env bash
# The pull-request gate: layout staleness -> generate -> build -> unit tests.
# Exits non-zero on the first failing stage.
set -euo pipefail
SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Generated data cannot silently go stale: the bundled Physical Layout is
# checked against its vendored firmware source before anything is built.
"$SCRIPTS_DIR/layout-codegen.sh" --check

"$SCRIPTS_DIR/generate.sh"
"$SCRIPTS_DIR/build.sh"
"$SCRIPTS_DIR/test.sh"

echo "==> check passed: layout staleness + generate + build + unit tests"
