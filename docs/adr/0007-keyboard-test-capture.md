# 0007: The Keyboard Test may capture keystrokes while it is open

**Status:** Accepted
**Date:** 2026-12-03

## Context

[ADR 0004](0004-non-rpc-device-surfaces.md) made the Keyboard Test an **observer**: it reads a
platform surface outside the Studio protocol, never seizes a device, and there is "no global
keyboard capture at all". The v2 spec repeated that in its Constraints and listed global capture as
out of scope. Input Monitoring (a listen-only consent) was the only permission involved.

Using the test on real hardware exposed the gap the rule created. A person opens the Keyboard Test
to find out what a key *does*, presses keys to see them glow — and every one of those presses is
also delivered to whatever app is behind the window. The keystrokes type into the editor, into
Terminal, into a search field; the act of testing the keyboard changes the thing being tested
around. That is the opposite of the surface's purpose, which is to make behaviour legible.

The owner's decision: let the test **capture** the keys it is showing, while it is open.

## Decision

The Keyboard Test gains an optional **capture mode**, enabled from the surface, with these
properties:

- **Accessibility is the consent it needs**, and it is a *second* consent, distinct from Input
  Monitoring (which remains the observer's). Both are user consents; neither is an entitlement, and
  `Signing/Tempered.entitlements` stays empty.
- **Capture is off by default and off whenever the test is not open.** It is scoped *in time* (the
  open test) because it cannot be scoped by device: macOS reports no per-device attribution for
  event taps, so a modifying tap sees every keyboard on the Mac. The surface says so plainly rather
  than implying the capture is limited to the tested keyboard.
- **Nothing is seized.** `kIOHIDOptionsTypeSeizeDevice` stays absent from the tree and `lint`
  keeps failing on it. Capture is a Core Graphics event tap in front of the focused application;
  the IOKit observer keeps reading the same way it always did, so the canvas still lights what is
  pressed.
- **The escape cannot be swallowed.** Capture ends on: the visible Stop; the window losing focus;
  the session ending or the test closing; macOS disabling the tap (timeout or user input); and a
  documented chord that is always passed through. If the tap cannot be installed, the surface says
  why and the test continues observer-only.

## Consequences

**What gets easier.** Testing a key no longer types into the app behind the window, so the test can
be used while something important is on screen. The canvas still lights every press, because the
HID observer is upstream of the tap.

**What gets harder.** There is now a real capability with real risk: while capture is on, other
keyboards' keystrokes are swallowed too, and a person who cannot type must be given a way out that
does not depend on typing — which is why the Stop button is visible and focus loss releases. The
"no global capture" property is gone, so the risk is documented in the README and stated on the
surface instead of being assumed away. Two permissions now appear in onboarding and Settings, each
explained by what it powers and what happens without it. That last point supersedes the commitment
in [ADR 0006](0006-first-run-permission-onboarding.md) to a flow of "one permission, three steps":
the flow is four steps, and ADR 0006's decision — a screen, not a gate, offered once and re-openable
from Settings — stands unchanged.

**We are committed to** capture staying inside the open test, to the lint guard that keeps device
seizing absent, and to the honest sentence on the surface. If a future version cannot keep those,
it should remove capture rather than weaken them.
