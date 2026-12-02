# 10: Key Selector — full keyboard view

**What to build:** The Key Selector modal gains its second view mode: a drawn HID keyboard — modifier row, function row, letters, digits, navigation, keypad, and a media strip — where clicking a key picks its keycode. The geometry is hand-authored data, documented as authored (never presented as firmware-derived), and both modes share one catalogue and one write path. A mode toggle switches between the drawn keyboard and the grouped list.

**Type:** feature

**Blocked by:** 09

**Seams:** Keycode naming + selection — catches that the drawn keyboard offers exactly the catalogue's entries; misses pixel layout. The key-selector XCUITest critical flow, extended to both modes.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/44
**Tracker state:** done
**Status:** done

- [x] The modal toggles between List and Keyboard view modes; the choice persists while the modal is open.
- [x] The drawn keyboard covers the catalogue's geometric entries (modifier, function, letter, digit, navigation, keypad rows, and a media strip) and picks by click exactly as the list does.
- [x] Every drawable keycode in the drawn view matches a catalogue entry — nothing on the drawn keyboard is fictional.
- [x] The geometry data carries a documented provenance note: authored data for the selector, not generated from any firmware layout.
- [x] The mode toggle and drawn keys are keyboard-navigable with accessibility labels.
- [x] The key-selector critical flow covers picking from both modes and still resolves in the lint gate.

**The disabled-in-place decision.** A key this parameter would not read back as itself is drawn in
its place and disabled, with the reason, rather than omitted: 127 keys are drawn on both keyboards,
120 are live on the Synthetic Temper and all 127 on a page-prefixed one, and the seven the Temper
refuses (`F20`, `F21`, `KP(`, `KP)`, `KPSPC`, `PREV`, `STOP` — bare ids the flat numbering spends on
Brightness Up, Brightness Down, `0xB6`, `0xB7`, `0xCD`, `0xE9`, `0xEA`) are the board saying "this
key exists and is not writable here". Omitting them would leave holes in the F row and the keypad,
and a hole reads as a claim about the keyboard that is not the one being made; the ticket's
"nothing is fictional" is about a keycode with no catalogue row, which no drawn key is.

**Rows deliberately not drawn** (the spec's open question 5 leaves the row set to implementation):
**Power**, because the generic-desktop keys are page `0x01` and ZMK's `validate_hid_usage` refuses
that page, so no keyboard would ever take them — they would be a permanently disabled row; and
**Language / international**, which has no place on a keyboard picture. A test pins the drawn board
to the groups a keyboard picture prints, so neither can drift back in silently.
