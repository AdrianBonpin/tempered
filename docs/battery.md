# Battery

During a Bluetooth LE session the Session section shows the keyboard's battery.
The first read happens when the session becomes live, and a **Refresh** control
asks for another. Both run *inside* the session that already exists, over the link
it already owns, and take the link's one ATT transaction slot so no Studio Frame is
in flight while a level is read. Tempered never opens or wakes a Bluetooth link to
check battery ([ADR 0004](adr/0004-non-rpc-device-surfaces.md)).

## Every channel, not the first one

The read enumerates every Battery Service instance on the link and renders each
distinctly — the half the Mac is connected to, plus each per-half proxy channel
the firmware publishes — because a split keyboard legitimately has more than one
and "first characteristic wins" would label a half's level as the keyboard's.

## What absence says

Three different facts, three different sentences:

| Session | What the Session section says |
| --- | --- |
| Firmware serves no Battery Service | "Battery not reported by this firmware" |
| USB CDC-ACM serial — a tty has no Battery Service | "No battery channel over this connection" |
| A Synthetic Device | nothing: Demo Mode does not pretend to have a battery |

A reported `0%` is labelled as ambiguous rather than printed bare: ZMK's central
half reports 0 for a peripheral it has not heard from, so `0%` may mean this
battery is flat or that the other half is not connected.

## What has been verified, and what has not

Two different claims, kept apart.

The **firmware** flip is confirmed on hardware: after the LEFT half was flashed,
macOS reported `RanTemper … Battery Level: 100%` with Tempered closed, which is the
Battery Service being back and OS-visible (this repository's
[ticket 05](tickets/tempered-v2/05-firmware-battery-flip.md) records the readback).

Tempered's own side is proven as **decisions** with the radio absent — enumerating
every instance, the two honest absences, the `0%` ambiguity, and the rule that no
read exists outside a live session — and seeing *both* halves' levels rendered in
a live Bluetooth session is the one item still open on hardware
([ticket 15](tickets/tempered-v2/15-battery-session.md), whose hardware criterion
is unticked). Nothing here claims otherwise.

## Firmware prerequisite for a Temper

A Temper needs the battery config flip in its own repository before it serves a
level over the host-facing (LEFT) half: the BLE Battery Service, split
battery-level fetching, and the per-half battery proxy, with the peripheral half's
image untouched. It landed in `temper-case-and-config` as
[PR #52](https://github.com/AdrianBonpin/temper-case-and-config/pull/52),
squash-merged as
[`e83f976`](https://github.com/AdrianBonpin/temper-case-and-config/commit/e83f976cf7acd269a96f0b9c3c1b5025e2172931),
with both halves flashed from the same build; this repository's
[ticket 05](tickets/tempered-v2/05-firmware-battery-flip.md) records the config
readback and the on-hardware confirmation. Stock ZMK serves the Battery Service by
default, so a stock board needs nothing.

The trade-off that config flip re-opens — a battery read can wake the keyboard —
was accepted, and the reasoning is recorded where the old rationale stood, in that
repository's own words rather than restated here: PR #52 rewrote the conf comment
in `boards/shields/temper/temper_left.conf`, and it stands at `e83f976`.
