# 0002: Capability probing, not version gating

**Status:** Accepted
**Date:** 2026-12-01

## Context

Tempered targets two firmwares with one client: stock ZMK Studio
(`core`, `behaviors`, `keymap` subsystems) and the
`danielsvane/zmk@customkeyboards` fork (adds the `combos` subsystem and
custom-behavior RPCs) that Temper runs. The protocol offers **no version
negotiation at all** — no version message exists in any
`zmk-studio-messages` proto (verified by grep across upstream and fork),
no firmware version constant exists, and upstream's own README lists a
release/versioning strategy as an open TODO.

The only signals a client gets are structural: an unknown subsystem or
request tag answers `meta.ErrorConditions.RPC_NOT_FOUND`; a malformed
payload answers `MSG_DECODE_FAILED`.

## Decision

Tempered never gates features on a firmware version number. At connect
it probes fork-only surface (e.g. `get_combos`,
`get_custom_behaviors`) and reads `RPC_NOT_FOUND` as "unsupported".
Every surface degrades gracefully: a probe that fails disables the
corresponding route, and no user-facing flow assumes a capability the
device did not confirm.

## Consequences

Feature support is discovered rather than declared: a connect-time
round of extra RPCs buys truth instead of a version table. Future fork
additions require new probes. "Your firmware is too old" messaging is
impossible by design — the app can only say "this keyboard does not do
that". Graceful degradation becomes a hard requirement for every route,
not a polish step.
