# The Keyboard Test

The **Keyboard Test** is a surface in the Editor section: the keymap canvas, lit by
the keys a person actually presses on the keyboard being edited. It is offered
during a live session over a cable **and** over Bluetooth, and it is absent — not
disabled — in Demo Mode and with no session, because a Synthetic Device has no HID
device and there would be nothing to test.

- [Consent first, in context](#consent-first-in-context)
- [Scoped to this keyboard, never seizing it](#scoped-to-this-keyboard-never-seizing-it)
- [Capture, while the test is open — and only then](#capture-while-the-test-is-open--and-only-then)
- [Usage-level, and honest about it](#usage-level-and-honest-about-it)
- [What has been verified, and what has not](#what-has-been-verified-and-what-has-not)

## Consent first, in context

The test reads keystrokes through IOKit HID, which macOS gates behind **Input
Monitoring** (`kTCCServiceListenEvent`). That is a user consent, not an
entitlement. Opening it pre-flights the current answer without prompting, then
asks in context — or, when the answer is already "no", offers the exact System
Settings pane, because asking again will not re-prompt.

Nothing requests input permission at launch, at connect, or anywhere else in the
app. See [First run, and the two permissions](permissions.md).

## Scoped to this keyboard, never seizing it

Over USB the test joins the session's serial port to the parent USB device's HID
interfaces by location id — usually two, the keyboard collection and the consumer
collection, which is what makes media keys glow.

Over Bluetooth it can only look at the virtual HID node macOS publishes, and the
registry states nothing that links that node to the peripheral on the desk, so
**every** Bluetooth node is confirmed by a press: "press a key to confirm the
keyboard", with the first interface that reports a keystroke becoming the one the
test follows.

A device held by another app is reported as seized, a keyboard with no HID
presence here says so, and a capture that cannot start says that too — the
surface is never blank. Tempered never seizes a keyboard: capture is a Core
Graphics event tap in front of the focused application, never exclusive access to
a HID device.

## Capture, while the test is open — and only then

Testing a key used to type it into whatever was behind the window, which changed
the thing being tested around. The surface now offers **capture**: a modifying
event tap that holds keystrokes back from the focused app, so pressing a key only
lights its keycap.

It needs **Accessibility** (`kTCCServiceAccessibility`) — a second user consent,
distinct from Input Monitoring and never an entitlement — pre-flighted silently
and asked in context, with the exact System Settings pane when the answer is
already no.

Capture is off by default and off whenever the test is not open. macOS reports no
per-device attribution for an event tap, so **while capture is on it holds keys
back from every keyboard on this Mac, not only the one being tested**; the surface
says that plainly instead of implying the capture is scoped to the tested
keyboard. The canvas still lights every press, because the HID observer reads
upstream of the tap.

The escape cannot be swallowed: the visible **Stop capture** control, switching
away from Tempered, closing the test, ending the session, quitting the app, macOS
disabling the tap, and the documented chord **⌃⌥⌘⎋** all release it. Without
Accessibility the test keeps working observer-only and says why capture is
unavailable.

## Usage-level, and honest about it

A press glows every keycap on the visible layer whose binding produces that HID
*usage*; when two keys share a binding both glow and the surface says why.

The **layer** on screen is *inferred*, never read — the protocol carries no
active-layer notification — so a held layer key narrows the candidate layer by
which bindings could have produced the press. The drawn layer's chip carries an
`inferred` badge with the press that forced it explained beside it, rather than
being drawn as though it had been read; the VoiceOver name says it too
(`NAV — inferred`).

Bindings that emit nothing observable — `&trans`, `&none`, and every layer-switch
behaviour — are named as unobservable in the surface's own copy rather than left
as keys that never light.

## What has been verified, and what has not

Every decision above is a value proven by unit tests with the HID driver absent,
and the driver decides nothing. Capture's state machine, every escape from it, the
frontmost guard, and the fact that the observer keeps lighting the canvas while a
tap is swallowing keys are unit tests behind the injectable event-tap and
Accessibility seams; no test installs a real tap or touches TCC.

Real HID capture has *not* yet been confirmed on hardware: the Bluetooth
peripheral→virtual-HID-node mapping is still an open question in the
[v2 spec](superpowers/specs/2026-12-02-tempered-v2.md#open-questions), which is
exactly why every Bluetooth node is confirmed by a press and why an unrecognised
transport string degrades to "no Bluetooth HID node" instead of a guess. A
reliable mapping would buy a shorter path, not a different verdict.

Capture is offered only with Accessibility already granted — it is a user consent,
and Tempered never prompts for it at launch or at connect.
