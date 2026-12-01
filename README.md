# zmk-studio-native (working title)

A native macOS client for ZMK keyboards, written in **SwiftUI**.

**Status: design decisions captured, not started.** This README is the handoff document for
that work. It is deliberately separate from the `temper-case-and-config` firmware effort so
the two can proceed independently. When the repository is created, this file becomes its
root README.

---

## Why this exists

`AdrianBonpin/zmk-studio-remix` is a fork of `zmkfirmware/zmk-studio` — a Tauri v2 + React
web-technology app. It works, but the goal is a genuinely native macOS application: AppKit
window and menu behaviour, native text input, native accessibility, no WebView.

Tauri already produces a real signed Mach-O bundle, so this is **not** about escaping a web
page. It is about replacing the interface layer entirely.

The wire protocol does **not** change. This is a client rewrite, not a firmware change.

---

## Foundational decision

**Full SwiftUI rewrite**, taken deliberately after the alternatives were costed:

| Option | Outcome |
| --- | --- |
| Keep Tauri (native binary, web UI) | Rejected — keeps a WebView UI |
| Native shell wrapping the existing web UI | Rejected — architecturally what Tauri already does |
| Keep web UI, make the macOS build first-class | Rejected — treats the WebView as acceptable |
| **Full SwiftUI rewrite** | **Chosen** |

### What that decision voids

These were decided for the web app and no longer apply:

- Tailwind 3 vs Tailwind 4, React 18 vs React 19 — no React, no Tailwind
- Playwright end-to-end tests against demo mode — web-only; **XCUITest** replaces it
- Storybook as the repeatable render surface — gone
- Vendoring the fork's TypeScript RPC client — replaced by **SwiftProtobuf** generated
  from the same `.proto` files
- gridline's Tailwind class strings — only **raw values** transfer (see Design language)

---

## Target behaviour

Four interaction patterns were chosen from a study of Keychron Launcher (23 screenshots,
captured live in its device-free demo mode):

1. **Device-free demo mode** — the whole editor runs against a synthetic device with a
   visible demo banner. Enables UI work and screenshots with no hardware attached.
2. **Quick-assign + auto-advance** — select a key, pick a behaviour with sensible defaults,
   it applies immediately and selection advances to the next key in row order.
3. **Plain-English behaviour tooltips** — e.g. "Hold = Layer 1, Tap = Space", derived from
   the firmware's own behaviour metadata.
4. **Import / Export / Reset keymap files** — JSON on disk, diffable, independent of the
   firmware repo.

**Layout** follows Keychron Launcher's information architecture: sidebar navigation, centre
keymap canvas, right rail for layout language and Export/Import/Reset, and a bottom picker
panel. One forced substitution — Launcher's bottom panel is a flat QMK keycode palette,
which cannot work against ZMK's binding model, so that panel becomes the behaviour and
parameter picker.

**First-party Temper support:** both halves —

- *Device profile*: recognise a connected Temper and use its reported layout with
  Temper-appropriate defaults
- *Bundled layout*: ship Temper's physical layout as data so demo mode can render the real
  board with no hardware

---

## Design language

Taken from `gridline`'s desktop app. Because gridline is Tauri + Tailwind 4, only **values**
transfer, not class strings.

### Colour (dark-first)

| Token | Dark | Light |
| --- | --- | --- |
| canvas | `#0A0A0B` | `#FAFAFA` |
| surface | `#18181B` | `#FFFFFF` |
| surface-raised | `#27272A` | `#F4F4F5` |
| border | `#27272A` | `#E4E4E7` |
| border-hover | `#3F3F46` | `#D4D4D8` |
| text | `#FAFAFA` | `#18181B` |
| text-muted | `#A1A1AA` | `#71717A` |
| accent | `#2563EB` | same |
| accent-hover | accent mixed 88% with black | same |
| accent-muted | accent mixed 70% with white | same |

Zinc ramp plus a single blue accent. Status colours are raw: error `red-500`, success
`green-500`, warning `amber-500`, each at `/10` fill and `/30`–`/40` border with a `-300`
foreground.

### Shape by role

This mix is the visual signature — keep it exact.

- Buttons, tags: **pill** (`rounded-full`)
- Inputs, selects, nav items: `rounded-lg`
- Cards, panels, popovers: `rounded-xl`
- Modals / dialogs: `rounded-2xl`, glass (surface at 90% + 12px backdrop blur),
  `ring-1 ring-white/10`, `shadow-2xl`
