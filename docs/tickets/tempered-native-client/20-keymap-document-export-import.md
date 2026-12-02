# 20: Keymap document: export + import

**What to build:** The keyboard's editable state lives on disk as versioned, diff-stable JSON: Export writes keymap layers with bindings, combos, custom behaviours with their config, the active Physical Layout by name, and the device name in stable field order; Import validates the whole document against the connected keyboard before applying anything through the editor's own writes, refusing bad files without partial application.

**Type:** feature

**Blocked by:** 15, 16

**Format:** [the keymap document](../../keymap-document.md) — versioning, field order, what Import validates, and how a partial apply is reported.

**Seams:** Keymap document (spec seam 5). Catches format stability, diff-stability, and reject-without-partial-apply. Misses visual state.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/23
**Tracker state:** in_progress
**Status:** done

- [x] Export from the synthetic Temper produces a versioned JSON document with stable field order — two exports of unchanged state are byte-identical
- [x] The document covers keymap layers + bindings, combos, custom behaviours with config, the active Physical Layout by name, and the device name — geometry never embedded
- [x] Import validates against the connected keyboard's capabilities and limits first; a document demanding unsupported surface is refused whole
- [x] Applying a valid document uses the same writes the editor uses, reporting per-item failures without partial application
- [x] Export, then import into a reset session, round-trips to identical state in tests
