#!/usr/bin/env bash
# TEST: run the unit-test bundle against the app module.
# UI tests live in scripts/ui-test.sh — they need a GUI login session.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

require_tool xcodebuild xcodegen
require_project

describe_local_build
echo "==> xcodebuild test (TemperedTests only)"
# Serialised machine-wide: every worktree's test host has the same bundle id
# (see "Machine-wide test lock" in scripts/_common.sh).
xcodebuild_test_run test -only-testing:TemperedTests
echo "==> unit tests passed"
