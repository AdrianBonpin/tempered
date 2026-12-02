# 07: Canvas legibility — keycap spacing, layer-key markers, "held open by"

**What to build:** The canvas reads as keys, and layer logic is visible. Keycaps render with a small, proportionate gap between neighbours (a rendering inset that survives zoom — the firmware's Physical Layout geometry is untouched and remains authoritative). Every key bound to a layer-switch behaviour (`&mo`, `&lt`, `&to`) carries a marker on every layer where its binding lives. While viewing a layer that such a key opens, the layer strip shows a "held open by…" note pointing at that key. Markers warn; rebinding is never blocked.

**Type:** feature

**Blocked by:** None (can start immediately)

**Seams:** Editor shell flows (canvas variant) — catches the marker classification and the held-open-by derivation at the logic level; misses drawn pixels, covered by canvas UI tests and the accessibility label assertions.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/37
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Adjacent keycaps show a visible gap at every zoom level; no firmware layout data is modified to produce it.
- [ ] Every layer-switch binding carries its marker on the layer where the binding lives, on every layer, including inside the layer strip's summary copy.
- [ ] Viewing a layer opened by a hold key shows the "held open by…" note naming that key.
- [ ] Rebinding a marked key is not blocked anywhere; the marker is presentational.
- [ ] The accessibility representation carries the marker information, so a VoiceOver user gets the same warning.
- [ ] Canvas UI tests pass, adapted to the spacing and markers.
