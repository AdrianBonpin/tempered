# 02: Keyboard Test — capture the keys while the test is open

**What to build:** while the Keyboard Test is open, stop the keys pressed *for the test* from
reaching the app behind the window. The owner's words: "capture keyboard inputs when in the keyboard
test so that it doesn't mess up."

The canvas keeps lighting every press, because the HID observer reads upstream of the tap. What
changes is **delivery to other applications**.

**Type:** feature

**Blocked by:** None.

**Seams:** Key-test decisions (a capture state machine, pure, behind an injectable tap seam) ·
the existing consent pattern · `scripts/lint.sh` (a new guard).

**Status:** ready

## The capability, and why it is shaped this way

macOS offers exactly two ways to stop a key reaching the focused app, and only one is available to
us:

| mechanism | needs | verdict |
| --- | --- | --- |
| Seize the HID device (`kIOHIDOptionsTypeSeizeDevice`) | root / an entitlement | **rejected** — the gate fails on it, and the observer must stay a reader |
| Modifying `CGEventTap` (`.defaultTap` at `kCGHIDEventTap`) | **Accessibility** consent | **this** — a tap in front of the focused app |

A tap has no per-device attribution, so while capture is on it swallows keys from **every** keyboard
on the Mac, not only the tested one. That is a property of the platform, not a choice; the surface
must say so instead of implying the capture is scoped to the keyboard being tested.

## What to build

1. **A pure capture state machine** (`KeyTestCapture` or a sibling in `Sources/Tempered/KeyTest/`),
   with no Core Graphics import — the same shape as the existing consent decisions:
   `unavailable(reason)` / `needsConsent` / `ready` / `capturing` / `refused(reason)` /
   `failed(reason)`, plus the transitions: request → install → active; stop; window
   deactivation; session end; tap disabled by the system; permission revoked.
2. **An injectable tap seam** (`KeyboardEventTapDriving` or similar) with one production
   implementation that is the **only** file importing `CoreGraphics` for this purpose, mirroring how
   `IOKitHIDObserver` is the only file importing IOKit. It reports whether the tap is
   installed, and it passes the escape chord through.
3. **The escape cannot be swallowed** — all of these end capture, and each needs a test at the
   machine's seam:
   - a visible **Stop capture** control on the surface, beside the state;
   - the window losing focus (`didResignActive`) — the app must never swallow keys while another
     app is frontmost;
   - the test closing, the session ending, the app terminating;
   - `kCGEventTapDisabledByTimeout` / `ByUserInput` from the system;
   - a **documented chord always passed through** — use ⌃⌥⌘⎋ (Control-Option-Command-Escape), which
     Tempered never swallows; state the chord on the surface.
4. **States the surface must show**, in the existing status-card voice: consent needed (with the
   request and an Open System Settings path, exactly like Input Monitoring's three states), refused,
   capture active (and that it is global while active), failed with the platform's reason. The
   footer's standing limits keep their place; capture's own sentence joins them.
5. **Accessibility consent**, distinct from Input Monitoring: `AXIsProcessTrusted` for the silent
   pre-flight (never prompts) and `AXIsProcessTrustedWithOptions` with the prompt option for the
   request, behind the same injectable service pattern as `InputMonitoringAccessService`. No
   entitlement.
6. **A lint guard**: `CGEvent.tapCreate` (and `CGEventTapCreate`) must appear in exactly one
   production file, and no decision file may import `CoreGraphics` — the same enforcement style as
   the existing "the Keyboard Test never seizes" stage. `kIOHIDOptionsTypeSeizeDevice` must stay
   absent, and that guard must keep passing.
7. **Tests**: the state machine's transitions (pure, no OS), the escape paths above, that capture is
   never installed while the window is not frontmost, and that the observer still receives presses
   while capture is active (the canvas must not go dark). No test may install a real tap or touch
   TCC.

## Acceptance criteria

- [ ] With Accessibility granted, the test offers capture; enabling it swallows keystrokes so the app
      behind the window receives nothing, while the canvas still lights every press.
- [ ] Capture stops on every escape listed above, and after it stops the keyboard types normally
      again — verified by a test at the seam for each path, and by hand for the Stop control.
- [ ] The Always-passed chord (⌃⌥⌘⎋) releases capture even while it is active.
- [ ] Capture is never active while Tempered is not frontmost, and never survives the test closing,
      the session ending, or the app quitting.
- [ ] Consent states are honest: no Accessibility → the test still works observer-only and says
      capture is unavailable, with a request and a System Settings path when refused; a tap that
      cannot install reports the platform's reason instead of claiming capture.
- [ ] The surface states, in its own words, that capture is global while on and which keyboard is
      being tested — the two facts must never be confused.
- [ ] `scripts/lint.sh` fails if a second production file creates an event tap, if a decision file
      imports Core Graphics, or if anything seizes a device.
- [ ] Accessibility joins Input Monitoring in the Settings Permissions section and in first-run
      onboarding, each with what it powers and what happens without it.
- [ ] Full unit suite and the 34-test UI suite stay green.

## Notes

- Spec: Amendment 4 (`docs/superpowers/specs/2026-12-02-tempered-v2.md#amendments`).
- ADR: [0007](../../adr/0007-keyboard-test-capture.md) — capture is scoped in time, not by device;
  nothing is seized; the escape cannot be swallowed.
- README and AGENTS must record the capability and its risk when the docs pass lands.
