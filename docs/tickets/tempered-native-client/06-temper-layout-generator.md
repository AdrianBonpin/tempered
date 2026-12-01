# 06: Bundled Temper Physical Layout generator

**What to build:** The Temper layout ships as generated data, never hand-copied: a committed script derives the bundled layout from the firmware repo's declared Physical Layout, and a staleness check fails the build when the source changes without regeneration — the house build-verifies-everything rule applied to bundle data.

**Type:** chore

**Blocked by:** 03

**Seams:** None of the six — the staleness check is the test. Catches drift between the firmware repo's declared layout and the bundled data. Misses rendering (the canvas ticket owns that).

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/8
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The committed script reads the firmware repo's declared Physical Layout and emits bundle data in the protocol's layout shape
- [ ] The generated data matches the source geometry: key positions, sizes, rotations for the 36-key split
- [ ] A staleness check fails the build when the source layout changes and the bundle is not regenerated
- [ ] Regeneration on a clean tree is byte-stable