- Compact toolbar buttons: `rounded-md`, 28×28

Borders are always 1px and are the *only* separation device — no background fills to
separate sections, no shadows on flat controls.

### Type

- Headings: **Outfit**
- Body/UI: **Outfit**
- Monospace (**Space Mono**) reserved for: keycap labels, HID usage codes, layer indices,
  and any code/console surface
- Scale is deliberately tiny: 11–12px dominant, 14px for dialog and page titles
- Weights: `medium` and `semibold` only

> Note: gridline declares a heading font token that Tailwind v4 never turns into a utility,
> so gridline's headings actually render in Outfit. We match what it *renders*, not what its
> CSS says, and put the monospace where it earns its keep in a keyboard editor.

### Motion

150 ms `cubic-bezier(.4,0,.2,1)` for colour transitions; modal entry 200 ms ease-out from
opacity 0 / scale 0.95; settings crossfade 150 ms.

### Character

Flat, dense, near-monochrome. One elevation step, hairline borders, no gradients (except the
dialog interior), no illustration, no decorative texture. "IDE-tight, not cramped."

---

## Firmware RPC surface

The firmware fork (`danielsvane/zmk`, branch `customkeyboards`) extends ZMK Studio beyond
upstream. Anything upstream lacks returns a clean `RPC_NOT_FOUND`, so a client can probe
capability and degrade gracefully.

### Subsystems

- `core` (3), `behaviors` (4), `keymap` (5) — upstream
- **`combos` (6)** — fork-only
- `behaviors` gains `get/set/add/remove_custom_behavior` and
  `check/save/discard_changes` — fork-only

### Combos

```
Combo { repeated int32 key_positions; uint32 layers; BehaviorBinding binding;
        sint32 timeout_ms; sint32 require_prior_idle_ms; bool slow_release; }
Combos { repeated ComboEntry combos; uint32 max_combos; uint32 max_keys_per_combo; }
```

- Operations: `get_combos`, `set_combo`, `add_combo`, `remove_combo`,
  `check/save/discard_changes`. No reorder, no bulk set.
- **No name field.** Identity is the slot index, which is also the virtual key position.
- `max_combos` default **64**, compile-time but **reported at runtime**.
- `layers` is a bitmask; `0` means all layers.
- **Indices are sparse** — empty slots are absent from the list, not present-and-empty.
- `set_combo` on an empty slot creates it.

### Runtime behaviours

```
CustomBehavior { uint32 id; string display_name; string kind; repeated ConfigField config; }
ConfigValue { oneof v { int32; bool; uint32; KeyPositions; BehaviorRef; uint32 hid_usage; } }
```

- **12 slots total: 8 hold-tap + 4 sticky-key.** `CustomBehaviors.max` is the **total**, not
  per-kind — the client must count claimed slots per kind itself.
- `hold-tap` fields: `tapping_term_ms` (0–5000), `quick_tap_ms` (0–5000),
  `require_prior_idle_ms` (**−1**–5000), `flavor` (hold-preferred | balanced | tap-preferred |
  tap-unless-interrupted), `hold_trigger_on_release`, `retro_tap`,
  `hold_trigger_key_positions` (≤32 positions)
- `sticky-key` fields: `release_after_ms` (0–5000), `quick_release`, `lazy`,
  `ignore_modifiers`
- **Sub-bindings are not editable** — hold/tap behaviours and sticky's wrapped key are fixed
  devicetree references. `behavior_ref` and `hid_usage` config variants exist in the proto but
  are never emitted.
- Render forms **generically from the schema** rather than hard-coding either kind.

### Persistence

- Writes go to RAM immediately and are live on the next keypress.
- NVS only on `save_changes`. `discard_changes` reloads from NVS.
- One notification only: `unsaved_changes_status_changed`, sent unsolicited on the selected
  transport. A client must handle frames arriving mid-conversation.
- Combos store the binding as a local id, so in-place edits and reflashes stay valid.
  Behaviours are keyed by pool index, so a firmware change that adds, removes or reorders
  pool slots would shift them.

### Errors

