# Tempered — a native macOS client for ZMK keyboards

**Baseline:** `4e0e6cf877fc997f3b46c27fac7dfbde68a005e1`   **Branch:** `docs/tempered-spec`   **Date:** 2026-12-01

## Problem Statement

ZMK keyboards — Temper first among them — support runtime configuration
through ZMK Studio, but the only desktop client is a web-technology app:
Tauri wraps a React UI in a WebView, so window, menu, text-input, and
accessibility behaviour are web behaviour, not Mac behaviour. That client
also stops short of what the firmware can now do: it cannot edit combos or
runtime behaviours (fork-only surface), has no demo mode, and cannot
import, export, or reset a keymap as a file. A Mac owner who wants to tune
a ZMK keyboard without reflashing must either accept a web page in a
window or stop mid-surface.

## Solution

**Tempered** — a native macOS application (SwiftUI/AppKit, no WebView)
that edits ZMK keyboards over the unchanged ZMK Studio wire protocol. It
connects over BLE or USB, draws the keymap against the keyboard's real
Physical Layout, and offers quick-assign with auto-advance, plain-English
behaviour tooltips, Combos and Behaviours as first-class routes alongside
Keymap, a device-free Demo Mode modelling a Temper, and Export / Import /
Reset of the full editable state as diffable JSON on disk. It runs against
stock ZMK firmware with graceful degradation, against the
`danielsvane/zmk@customkeyboards` fork with its full surface, and ships
as signed, notarized DMGs. The repository is public, Apache-2.0, and
describes itself: README, AGENTS.md, LICENSE + NOTICE, SECURITY.md, CI.

## User Stories

1. As a keyboard owner, I want to connect to my ZMK keyboard over BLE,
   so that I can edit it without a cable.
2. As a keyboard owner, I want to connect over USB (CDC-ACM serial), so
   that I can edit when BLE is unavailable or inconvenient.
3. As a keyboard owner, I want available keyboards listed with their
   names, so that I pick mine with confidence.
4. As a keyboard owner, I want the lock state visible with clear
   instructions to press `studio_unlock`, so that I know why edits are
   blocked and how to unblock them.
5. As a keyboard owner, I want my keymap drawn against the keyboard's
   real Physical Layout — positions, sizes, rotations — so that what I
   see matches what I press.
6. As a keyboard owner, I want to select a key, pick a behaviour whose
   parameters arrive pre-filled with defaults derived from the
   behaviour's own metadata, and have it apply immediately with selection
   advancing to the next key in row order, so that remapping a row is
   fast.
7. As a keyboard owner, I want ⌘Z to write back the binding I just
   changed, so that a wrong quick-assign costs a keystroke, not a re-do.
8. As a keyboard owner, I want plain-English tooltips on behaviours
   ("Hold = Layer 1, Tap = Space") derived from the firmware's own
   metadata, so that I can choose without knowing ZMK syntax.
9. As a keyboard owner, I want every parameter validated before anything
   reaches the wire, so that the firmware's unvalidated fields can never
   receive nonsense.
10. As a keyboard owner, I want layers selectable and creatable within the
    limits the firmware reports, so that I cannot add a layer the
    keyboard will drop.
11. As a combo user, I want a Combos route where I can add, edit, and
    remove combos — key positions, binding, timeout, prior-idle, layer
    mask, slow-release — so that chords are editable without reflashing.
12. As a combo user, I want combo slots shown truthfully — sparse
    indices, slot identity, capacity — so that I always know what is
    used and what is left.
13. As a behaviours user, I want a Behaviours route where I can create
    hold-tap and sticky-key behaviours from the firmware's own schema,
    with per-kind slot availability visible, so that I never hit
    NO_SPACE confused.
14. As a keyboard owner, I want Save and Discard Unsaved Changes visible
    whenever changes exist, so that RAM-live edits never surprise me.
15. As a keyboard owner, I want the unsaved-changes indicator driven by
    the firmware's unsolicited notification — even one arriving
    mid-conversation — so that it is always truthful.
16. As a keyboard owner, I want to be warned when quitting or
    disconnecting with unsaved changes, so that I do not lose work.
17. As a keyboard owner, I want Export to write the full editable state
    as versioned, diff-stable JSON, so that I can back up, diff, and
    version my keyboard.
