# 15: Combos route end-to-end

**What to build:** Chords are editable without reflashing: the Combos route lists slots truthfully — sparse indices, slot identity, capacity — explains its empty state, and supports add, edit, and remove with key-position picking over the canvas and every parameter validated client-side before anything reaches the wire.

**Type:** feature

**Blocked by:** 10, 14

**Seams:** Synthetic Device (seam 3) + device-model validation (seam 4). Catches slot truthfulness and client-side validation of the firmware's unvalidated fields. Misses hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/21
**Tracker state:** in_progress
**Status:** done

- [x] The route lists combos with sparse-index truth: absent slots absent, capacity shown, slot identity clear
- [x] The empty state says the keyboard has no combos and offers to add the first one
- [x] Adding a combo picks key positions over the canvas and a Binding via the picker
- [x] Timeout, prior-idle, layer mask, and slow-release are validated client-side — including 0-means-all-layers — before any write
- [x] Editing an occupied slot and removing a combo both persist in the synthetic session
- [x] Invalid parameters are refused with an explanation, never written
