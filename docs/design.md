# Design language and information architecture

Both are inherited deliberately, and both are recorded in the
[v1 spec](superpowers/specs/2026-12-01-tempered-native-client.md).

## Design language

gridline's raw values: dark and light colour tokens (zinc ramp, one blue accent),
shape by role (pill buttons, `lg` inputs, `xl` panels, `2xl` glass dialogs), 1px
borders as the only separation device, Outfit for UI with Space Mono reserved for
keycap labels, HID usage codes and layer indices, a deliberately tiny type scale,
and a 150 ms motion curve.

Only values transfer — gridline is a Tailwind app, and no class strings come with
them. The values, with the gridline source for each, the font decision, and the
icon pipeline, are in [design tokens](design-tokens.md).

## Information architecture

Keychron Launcher's shell, re-sectioned:

- a sidebar in three sections — **Session** (the keyboard in front of you: its
  facts, lock state and battery), **Editor** (what you change on it: Keymap /
  Combos / Behaviours / Keyboard Test) and **Profiles** (what you kept from it);
- a centre canvas;
- a right rail (Physical Layout selector, Export / Import / Reset, Save / Discard)
  that collapses behind a visible toggle so the canvas can take the full width;
- the bottom Behaviour Picker.

Two substitutions are forced. Launcher's bottom panel is a flat QMK keycode
palette, which cannot express a ZMK binding, so it becomes a behaviour and
parameter picker populated from firmware metadata; and choosing the keycode
*inside* a binding is the [Key Selector](key-selector.md)'s job, not a menu.

On the canvas, keycaps keep a small proportionate gap that is a rendering inset —
the firmware's Physical Layout geometry is untouched and remains authoritative —
and every layer-switch binding carries a marker, with a "held open by" note on the
layer it holds open.
