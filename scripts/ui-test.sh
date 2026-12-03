#!/usr/bin/env bash
# E2E: run the XCUITest bundle (TemperedUITests).
#
# macOS has no headless XCUITest, so this needs an Aqua GUI login session —
# over SSH, a console login must exist for the user. The critical-flow suite lives in
# Tests/TemperedUITests/CriticalFlows.swift: eleven flows in all — ticket 23's five
# (connect to Demo Mode; quick-assign and auto-advance; combo add and edit; the
# unsaved-changes flow; the export/import round trip), v2's four (exit the editor,
# ticket 06; the Key Selector, ticket 09; the settings scene, ticket 08; Profiles,
# ticket 13), the first-run onboarding (a flow that may not use --ui-test-demo), and a
# behaviour's fixed choices (the choice grid, its write and undo, and the profile
# argument a command brings) — each listed with the one test that proves it
# (scripts/lint.sh resolves every entry, so the list cannot drift from the code).
# Hosted-runner viability is recorded in AGENTS.md and the attempt is
# .github/workflows/ui-tests.yml, which is manual-only.
#
# If a run fails waiting for an element that is plainly on screen, check the
# window frame before suspecting the code: macOS restores the frame Tempered
# saved last time, and a frame that lands off the display puts every element at
# a negative coordinate. `UITestSupport.windowPlacementNote` fails with the frame
# in that case; reset it with `defaults delete com.adrianbonpin.tempered` (or
# move the window back on screen once) and re-run. If instead a click fails as "not
# hittable" at an x coordinate *beyond* the display, look for a second copy of the
# app: see the pre-flight check below.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

require_tool xcodebuild xcodegen
require_project
require_tool pgrep procps

describe_local_build

# A second copy of the app breaks the run in a way that reads as a code bug: two
# worktrees, or one person with Tempered open, share the bundle identifier, so
# XCTest's queries resolve to whichever window it finds and fail with "not hittable"
# at coordinates beyond the display. The machine-wide lock below serialises
# `xcodebuild`; it cannot close a window someone else opened. Say so, then run.
# The pattern ends at the process name (or its first argument): a build in another
# worktree has that path in a `clang`/`ld` command line too, and those are not running
# copies. `|| true`: the copies can exit between the pgrep and the listing, and under
# `set -e` that would end the run before it started.
running="$(pgrep -fl "Tempered\.app/Contents/MacOS/Tempered( |$)" || true)"
if [[ -n "$running" ]]; then
    echo "==> warning: another Tempered is already running:" >&2
    printf '%s\n' "$running" | sed 's/^/    /' >&2
    echo "    this run will probably fail with \"not hittable\" elements — quit that copy first" >&2
fi

echo "==> xcodebuild test (TemperedUITests only)"
# Serialised machine-wide: UI tests drive the same app the unit-test host is,
# and a second XCUITest run on the same bundle id fails to attach.
xcodebuild_test_run test -only-testing:TemperedUITests
echo "==> UI tests passed"
