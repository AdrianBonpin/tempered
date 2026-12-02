# 21: Right rail complete

**What to build:** The right rail keeps its Keychron promises: a Physical Layout selector, Export / Import / Reset wired to the keymap document, and Reset meaning exactly one thing — Restore Stock Settings — behind a strong confirmation that mentions Export first, with Discard Unsaved Changes remaining a separate, always-visible control.

**Type:** feature

**Blocked by:** 13, 20

**Seams:** Keymap document (seam 5) + Synthetic Device (seam 3) for reset semantics. Catches wiring and the destructive-verb guards. Misses hardware reset behavior — check against a real keyboard when available.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/24
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The Physical Layout selector lists the device's layouts and switches the active layout through the device's own operation
- [ ] Export and Import open native save/open dialogs wired to the keymap document
- [ ] Reset confirms strongly, mentions Export first, and restores Stock Settings
- [ ] Discard Unsaved Changes remains a separate control, distinct from Reset in wording and effect
- [ ] Reset against the synthetic Temper restores its compiled-in stock state in the session
