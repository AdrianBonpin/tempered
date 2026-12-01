# 07: Synthetic Device: upstream surface + personas

**What to build:** The editor has a peer to talk to without hardware: an in-process device serving the upstream Studio surface — device info, lock state with change notification, behaviour listing and details, physical layouts, keymap layers and bindings — using the bundled Temper layout, scriptable into locked and stock personas, with the RPC client completing a full session against it.

**Type:** feature

**Blocked by:** 05, 06

**Seams:** Synthetic Device (spec seam 3). Catches client correctness against a faithful server; becomes the fixture for seams 2 and 6. Misses real firmware behavior — fidelity is tested against recorded protocol expectations.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/10
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The synthetic device serves device info, lock state with change notification, behaviour listing/details, physical layouts, and keymap layers/bindings
- [ ] The locked persona blocks writes with UNLOCK_REQUIRED and unlocks via its scripted unlock gesture
- [ ] The stock persona answers fork-only probes with RPC_NOT_FOUND
- [ ] The client completes handshake, loads, and an edit-and-read-back cycle against the device, in tests
- [ ] The device reports the Temper layout produced by the layout generator