18. As a keyboard owner, I want Import to validate a document against
    the connected keyboard before applying anything, so that a bad file
    changes nothing.
19. As a keyboard owner, I want the right-rail Reset to restore Stock
    Settings behind a strong confirmation that mentions Export, so that
    a reset is deliberate and never accidental.
20. As a Temper owner, I want Tempered to recognize my Temper and use
    its Physical Layout with Temper-appropriate defaults, so that first
    connect already feels configured.
21. As a person without hardware, I want a Demo Mode — the full editor
    against a synthetic Temper under a visible banner — so that I can
    explore, screenshot, and evaluate before owning the hardware.
22. As a VoiceOver user, I want the key canvas fully navigable — labels,
    values, actions, row and layer rotors — so that editing never
    requires a mouse.
23. As an owner of a stock (non-fork) ZMK keyboard, I want fork-only
    routes to be absent or visibly disabled rather than broken, so that
    Tempered works against any ZMK Studio keyboard.
24. As a keyboard owner, I want transport failures (BLE drop, serial
    unplug) surfaced with reconnect offered, so that a lost connection is
    recoverable, not fatal.
25. As a keyboard owner, I want protocol hiccups (`MSG_DECODE_FAILED`,
    oversized frames, slow responses) to degrade into visible errors, so
    that the editor never hangs or freezes.
26. As a Mac user, I want native windows, menus, shortcuts, and text
    editing, so that Tempered behaves like every other Mac app.
27. As a Mac user, I want the app to honor my system appearance with
    dark-first design tokens, so that it matches how I run my Mac.
28. As a first-run user with nothing connected, I want a connect screen
    offering both real transports and Demo Mode, so that the app is
    useful from the first launch.
29. As a first-run combo user with no combos, I want the Combos route to
    say the keyboard has none and offer to add one, so that emptiness
    explains itself.
30. As an owner of a densely-layered keymap, I want the canvas, picker,
    and export to stay responsive and correct at every layer, so that
    scale never degrades the editor.
31. As a public-repo visitor, I want a README that says what Tempered
    is, how to build it, how Demo Mode works, and where the license and
    security policy live, so that I can evaluate and contribute.
32. As a contributor (human or agent), I want an AGENTS.md with build,
    test, and workflow conventions, so that work in the repo is
    consistent.
33. As a security-conscious user, I want a SECURITY.md disclosure
    policy and a Developer-ID-signed, notarized release, so that I can
    trust what I run and know how to report a problem.
34. As a release user, I want two single-arch DMGs (aarch64 and x86_64),
    notarized and stapled, so that the download runs without Gatekeeper
    complaints.

## Constraints & Non-Negotiables

- **Native macOS only.** SwiftUI/AppKit; no WebView, no web UI. The wire
  protocol is untouched — this is a client, not a firmware change.
- **macOS 14.0 minimum** (NavigationSplitView, `@Observable`,
  `.inspector`, `.onKeyPress`).
- **XcodeGen-managed project** — `project.yml` in git, the generated
  `.xcodeproj` never committed ([ADR 0001](../adr/0001-xcodegen-managed-project.md)).
- **Capability probing, never version gating** — the protocol has no
  version negotiation; `RPC_NOT_FOUND` is the only "unsupported" signal
  ([ADR 0002](../adr/0002-capability-probing-not-version-gating.md)).
- **Validate before writing.** The firmware does not range-check
  `timeout_ms`, `require_prior_idle_ms`, or `layers`, silently ignores
  unknown config keys, and reports slot `max` as a total — the client
  owns all of that validation.
- **Wire discipline.** BLE writes ≤ ATT_MTU−3; request frames stay small
  (never assume firmware buffer sizes); responses are GATT indications
  confirmed one at a time; correlation is by `request_id`; unsolicited
  notifications are handled mid-conversation.
- **Lock-gated editing.** No write is offered while locked; lock state is
  visible and instruction-rich.
- **Demo Mode is always banner-marked.** No one may mistake the
  synthetic device for their keyboard.
- **Destructive verbs behind strong confirms** — Reset offers Export
  first; Discard names what it drops.
