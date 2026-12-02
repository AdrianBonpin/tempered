# 13: Profiles — apply with validation and graceful refusal

**What to build:** One click applies a Profile. The stored payload runs through the whole-document validator against the connected keyboard; on success the existing applier path writes the bindings, combos, and custom behaviours, and the Unsaved Changes flow takes over — nothing reaches NVS without an explicit Save. On any mismatch, the Profile refuses with named reasons and the keyboard is untouched. A Profile created on one keyboard, offered to a different one, refuses gracefully.

**Type:** feature

**Blocked by:** 11

**Seams:** Profile store + document (apply path) — catches refusal on mismatched and corrupt payloads and the apply-through-the-applier path; misses the sidebar click, covered by the profiles XCUITest critical flow. RPC client + Synthetic Device — apply traffic runs against personas.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/46
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Applying a Profile during a session validates the whole payload against the connected keyboard first; any issue refuses the whole Profile with named reasons and writes nothing.
- [ ] A successful apply writes through the same path as Import, produces Unsaved Changes, and only an explicit Save persists to NVS.
- [ ] A Profile whose origin device differs from the connected keyboard either validates cleanly or refuses with named reasons — never a silent partial apply.
- [ ] Applying over existing Unsaved Changes confirms first, naming what it overwrites.
- [ ] The profiles XCUITest critical flow (create from a session, apply, refuse on mismatch) joins the lint-enforced flow map.
- [ ] Apply is not undoable as a unit, exactly like Import; the undo stack remains binding-edits-only, and the copy says so where relevant.
