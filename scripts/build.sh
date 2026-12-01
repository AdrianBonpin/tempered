#!/usr/bin/env bash
# TYPECHECK/BUILD: compile the app and both test bundles.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

require_tool xcodebuild xcodegen
require_project

echo "==> xcodebuild build ($SCHEME, $CONFIG, $DESTINATION)"
xcodebuild_run build
echo "==> build succeeded"
