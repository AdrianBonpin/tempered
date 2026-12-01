#!/usr/bin/env bash
# E2E: run the XCUITest bundle (TemperedUITests).
#
# macOS has no headless XCUITest, so this needs an Aqua GUI login session —
# over SSH, a console login must exist for the user. Ticket 23 owns the full
# critical-flow suite and the hosted-runner question; ticket 01 ships one
# launch test to prove the target runs.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

require_tool xcodebuild xcodegen
require_project

describe_local_build
echo "==> xcodebuild test (TemperedUITests only)"
# Serialised machine-wide: UI tests drive the same app the unit-test host is,
# and a second XCUITest run on the same bundle id fails to attach.
xcodebuild_test_run test -only-testing:TemperedUITests
echo "==> UI tests passed"
