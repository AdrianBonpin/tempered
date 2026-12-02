# 09: Key Selector — grouped, searchable list modal

**What to build:** Choosing a keycode stops meaning a flat ungrouped 96-item menu. A dedicated modal opens from the keycode parameter control — in both the editor's Behaviour Picker and the Combos route — offering **every entry of the keycode catalogue** as a grouped, searchable list (Letters / Digits / Navigation / Function keys / Media / Keypad / Modifiers). Search matches spellings and aliases ("cmd", "win", "play"), so the words a user knows from their keymap find the keycode. Picking writes through the existing parameter path with the existing undo; behaviour selection stays in the bottom Behaviour Picker.

**Type:** feature

**Blocked by:** 01

**Seams:** Keycode naming + selection — catches option completeness (tied to the catalogue), search aliases, and the write-through; misses modal visuals. The key-selector XCUITest critical flow — catches the joined-up open/search/pick path.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/40
**Tracker state:** done
**Status:** done

- [x] The keycode parameter control in the editor opens the modal; the flat menu is gone from both the editor and the Combos route — there is exactly one way to pick a keycode.
- [x] The list renders the catalogue's groups with every keycode offered — an option-completeness test ties the modal's options to the catalogue so nothing can go missing silently.
- [x] Search finds keycodes by short spelling, plain spelling, and alias ("cmd" finds LGUI; "play" finds the play/pause keycodes).
- [x] Picking a keycode applies through the existing parameter write path, participates in undo, and quick-assign auto-advance is unchanged.
- [x] The modal is fully keyboard-navigable and carries accessibility labels for VoiceOver.
- [x] The key-selector XCUITest critical flow (open, search, pick) joins the lint-enforced flow map.

## Addendum — the modifier convention (ticket 08)

Ticket 08 made a modifier's spelling a preference, and this ticket's selector decided
which rows to offer by comparing a parameter option's label against the catalogue's own
spelling. One string was answering two different questions, so when the spelling became
`⌘` the comparison `"LGUI" == "⌘"` stopped holding and **all eight modifier keycodes
vanished from the selector** — ⌘ ⌥ ⌃ ⇧ could not be picked at all, and the completeness
criterion above was silently false while the tests stayed green.

The offer/decide split is now explicit:

- **Which row a value decodes to** stays in `.text`. `KeySelectorModel.offered` asks
  `BehaviourParameterEditor.options(…)` for the text convention, so the read-back guard
  compares the catalogue's spelling against the catalogue's spelling whatever the user
  chose, and the *offering* is independent of the preference.
- **What the row is drawn as** follows the document's `ModifierDisplay`, carried on
  `KeySelectorOption` and threaded into `KeySelectorModel` from the same document the
  keycaps behind the sheet read. The control, the rows, the "currently …" and the pick
  therefore agree with the keycap.
- **Search deliberately stays on the catalogue's words.** `cmd` and `left gui` find
  `LGUI` under every convention, because what a key *is* is not a preference and a glyph
  is neither typeable nor ZMK's name for the key. This is the one surface where the
  convention is not followed, and it is intentional.

Pinned by `KeySelectorTests.testTheOfferingIsTheSameUnderEveryConvention`,
`…testTheRowsAreDrawnInTheDocumentsConvention` and
`…testSearchFindsTheCatalogueWordsWhateverTheRowsDraw`; the drawn keyboard's
search-narrowing test asserts identity in `.text` for the same reason; and
`KeySelectorUITests.testTheSelectorDrawsTheConventionTheDocumentCarries` proves a
non-default convention reaches the sheet (`cmd` finds the row, it reads `LGUI, Left
GUI`, and the pick lands as `LGUI` while the keycap follows).
