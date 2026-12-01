# 10: Quick-assign: metadata-driven Behaviour Picker, auto-advance, undo

**What to build:** Remapping a row is fast: select a key, pick a behaviour in a searchable, grouped Behaviour Picker whose parameter editors are generated from the firmware's own metadata with defaults derived from that metadata, the write applies immediately, selection advances to the next key in row order, and ⌘Z writes the prior Binding back.

**Type:** feature

**Blocked by:** 09

**Seams:** Synthetic Device (seam 3) + device-model validation (seam 4). Catches picker correctness, metadata-derived defaults, undo semantics. Misses hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/16
**Tracker state:** in_progress
**Status:** done

- [x] Selecting a key opens the Behaviour Picker: behaviours listed by display name, searchable, grouped
- [x] Parameter editors render generically from metadata — ranges, enums, layers, HID usages — with no per-behaviour hard-coding
- [x] Assigning writes immediately and the keycap relabels; parameters arrive pre-filled from the behaviour's metadata
- [x] Selection auto-advances to the next key in row order after an assign
- [x] ⌘Z restores the prior Binding by writing it back; ⇧⌘Z redoes; undo clears on disconnect and discard
- [x] Writes are visibly in flight, and no UI interaction blocks on RPC I/O
