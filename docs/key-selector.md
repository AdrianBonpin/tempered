# Choosing a keycode: the Key Selector

How a keycode gets a name, and how you pick one. The picker is the only way to
choose a keycode in the editor, and it exists because a flat list of hex values
is not an answer.

## Every keycode has a name

The keycode catalogue names every keycode ZMK defines, and a completeness test
pins it against ZMK's published list so a future keycode cannot silently miss the
tables: the standard keyboard page including the keypad, F13–F24 and the locks;
ZMK's own extensions (`K_PP`, `K_STOP2`, `K_PREVIOUS`, `K_NEXT`, `K_EJECT`, the
volume / mute / WWW aliases); the consumer page; the generic-desktop power keys;
and the shifted aliases.

That is why `&kp K_PP` reads **Play/Pause** — on the keycap, in tooltips, and
inside the sentence beside it — and never as raw hex.

Modifier-wrapped values decode per ZMK's encoding, whose modifier bits sit above
the page: `&kp LS(NUMBER_1)` (which is what `&kp EXCL` compiles to) reads `!`, not
`1`. Bare-id lookup is page-aware, so a bare consumer usage is never read as a
keyboard key (the two pages overlap: `0xE2` is Left Alt on one and Mute on the
other).

A usage the catalogue genuinely cannot name reads **Unknown usage**, with its raw
value in technical micro copy (`KP 0x700A5`) — hex is never the primary label.

The eight modifiers themselves follow [Modifier display](features.md#settings), so
the same binding can read `⌘`, `⊞` or `LGUI` — but never a different *key*.

## The Key Selector

There is one way to pick a keycode: the **Key Selector**, a modal opened from the
keycode parameter control in the editor and in the Combos section. The flat
keycode menu is gone. The selector has two view modes, toggled in its header,
sharing one catalogue and one write path:

- **List** — every keycode this parameter admits, grouped and searchable.
- **Keyboard** — a drawn HID reference keyboard (modifier row, function row,
  letters, digits, navigation, keypad, media strip) where clicking a key picks it.
  This board is **hand-authored data for the selector**, not the keyboard's
  Physical Layout and not generated from any firmware geometry; the canvas is the
  surface that draws the real thing. A key this parameter would not write back is
  drawn in place and disabled, with the reason, rather than omitted.

Search matches short spellings, plain spellings, and every alias ZMK publishes,
plus the words a keymap owner actually searches by — `cmd` finds `LGUI`, `play`
finds the media keys. It deliberately stays on the catalogue's words under every
modifier convention: what a key *is* is not a preference, and a `⌘` glyph is
neither typeable nor ZMK's name for the key.

### What is not offered

What the selector offers is what the parameter path both writes and reads back as
itself, which is why the list is not literally every catalogue row. Three classes
of row are not offered, and each would be a different key on the wire from the one
the row names:

- **ZMK's 24 modifier-wrapped aliases** (`!` is `LS(NUMBER_1)`, and a keycode
  parameter carries one usage, so a pick of `!` would arrive as `1`).
- **Rows a keyboard's bounds or spelling would rename** — a bare-speaking
  keyboard's `F20` (bare `0x6F` is Brightness Up), a `K_PP` above a metadata
  bound.
- **The three page-`0x01` generic-desktop power keys** (`SYSTEM_POWER`,
  `SYSTEM_SLEEP`, `SYSTEM_WAKE_UP`). ZMK's binding validation accepts the keyboard
  and consumer pages and refuses every other page, so a pick of one would be a
  write the keyboard itself rejects
  ([v2 spec, Amendment 2](superpowers/specs/2026-12-02-tempered-v2.md#amendments)).

Picking writes through the existing parameter path, participates in the existing
undo, and leaves quick-assign's auto-advance unchanged.
