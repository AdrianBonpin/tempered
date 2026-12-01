#!/usr/bin/env bash
# The pull-request gate: generate -> build -> unit tests.
# Exits non-zero on the first failing stage.
set -euo pipefail
SCRIPTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

"$SCRIPTS_DIR/generate.sh"
"$SCRIPTS_DIR/build.sh"
"$SCRIPTS_DIR/test.sh"

echo "==> check passed: generate + build + unit tests"
