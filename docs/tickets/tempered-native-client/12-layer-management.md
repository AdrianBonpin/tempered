# 12: Layer management within firmware bounds

**What to build:** Layers are creatable and removable at runtime, never beyond what the keyboard holds: the client offers creation only within the firmware-reported bounds — the Reserved Layer mechanism is what makes room — and removal is deliberate.

**Type:** feature

**Blocked by:** 10

**Seams:** Synthetic Device (seam 3) + device model (seam 4). Catches bounds enforcement and reserved-layer semantics. Misses hardware NVS behavior.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/19
**Tracker state:** in_progress
**Status:** in_progress

- [x] A layer can be created while the device reports room; creation is refused with an explanation at the limit
- [x] Removing a layer sits behind a confirm naming what it drops
- [x] A newly created layer becomes selected and editable; bindings write to it
- [x] The synthetic device's reserved-layer capacity bounds the UI exactly — no offer the device must refuse
