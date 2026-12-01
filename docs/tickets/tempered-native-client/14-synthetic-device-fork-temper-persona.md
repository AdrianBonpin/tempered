# 14: Synthetic Device fork surface: Temper persona

**What to build:** The synthetic device grows its fork half and becomes the Temper persona: combos served with sparse slots and faithful validation gaps, custom behaviours served from the 12-slot pool with per-kind counting the client must derive, and the full fork surface exercisable by the client in tests.

**Type:** feature

**Blocked by:** 07

**Seams:** Synthetic Device (seam 3). Catches fork-surface fidelity including the documented firmware gaps. Misses real fork firmware behavior — fidelity is against recorded protocol expectations.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/12
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Combos serve get/set/add/remove with sparse indices and reported capacity; set on an empty slot creates it
- [ ] The device reproduces the firmware's validation gaps faithfully: no server-side range checks, unknown config keys silently ignored
- [ ] Custom behaviours serve the 12-slot pool whose total max the client must split per kind (8 hold-tap / 4 sticky)
- [ ] A client session against the Temper persona round-trips a combo and a custom behaviour in tests
- [ ] The Temper persona reports the Temper device name, recognition-ready
