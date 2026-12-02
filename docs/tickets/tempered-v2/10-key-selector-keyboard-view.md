# 10: Key Selector — full keyboard view

**What to build:** The Key Selector modal gains its second view mode: a drawn HID keyboard — modifier row, function row, letters, digits, navigation, keypad, and a media strip — where clicking a key picks its keycode. The geometry is hand-authored data, documented as authored (never presented as firmware-derived), and both modes share one catalogue and one write path. A mode toggle switches between the drawn keyboard and the grouped list.

**Type:** feature

**Blocked by:** 09

**Seams:** Keycode naming + selection — catches that the drawn keyboard offers exactly the catalogue's entries; misses pixel layout. The key-selector XCUITest critical flow, extended to both modes.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/44
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The modal toggles between List and Keyboard view modes; the choice persists while the modal is open.
- [ ] The drawn keyboard covers the catalogue's geometric entries (modifier, function, letter, digit, navigation, keypad rows, and a media strip) and picks by click exactly as the list does.
- [ ] Every drawable keycode in the drawn view matches a catalogue entry — nothing on the drawn keyboard is fictional.
- [ ] The geometry data carries a documented provenance note: authored data for the selector, not generated from any firmware layout.
- [ ] The mode toggle and drawn keys are keyboard-navigable with accessibility labels.
- [ ] The key-selector critical flow covers picking from both modes and still resolves in the lint gate.
