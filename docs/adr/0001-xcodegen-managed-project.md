# 0001: XcodeGen-managed project

**Status:** Accepted
**Date:** 2026-12-01

## Context

Tempered is a greenfield native macOS app that must ship a signed,
notarized `.app` with an XCUITest UI-test target, entitlements, and a
hardened-runtime Developer-ID release pipeline. Three ways to hold the
Xcode project were costed:

- A committed, hand-managed `.xcodeproj` — no extra tooling, but
  `project.pbxproj` is opaque, fast-growing, and the classic
  merge-conflict hotspot; every file added or setting changed is an
  Xcode-only edit that reviews poorly as a diff.
- Pure SwiftPM — SwiftPM has no `.app` bundle product, no UI-test
  target, and no entitlements story; the bundle would have to be
  hand-assembled for codesigning and notarization.
- XcodeGen — a declarative `project.yml` in git from which the project
  is generated; supports application, unit-test, and UI-testing targets,
  entitlements generation, and hardened-runtime/signing as ordinary
  build settings (verified against XcodeGen 2.49.0, actively maintained).

Proto codegen has no Xcode build-plugin story regardless: SwiftProtobuf's
generated `.pb.swift` files are produced by a script and committed.

## Decision

`project.yml` is the single source of truth for the Xcode project.
`xcodegen` regenerates `Tempered.xcodeproj` on demand; the generated
project is never committed. The SwiftProtobuf codegen is a committed
script whose output (`.pb.swift`) is committed.

## Consequences

Every contributor and CI run needs `xcodegen` (Homebrew). Target and
setting changes arrive as reviewable YAML diffs, and agent-driven or
scripted edits to the project are safe. The repo carries a codegen script
and generated proto files instead of a build-time plugin dependency.