- **Design language: gridline's raw values.** Colour tokens (dark +
  light), shape-by-role (pill buttons, `lg` inputs, `xl` panels, `2xl`
  glass dialogs), 1px borders as the only separation device, Outfit for
  UI with Space Mono reserved for keycap labels, HID usage codes, and
  layer indices, the tiny type scale, and the 150 ms motion curve.
  **Two light values depart from gridline, deliberately** — light
  `textMuted` #52525B and light `accentMuted` #2563EB, plus a Tempered
  role `onAccent` — because gridline's light pairs fail WCAG AA at this
  type scale (2.44–4.40:1 against a 4.5:1 target). Recorded in
  `docs/design-tokens.md`; restoring gridline's values fails the
  contrast tests. (Amended at implementation.)
- **IA: Keychron Launcher's shell.** Sidebar routes (Keymap / Combos /
  Behaviours), centre canvas, right rail (Physical Layout selector,
  Export / Import / Reset, Save / Discard), bottom Behaviour Picker —
  never a flat keycode palette.
- **Bundled Temper layout is generated, never hand-copied** — a
  committed script derives it from the firmware repo's declared
  Physical Layout, and a staleness check fails the build on drift (the
  house rule: generated artifacts cannot silently go stale).
- **Public repo hygiene.** Apache-2.0 + NOTICE; no secrets in-tree —
  the seven Apple signing secrets live only in CI variables.
- **XCUITest on Demo Mode is part of the definition of done** for the
  E2E flows, with the GUI-login-session requirement documented.
- **No telemetry, no accounts, no localization in v1.**
- **The UI never blocks on RPC I/O.** Transport work happens off the main
  thread; in-flight writes are visibly in flight rather than assumed, so
  the editor stays responsive at any layer count.

## Boundaries

**In scope**

- The Tempered app: BLE + USB transports, connect/handshake, Keymap /
  Combos / Behaviours routes, Behaviour Picker, tooltips, undo for
  bindings, save/discard, export/import/reset, Temper recognition and
  bundled layout, Demo Mode with one synthetic device (Temper).
- The release pipeline: XcodeGen → `xcodebuild` archive → Developer ID
  sign → `notarytool` → staple → two single-arch DMGs.
- The repository as a public project: refreshed README, AGENTS.md,
  LICENSE + NOTICE, SECURITY.md, CI (build + unit tests), `.gitignore`,
  and the XcodeGen `project.yml`.

**Out of scope**

- Firmware changes of any kind (the wire protocol is unchanged).
- Windows and Linux builds.
- Firmware flashing, key-test, backlight, or any surface with no ZMK
  Studio RPC.
- Multi-window editing, an auto-update mechanism (open question),
  localization, telemetry, and a second synthetic demo device.

## Implementation Decisions

- **Repository**: `AdrianBonpin/tempered`, GitHub, public, `prod` trunk,
  feature-branch → PR → squash-merge. This spec is the governing
  document; the seeded handoff README is historical and is refreshed as
  part of this work.
- **Structure**: XcodeGen `project.yml` with three targets — app, unit
  tests, XCUITest UI tests. Swift 6 / SwiftUI with AppKit interop where
  the platform requires it (menus, canvas accessibility escape hatch).
- **Protocol codegen**: SwiftProtobuf 1.41.0. A committed script runs
  `protoc` with include root `proto/zmk` over the
  `danielsvane/zmk-studio-messages@customkeyboards` protos (pinned to
  the same revision the firmware builds) and commits the `.pb.swift`
  output. The protos are Swift-clean: oneofs everywhere, exactly one
  `optional` field, no nested messages, no custom options.
- **Wire grammar** (recovered from firmware source, not inferred — see
  `app/src/studio/msg_framing.*` in the fork):

  ```
  frame   := SOF byte* EOF
  byte    := ESC any | any-but-(SOF|ESC|EOF)
  SOF=0xAB  ESC=0xAC  EOF=0xAD     ; no length field, no checksum
  ```

- **Transports**: one Frame-carrying Transport protocol with two real
  implementations and one synthetic. BLE via CoreBluetooth — scan
  filtered on service
  `00000000-0196-6107-c967-c5cfb1c2482a`, characteristic `...0001-...`,
  write-in / indicate-out, link must be encrypted (standard ZMK
  pairing). Serial via IOKit — enumerate CDC-ACM ports, user picks, baud
  irrelevant. No VID/PID auto-discovery exists in the protocol; port
  choice is the user's.
