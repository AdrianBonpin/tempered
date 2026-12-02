# 16: Keyboard Test over USB

**What to build:** The Editor section gains **Keyboard Test**, a surface scoped to the keyboard being edited. Opening it requests Input Monitoring consent in context (pre-flighted, with a path to System Settings) — never at launch. Keystrokes from the session's keyboard — scoped over USB by joining the serial port's parent USB device to its HID interface — glow every visible-layer keycap whose binding produces the pressed usage, with the shared-binding ambiguity stated. Held layer keys drive a layer display shown **by inference**, labelled as inferred; bindings that emit nothing (`&trans`, `&none`, layer-hold keys) are named as unobservable. A seized device is stated, not blanked. The surface is absent in Demo Mode. The HID observer is an injectable seam; every decision (usage-to-positions, layer inference, consent and scoping state machine) is pure logic.

**Type:** feature

**Blocked by:** 02, 07

**Seams:** Key-test decisions — pure logic behind the injectable HID observer: the glow mapping, inferred layers, unobservable bindings, consent and scoping states are all unit-tested with IOKit absent; misses real capture behavior, confirmed manually on hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/43
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The Editor section offers Keyboard Test during a connected USB-serial session; it is absent in Demo Mode.
- [ ] Opening the test requests Input Monitoring consent in context with a pre-flight check and a System Settings path; nothing requests input permission at launch.
- [ ] Pressing a key on the tested keyboard glows every visible-layer keycap whose binding produces that usage; when two keys share a binding, both glow and the surface says why.
- [ ] Holding a layer key switches the inferred-layer display, labelled as inferred; the wire protocol is never consulted for it.
- [ ] `&trans`, `&none`, and layer-hold bindings are named as unobservable in the surface's own copy.
- [ ] A device seized by another app is reported as seized; a capture that cannot start says so — no blank test.
- [ ] The HID observer is an injectable seam; all decision logic is pure and unit-tested; the device is never seized.
- [ ] The surface carries a full accessibility representation — the test is operable and readable through VoiceOver, including the inferred-layer and consent states.
- [ ] Manual verification on real hardware is recorded in the run state.
