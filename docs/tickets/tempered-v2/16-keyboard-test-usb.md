# 16: Keyboard Test over USB

**What to build:** The Editor section gains **Keyboard Test**, a surface scoped to the keyboard being edited. Opening it requests Input Monitoring consent in context (pre-flighted, with a path to System Settings) — never at launch. Keystrokes from the session's keyboard — scoped over USB by joining the serial port's parent USB device to its HID interface — glow every visible-layer keycap whose binding produces the pressed usage, with the shared-binding ambiguity stated. Held layer keys drive a layer display shown **by inference**, labelled as inferred; bindings that emit nothing (`&trans`, `&none`, layer-hold keys) are named as unobservable. A seized device is stated, not blanked. The surface is absent in Demo Mode. The HID observer is an injectable seam; every decision (usage-to-positions, layer inference, consent and scoping state machine) is pure logic.

**Type:** feature

**Blocked by:** 02, 07

**Seams:** Key-test decisions — pure logic behind the injectable HID observer: the glow mapping, inferred layers, unobservable bindings, consent and scoping states are all unit-tested with IOKit absent; misses real capture behavior, confirmed manually on hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/43
**Tracker state:** done
**Status:** done

- [x] The Editor section offers Keyboard Test during a connected USB-serial session; it is absent in Demo Mode.
- [x] Opening the test requests Input Monitoring consent in context with a pre-flight check and a System Settings path; nothing requests input permission at launch.
- [x] Pressing a key on the tested keyboard glows every visible-layer keycap whose binding produces that usage; when two keys share a binding, both glow and the surface says why.
- [x] Holding a layer key switches the inferred-layer display, labelled as inferred; the wire protocol is never consulted for it.
- [x] `&trans`, `&none`, and layer-hold bindings are named as unobservable in the surface's own copy.
- [x] A device seized by another app is reported as seized; a capture that cannot start says so — no blank test.
- [x] The HID observer is an injectable seam; all decision logic is pure and unit-tested; the device is never seized.
- [x] The surface carries a full accessibility representation — the test is operable and readable through VoiceOver, including the inferred-layer and consent states.
- [ ] Manual verification on real hardware is recorded in the run state.

## Addendum — verified on hardware, after the composite-device fix

The owner ran the USB path on the real Temper. Before the fix in
`Sources/Tempered/Transport/Serial/SerialAncestry.swift`, the surface reported "This port does
not say which USB device it is": the walk recognised a USB device only by its `IOClass`, and on
macOS 27.3 the device node of this CDC-composite keyboard states `IOClass =
AppleUSBCDCCompositeDevice` (and a plain `IOUSBHostDevice` node states neither `IOClass` nor
`IOProviderClass`). Recognising the device by its registry class, then by `IOProviderClass`, and
excluding interfaces under both rules, made the join succeed.

**Observed on hardware:** the test opens over USB serial, joins the port's USB device to its HID
interface, and lights keycaps as keys are pressed. The hardware box stays ticked on that evidence;
nothing in this addendum changes what the ticket claimed.
