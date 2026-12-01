# 01: Repo skeleton: XcodeGen project + CI

**What to build:** A fresh clone becomes buildable and testable without opening Xcode: generate the project from the committed XcodeGen spec, build the app, and run its unit and XCUITest targets — and CI does the same on every pull request. The app shows a trivial native window at the macOS 14.0 floor.

**Type:** infra

**Blocked by:** None (can start immediately)

**Seams:** None of the six — this creates the harness the seams live in. Catches build/test breakage on every PR; misses all behavior.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/3
**Tracker state:** in_progress
**Status:** in_progress

- [ ] A fresh clone generates an app + unit-test + XCUITest project from the committed XcodeGen spec, no Xcode GUI needed
- [ ] The generated project is never committed (ignored by git, per ADR 0001)
- [ ] CI runs on every PR: generate → build → unit tests, green on the trivial baseline
- [ ] The app target launches a native macOS window at the 14.0 deployment floor
- [ ] An XCUITest target exists and a placeholder UI test runs on a local GUI session
