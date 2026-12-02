# 23: XCUITest suite: five critical flows on Demo Mode

**What to build:** Demo Mode makes the definition of done automated: connect-to-demo, quick-assign + auto-advance, combo add/edit, the unsaved-changes flow, and the export/import round-trip each run green via xcodebuild on a local GUI session — and hosted-runner viability is attempted or explicitly recorded, resolving that open question.

**Type:** test

**Blocked by:** 15, 21

**Seams:** XCUITest on Demo Mode (spec seam 6). Catches the joined-up UI including accessibility reachability. Misses hardware transports by design.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/26
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Each of the five critical flows runs as an XCUITest against Demo Mode and passes
- [ ] The suite runs via xcodebuild from the CLI on a local GUI session, as documented in AGENTS.md
- [ ] A hosted-runner attempt is made or its outcome explicitly recorded (open question 3)
- [ ] The suite is wired into the project's test plan and stays deterministic across repeated runs
