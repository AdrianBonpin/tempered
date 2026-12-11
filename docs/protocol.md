# Protocol notes

Tempered speaks ZMK Studio's protocol unchanged. This page records the wire rules
that shape the client — the parts a contributor needs before touching transport,
RPC, or validation code.

- [Frame grammar](#frame-grammar)
- [Wire discipline](#wire-discipline)
- [Transports](#transports)
- [Subsystems](#subsystems)
- [Persistence](#persistence)
- [Validation the client owes](#validation-the-client-owes)
- [Message codegen](#message-codegen)
- [Bundled Physical Layout](#bundled-physical-layout)

## Frame grammar

Every message travels inside a frame. There is no length field and no checksum —
frames are delimited, and reserved bytes inside the payload are escaped:

```
frame   := SOF byte* EOF
byte    := ESC any | any-but-(SOF|ESC|EOF)

SOF = 0xAB    ESC = 0xAC    EOF = 0xAD
```

An `ESC` means "the next byte is literal", so a payload byte that happens to be
`0xAB`, `0xAC`, or `0xAD` is sent as `0xAC` followed by itself. A frame carries
exactly one serialised protobuf message.

This grammar is recovered from firmware source, not inferred; the codec is proven
against golden vectors built from it. Never infer protocol behaviour from a client
library — recover it from firmware source, and pin expected values in tests to the
documented grammar.

## Wire discipline

- BLE writes stay within `ATT_MTU − 3`; request frames stay small, and the client
  never assumes a firmware buffer size.
- BLE responses arrive as GATT indications and are confirmed one at a time.
- Requests are correlated by `request_id`.
- Unsolicited notifications (`lockStateChanged`, `unsaved_changes_status_changed`)
  arrive on the same transport at any moment, including mid-conversation, and
  must be handled as they land.
- Every write is `SECURED`: it answers `UNLOCK_REQUIRED` until `studio_unlock` has
  been pressed on the keyboard. No edit is offered while locked.
- The UI never blocks on RPC I/O. Transport work happens off the main thread and
  in-flight writes are shown as in flight.

## Transports

- **BLE** via CoreBluetooth: scan filtered on service
  `00000000-0196-6107-c967-c5cfb1c2482a`, with the characteristic whose UUID
  shares that base and ends in `0001`, write-in / indicate-out, over an encrypted
  link (standard ZMK pairing).
- **USB** via IOKit: CDC-ACM ports are enumerated and **you** pick the port — the
  protocol has no VID/PID discovery, so port choice is the user's. Baud rate is
  irrelevant.

## Subsystems

| Subsystem | ID | Availability |
| --- | --- | --- |
| `core` | 3 | Upstream |
| `behaviors` | 4 | Upstream, extended by the fork with custom-behavior RPCs |
| `keymap` | 5 | Upstream |
| `combos` | 6 | Fork only |

Combos are a slot pool: `max_combos` defaults to 64 (compile-time, reported at
runtime), indices are **sparse** — an empty slot is absent from the list, not
present-and-empty — and identity *is* the index. `layers` is a bitmask where `0`
means all layers. `set_combo` on an empty slot creates it.

Runtime behaviours are a pool too: 12 slots, 8 hold-tap and 4 sticky-key, but
`CustomBehaviors.max` reports the **total**, not per-kind, so the client counts
claimed slots by kind itself. Their forms are rendered generically from the
firmware's `ConfigSchema`, never hard-coded per behaviour.

## Persistence

Writes land in RAM immediately and are live on the next keypress; NVS only on
`save_changes`, and `discard_changes` reloads RAM from NVS. The unsaved-changes
indicator is therefore driven by firmware truth, not by the client's own
bookkeeping.

Tempered's own state is kept apart from the keyboard's, and apart from each other:

- **Profiles** — one schema-versioned JSON container at
  `~/Library/Application Support/Tempered/Profiles/profiles.json`
  ([Profiles](profiles.md)).
- **Exported documents** — ordinary JSON files the user chooses a home for
  ([the keymap document](keymap-document.md)).
- **The Settings preference** — a single `UserDefaults` key (`modifierDisplay`), a
  preference and not a document.

None of the three is ever treated as the keyboard's live state; applying a Profile
ends in Unsaved Changes like any Import.

## Validation the client owes

The firmware does not defend itself everywhere, so Tempered validates before
anything reaches the wire:

- `timeout_ms`, `require_prior_idle_ms` (including its `−1` floor), and `layers`
  are not range-checked server-side.
- Unknown `ConfigField.key`s are silently ignored rather than rejected.
- `hold_trigger_key_positions` is capped at 32 positions.
- Slot capacity must be counted per kind, from a total.

Errors map to visible outcomes: `RPC_NOT_FOUND` disables a section,
`MSG_DECODE_FAILED` and oversized or slow responses surface as errors, and
`UNLOCK_REQUIRED` sends the user to the unlock instruction rather than a dead end.

## Message codegen

The Swift message types in `Sources/Tempered/Protocol/Generated/` are generated and
committed, never hand-edited. They come from the pinned protos in `proto/zmk/` — a
verbatim copy of `danielsvane/zmk-studio-messages@d06625ce` (the revision the
firmware builds), carrying upstream's `core`, `behaviors` and `keymap` messages
plus the fork's `combos` and custom-behaviour extensions.

The protos are vendored so regeneration needs no network and so the pin is a commit
rather than a branch tip that can move; [proto/README.md](../proto/README.md)
records the provenance and how to verify the copy.

```sh
./scripts/proto-codegen.sh           # regenerate (needs protoc + protoc-gen-swift 1.41.0)
./scripts/proto-codegen.sh --check   # fail if the committed output is stale
```

The runtime and the generator are pinned together: `project.yml` resolves
SwiftProtobuf at exactly `1.41.0`, and the script refuses any other
`protoc-gen-swift`. Regeneration is byte-stable, so a diff after running it is a
real change — a moved pin or a toolchain mismatch — not noise.

## Bundled Physical Layout

The Temper layout ships as generated data, never hand-copied. The source is the
firmware's own declaration — the `physical_layout0` node of
`boards/shields/temper/temper.dtsi`, vendored verbatim in
[`firmware/temper.dtsi`](../firmware/temper.dtsi) at
`AdrianBonpin/temper-case-and-config@f7b1b4f` (provenance and the verification
recipe: [firmware/README.md](../firmware/README.md)).

The generator transcribes its 36 `key_physical_attrs` cells into the protocol's own
`zmk.keymap.PhysicalLayout` shape, in centi-units and centi-degrees exactly as the
wire reports them, so the bundled geometry and a connected keyboard's geometry are
one type and can be compared.

```sh
./scripts/layout-codegen.sh           # regenerate Sources/Tempered/Device/Generated/TemperLayout.swift
./scripts/layout-codegen.sh --check   # fail if the committed output is stale
```

`--check` is part of `scripts/check.sh` and of CI, so editing the vendored source
without regenerating is a red build rather than a stale bundle, and
`TemperLayoutTests` pins hand-derived geometry so a silent misparse fails the unit
tests instead of painting a wrong keycap. Nothing here draws anything: the canvas
owns rendering.