- **RPC client**: `request_id` correlation, a notification pump for
  unsolicited frames, lock state from `getLockState` +
  `lockStateChanged`, and a connect-time capability prober
  (`get_combos`, `get_custom_behaviors`; `RPC_NOT_FOUND` ⇒ route
  disabled). Handshake also runs `getDeviceInfo` and loads behaviour
  metadata via `list_all_behaviors` + `getBehaviorDetails`.
- **Behaviour Picker**: populated from firmware metadata, searchable,
  grouped; parameter editors generated from the metadata and the fork's
  `ConfigSchema` (int range, enum options, bool, key positions) — no
  per-behaviour hard-coding. Client-side validation covers hold-tap /
  sticky ranges (including the −1 floor on `require_prior_idle_ms`),
  layer masks, `0`-means-all-layers, per-kind slot counting from the
  total `max`, and `hold_trigger_key_positions` ≤ 32.
- **Layers**: selectable, creatable, and removable within the
  firmware-reported bounds — the Reserved Layer mechanism is what makes
  runtime creation possible, and the client never offers a layer the
  keyboard cannot hold.
- **Canvas**: keycaps drawn from `getPhysicalLayouts` (centi-units,
  rotation origins honored), custom-drawn with an accessibility
  representation and row/layer rotors; zoom controls; one layer visible
  at a time with a layer strip.
- **Keymap document**: versioned JSON covering the full editable state —
  keymap layers with bindings, combos, custom behaviours with config,
  active Physical Layout reference (by name; geometry is firmware
  data, never embedded), device name. Stable field order and formatting
  so diffs are meaningful. Import validates against the connected
  keyboard's capabilities and limits, then applies through the same
  writes the editor uses; failures report **never silently partial and
  never as though nothing was applied** — the wire has no transaction,
  so a failure midway reports exactly which items landed and which did
  not. (Amended at implementation: the original wording, "without
  partial application", cannot hold for a multi-request write on a
  protocol with no transaction; see `KeymapArchiveOutcome`.)
- **Undo**: binding edits only; ⌘Z / ⇧⌘Z write the prior binding back;
  cleared on disconnect and discard.
- **Reset**: right rail, `core.resetSettings` behind a strong confirm
  that mentions Export. Discard Unsaved Changes is a separate,
  always-visible control (`discard_changes` per subsystem).
- **Synthetic Device**: an in-process implementation of the full RPC
  surface modelling a Temper (bundled layout, realistic defaults),
  scriptable into personas — stock-upstream (`RPC_NOT_FOUND` answers)
  and locked — for tests and demo.
- **Temper recognition**: by reported device name at connect; the Temper
  profile supplies the bundled Physical Layout and the Behaviour
  Picker's defaults. The bundled layout is generated from
  `temper-case-and-config`'s declared Physical Layout by committed
  script, staleness-checked.
- **Release**: gridline's pipeline without the WKWebView entitlements
  unless verification shows they are needed — two single-arch DMGs,
  Developer ID, `notarytool` with an App Store Connect API key, staple;
  verification asserts `Authority=Developer ID Application`, never
  ad-hoc `-`.
- **CI**: GitHub Actions on PRs — `xcodegen` + build + unit tests.
  XCUITest runs primarily on a local GUI session (works over SSH with a
  console login; no headless substitute exists); hosted-runner viability
  is recorded as an open question, not an assumption.
- **Repo scaffold (all committed as part of this work)**: refreshed
  public README; AGENTS.md (build/test commands, XCUITest GUI-session
  note, branching conventions, glossary/ADR/spec pointers);
  Apache-2.0 LICENSE + NOTICE (crediting the ZMK Studio
  protocol/messages, gridline's design language, and Keychron
  Launcher's IA inspiration); SECURITY.md (disclosure policy, supported
  releases); `.gitignore` covering XcodeGen and build artifacts.

## Testing Decisions

**Approved seams** — one public interface per significant module:

1. **Frame codec** — bytes ↔ protobuf envelope. Catches stuffing
   round-trips and SOF/ESC/EOF edge cases against golden vectors built
   from the recovered grammar. Misses transport quirks (MTU chunking,
   indication confirmation).
