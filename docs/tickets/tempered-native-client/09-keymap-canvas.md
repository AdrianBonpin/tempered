# 09: Keymap canvas draws the connected keyboard

**What to build:** What you see matches what you press: the keymap renders keycaps from the device-reported Physical Layout — centi-unit positions, sizes, rotations with explicit origins honored — zoomable, one layer visible at a time with a layer strip, and responsive at any layer count.

**Type:** feature

**Blocked by:** 08

**Seams:** Synthetic Device (seam 3) supplies layout and keymap data. Catches geometry correctness including the rotation-origin edge. Misses non-Temper layouts — verify a second layout by hand when other hardware is available.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/13
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Demo Mode shows the Temper's keys at correct positions, sizes, and rotations
- [ ] Rotated keys with explicit origins rotate about the declared origin, not the key center
- [ ] Zoom scales the canvas without layout drift; the canvas reflows to window size
- [ ] The layer strip lists layers by display name; selecting a layer redraws its bindings
- [ ] The canvas stays responsive while the synthetic device serves a densely-layered keymap
