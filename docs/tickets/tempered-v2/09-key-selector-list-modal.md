# 09: Key Selector — grouped, searchable list modal

**What to build:** Choosing a keycode stops meaning a flat ungrouped 96-item menu. A dedicated modal opens from the keycode parameter control — in both the editor's Behaviour Picker and the Combos route — offering **every entry of the keycode catalogue** as a grouped, searchable list (Letters / Digits / Navigation / Function keys / Media / Keypad / Modifiers). Search matches spellings and aliases ("cmd", "win", "play"), so the words a user knows from their keymap find the keycode. Picking writes through the existing parameter path with the existing undo; behaviour selection stays in the bottom Behaviour Picker.

**Type:** feature

**Blocked by:** 01

**Seams:** Keycode naming + selection — catches option completeness (tied to the catalogue), search aliases, and the write-through; misses modal visuals. The key-selector XCUITest critical flow — catches the joined-up open/search/pick path.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/40
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The keycode parameter control in the editor opens the modal; the flat menu is gone from both the editor and the Combos route — there is exactly one way to pick a keycode.
- [ ] The list renders the catalogue's groups with every keycode offered — an option-completeness test ties the modal's options to the catalogue so nothing can go missing silently.
- [ ] Search finds keycodes by short spelling, plain spelling, and alias ("cmd" finds LGUI; "play" finds the play/pause keycodes).
- [ ] Picking a keycode applies through the existing parameter write path, participates in undo, and quick-assign auto-advance is unchanged.
- [ ] The modal is fully keyboard-navigable and carries accessibility labels for VoiceOver.
- [ ] The key-selector XCUITest critical flow (open, search, pick) joins the lint-enforced flow map.