2. **Transport + RPC client** — scripted byte streams, no real
   CoreBluetooth/IOKit. Catches `request_id` correlation,
   mid-conversation notifications, unlock gating, error mapping,
   capability probing. Misses real OS transport behavior, which is
   verified manually against real hardware.
3. **Synthetic Device** — scriptable personas (Temper-fork,
   stock-upstream, locked). Catches client correctness against a
   faithful server; doubles as the fixture for seams 2 and 6. Misses
   real firmware bugs; its own fidelity is tested against recorded
   protocol expectations.
4. **Device model + capability degradation** — route availability and
   validation derivable from a probed capability set. Catches graceful
   degradation (upstream persona ⇒ Combos route disabled) and the
   client-side validation owed for the firmware's known gaps. Misses
   rendering.
5. **Keymap document** — export/import round-trip. Catches format
   stability, diff-stability, reject-invalid-without-partial-apply.
   Misses visual state.
6. **XCUITest on Demo Mode (E2E)** — critical flows: connect-to-demo,
   quick-assign + auto-advance, combo add/edit, unsaved-changes flow,
   export/import round-trip. Catches the joined-up UI including
   accessibility reachability. Misses hardware transports.

**What makes a good test here**: public behavior with independently
derived expected values — golden frames from the documented grammar,
persona scripts, round-tripped documents. No mocks of internals.

**Prior art in the workspace**: temper-case-and-config's
build-verifies-everything pattern (staleness checks fail the build, as
the bundled-layout generator must), and gridline's signed-release
assertions (`Authority=Developer ID Application`, not a config-level
ad-hoc `-` that looks valid).

**E2E: OPTED-IN** — XCUITest critical flows against Demo Mode, per the
seam list above. The GUI-login-session constraint is documented in
AGENTS.md so the requirement does not surprise anyone.

## Migration & Rollback

Greenfield: no existing users to migrate, and the web client
(`zmk-studio-remix`) remains untouched as the fallback. The app never
holds authoritative state — the keyboard does (NVS) and the user's disk
does (exported documents) — so "rollback" for a user means: stop using
Tempered, restore firmware with Reset (stock) or re-import a document.
The keymap document is schema-versioned from the first release, so
future format changes migrate deliberately. Repository rollback is the
normal revert-via-PR flow; releases are immutable once notarized and
stapled.

## Docs & Communication

- **Root README** (refreshed, replacing the seeded handoff text): what
  Tempered is, Demo Mode pitch, build instructions, protocol notes with
  the framing grammar, license/security pointers. Consumers: the
  public, contributors.
- **AGENTS.md**: build/test commands, XCUITest GUI-session note,
  branching conventions, pointers to GLOSSARY, ADRs, this spec.
  Consumers: the maintainer and agents.
- **LICENSE (Apache-2.0) + NOTICE**: attribution for the ZMK Studio
  protocol/messages, gridline's design language, and Keychron
  Launcher's IA inspiration. Consumers: anyone redistributing.
- **SECURITY.md**: how to disclose, supported releases. Consumers:
  reporters.
- **GitHub Releases**: two DMGs per tagged release, release notes
  included. Consumers: downloaders.

## Domain Model

- **GLOSSARY.md** (committed with this spec): Tempered, Demo Mode,
  Synthetic Device, Transport, Frame, Capability Probe, Quick-assign,
  Behaviour Picker, Slot, Unsaved Changes, Stock Settings — plus the
  carried firmware-repo terms Keymap, Binding, Keycode, Physical
  Layout, Reserved Layer.
- **ADR 0001** — XcodeGen-managed project.
- **ADR 0002** — capability probing, not version gating.

## Open Questions

1. **Bundle identifier and user-visible display name** — owner: user —
   before the first Developer-ID signed build. Working default:
   `com.adrianbonpin.tempered`, display name "Tempered".
2. **Auto-update mechanism (e.g. Sparkle) or none** — owner: user —
   before the first public release.
3. **XCUITest viability on hosted GitHub macOS runners** — owner:
   implementer — during CI setup; fallback is local-only UI tests,
   already documented.
4. **Entitlements beyond the minimal hardened-runtime set** — owner:
   implementer — at release-pipeline build; verify, do not copy
   gridline's WKWebView set.
5. **A second, non-Temper synthetic demo device** — owner: user —
   post-v1, only if generic-ZMK demo evidence is wanted.
