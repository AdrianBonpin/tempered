# 0004: Reading device surfaces outside the Studio RPC

**Status:** Accepted
**Date:** 2026-12-02

## Context

The v1 spec drew a clean boundary: "Firmware flashing, key-test, backlight,
or any surface with no ZMK Studio RPC" was out of scope, because the client
speaks one protocol and nothing else. Research for v2 confirmed the protocol
really does carry nothing beyond core/behaviors/keymap/combos — its only
notifications are `lock_state_changed` and `unsaved_changes_status_changed`;
there is no battery endpoint in the pinned protos, the fork, or the
reference client; there is no key-event or active-layer notification of any
kind.

Two requested features are nevertheless reachable, because the *platform*
exposes what the protocol does not: keystrokes arrive at the Mac as ordinary
HID (the Keyboard Test can observe them, device-scoped, without seizing),
and battery is the Bluetooth SIG Battery Service (readable during an
existing BLE session, one ATT read, never a poll). The choice was to refuse
both features, or to deliberately read those platform channels.

## Decision

Tempered may read device-adjacent surfaces the platform already exposes —
IOKit HID observation for the Keyboard Test, the BLE Battery Service for
battery — under rules that keep the departure honest:

- **Capability-probed, never version-gated** (ADR 0002's pattern): a
  surface that is absent reads as its honest absence ("Battery not reported
  by this firmware"), never as an error and never as a firmware-version
  assumption.
- **Consent-first**: Input Monitoring is requested only when the Keyboard
  Test opens, pre-flighted, with a path to System Settings.
- **Observer-only**: devices are never seized; no privileged helper.
- **Never connect-to-poll**: battery is read only within an existing
  session; Tempered never opens or wakes a link to check it.
- **No global capture**: there is no device-blind fallback that could turn
  a scoped claim into a lie.
- **Never presented as protocol features**: the Studio wire protocol is
  untouched and nothing here may imply server support that does not exist.

## Consequences

What gets easier: battery and the Keyboard Test exist without any firmware
or protocol change; stock ZMK boards work for battery automatically because
BAS is ZMK's default.

What gets harder: two non-protocol input paths must each degrade honestly
and stay testable — the OS drivers (IOKit, CoreBluetooth) live behind
injectable seams, and all verdict-level logic is pure and tested above
them; the Keyboard Test's limits (usage-level glow, inferred layers,
unobservable bindings) must be stated in the surface itself rather than
left for users to discover.

The old rule is now: *no RPC, no protocol surface — but platform channels
are allowed when they degrade honestly.* Any future surface (backlight,
per-position matrix testing) must meet the same rules or wait for the
protocol to grow it.
