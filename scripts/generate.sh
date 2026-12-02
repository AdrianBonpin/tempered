#!/usr/bin/env bash
# SETUP: regenerate Tempered.xcodeproj from project.yml (ADR 0001).
# The generated project is gitignored and must never be committed.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

require_tool xcodegen xcodegen

cd "$REPO_ROOT"
echo "==> xcodegen generate (Tempered.xcodeproj from project.yml)"
xcodegen generate --spec project.yml
echo "==> generated $PROJECT"