`ADD_COMBO_ERR_NO_SPACE`, `ADD_COMBO_ERR_INVALID_PARAMETERS`,
`REMOVE_COMBO_ERR_INVALID_INDEX`, `SET_COMBO_RESP_INVALID_LOCATION` (index past pool, zero or
too many keys, key position outside the keymap), `SET_COMBO_RESP_INVALID_BEHAVIOR`,
`SET_COMBO_RESP_INVALID_PARAMETERS`, `SAVE_CHANGES_ERR_{NOT_SUPPORTED,NO_SPACE,GENERIC}`,
`ADD_CUSTOM_BEHAVIOR_ERR_NO_SPACE` (no free slot *of that kind*),
`SET_CUSTOM_BEHAVIOR_RESP_NOT_FOUND`, `REMOVE_CUSTOM_BEHAVIOR_ERR_NOT_FOUND`, and the generic
`meta.ErrorConditions{GENERIC, UNLOCK_REQUIRED, RPC_NOT_FOUND, MSG_DECODE_FAILED,
MSG_ENCODE_FAILED}`.

Every write is `SECURED` → `UNLOCK_REQUIRED` unless `studio_unlock` has been pressed.
`list_all_behaviors` is the only unsecured request.

### Known gaps to handle in the UI

- `timeout_ms`, `require_prior_idle_ms` and `layers` are **not range-validated** server-side
- Unknown `ConfigField.key`s are **silently ignored**
- `CustomBehaviors.max` does not tell you per-kind availability

---

## Open questions

1. **Swift ↔ proto toolchain** — confirm `protoc-gen-swift` handles the fork's protos
   (`optional` fields, `oneof`, nested messages, custom options) and which protoc /
   swift-protobuf versions are needed.
2. **Transport UUIDs** — the exact GATT service and characteristic UUIDs ZMK's Studio BLE
   transport uses, and whether pairing is required before use.
3. **Framing layer** — ZMK Studio's frame format (SOF, length, checksum) must be implemented
   exactly; recover it from ZMK source, not by inference.
4. **Serial enumeration** — what a nice!nano presents as on macOS (IOKit paths, VID/PID) and
   whether to filter by USB class or by name.
5. **Project structure** — Xcode project driven by `xcodebuild` vs SwiftPM executable with
   hand-assembled `.app` bundle vs XcodeGen/Tuist.
6. **Minimum deployment target** — determined by which modern SwiftUI APIs the design needs.
7. **XCUITest from the CLI** — whether UI tests can run headless, which matters if tests ever
   run over SSH.
8. **Accessibility for the key canvas** — a 36-key custom-drawn canvas needs explicit focus
   and VoiceOver handling; SwiftUI does not give that for free.
9. **Repo location** — recommend a **new repository** rather than replacing
   `zmk-studio-remix`, so the working web client survives as a fallback and the upstream fork
   stays mergeable.

---

## Reference material

All of it lives in `.research/` in the parent workspace:

| File | Contents |
| --- | --- |
| `keychron-launcher-research.md` | Launcher UX: IA, interaction model, all five picker tabs, accessibility failures |
| `keychron-image-description.md` | Exhaustive description of 23 screenshots |
| `keychron-launcher/*.png` | The screenshots themselves, captured in demo mode |
| `zmk-studio-arch-research.md` | The existing Tauri app's architecture, file by file |
| `studio-client-fork-research.md` | Why the forked TS client cannot be installed from git; protocol compatibility proof |
| `fork-rpc-surface.md` | The full combos / runtime-behaviour RPC surface summarised above |
| `gridline-design-language.md` | Verbatim Tailwind class strings, tokens, component inventory |
| `gridline-macos-signing.md` | The 7-secret signing/notarization pipeline, transferable almost verbatim |
| `zmk-fork-research.md` | What `danielsvane/zmk` actually changes, and what it does not |

## Signing and notarization

Reusable from gridline: two single-arch DMGs (`aarch64-apple-darwin`, `x86_64-apple-darwin`),
Developer ID signing, App Store Connect **API key** notarization via `notarytool`, hardened
runtime, and three WKWebView entitlements — though a native SwiftUI app may not need the
WKWebView entitlements at all, which is worth checking rather than copying.

Seven secrets: `APPLE_CERTIFICATE`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_SIGNING_IDENTITY`,
`KEYCHAIN_PASSWORD`, `APPLE_API_KEY`, `APPLE_API_ISSUER`, `APPLE_API_KEY_CONTENT`.

Two traps worth remembering: `tauri build` notarizes only the `.app`, so a DMG needs its own
notarize-and-staple step; and a config-level `signingIdentity: "-"` produces a valid-looking
ad-hoc build, so verification must assert `Authority=Developer ID Application`.
