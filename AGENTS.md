# AGENTS.md

Conventions for anyone — human or agent — working in the Tempered repository.
Read this before changing code. The governing documents are
[the v1 spec](docs/superpowers/specs/2026-12-01-tempered-native-client.md) and
[the v2 spec](docs/superpowers/specs/2026-12-02-tempered-v2.md); where this file
and a spec disagree, the spec wins.

## Orientation

| Document | What it settles |
| --- | --- |
| [GLOSSARY.md](GLOSSARY.md) | The project's vocabulary and its retired terms |
| [ADR 0001](docs/adr/0001-xcodegen-managed-project.md) | `project.yml` is the source of truth; the `.xcodeproj` is generated and never committed |
| [ADR 0002](docs/adr/0002-capability-probing-not-version-gating.md) | Features are probed at connect, never gated on a firmware version |
| [ADR 0003](docs/adr/0003-profiles-stored-app-side.md) | Profiles are app-stored data, and never the keyboard's live state |
| [ADR 0004](docs/adr/0004-non-rpc-device-surfaces.md) | Battery and the Keyboard Test read platform channels, under honest-degradation rules |
| [ADR 0005](docs/adr/0005-offline-import-consequence-retired.md) | ADR 0003's decision stands; its "offline import" consequence is retired, because the file actions live in a session |
| [ADR 0006](docs/adr/0006-first-run-permission-onboarding.md) | Input Monitoring is offered once at first run, and the Settings pane gains a Permissions section — without becoming a gate, a second preference or a launch-time ask |
| [ADR 0007](docs/adr/0007-keyboard-test-capture.md) | The Keyboard Test may capture keys while it is open, under a second (Accessibility) consent, scoped in time rather than by device — never a seized device |
| [Design tokens](docs/design-tokens.md) | The token table with its gridline sources, the font fallbacks, and the generated app icon |
| [v1 spec](docs/superpowers/specs/2026-12-01-tempered-native-client.md) | Problem, solution, constraints, testing seams, open questions |
| [v2 spec](docs/superpowers/specs/2026-12-02-tempered-v2.md) | Profiles, Settings, battery, the Keyboard Test, and the editor's rough edges |
| [v1 tickets](docs/tickets/tempered-native-client/README.md) | The v1 build order and per-ticket scope |
| [v2 tickets](docs/tickets/tempered-v2/README.md) | The v2 build order and per-ticket scope |
| [Onboarding tickets](docs/tickets/onboarding-permissions/README.md) | The first-run flow, both consents it offers, and the Settings Permissions section |

Beyond those, the user-facing detail lives in `docs/` and is linked from the
front page: [features](docs/features.md),
[profiles](docs/profiles.md), [the Key Selector](docs/key-selector.md),
[permissions](docs/permissions.md),
[the Keyboard Test](docs/keyboard-test.md), [battery](docs/battery.md),
[Demo Mode](docs/demo-mode.md), [protocol notes](docs/protocol.md),
[design](docs/design.md), [building](docs/building.md) and
[release](docs/release.md). README.md is the front page for someone who has not
installed the app yet; it should not accumulate again.

Naming: the application is **Tempered**. `zmk-studio-native` is a retired working
title — do not reintroduce it in code, docs, bundles, or commit messages. The
glossary's `_Avoid_` lists are binding: say Demo Mode (not "offline mode"),
Synthetic Device (not "mock device"), Frame (not "packet"), Capability Probe (not
"version check"), Quick-assign (not "remap mode"), Slot (not "row"), Unsaved
Changes (not "dirty state"), Stock Settings (not "factory reset"), Profile (not
"preset"), Key Selector (not "keycode palette"), and Keyboard Test (not "test
matrix", which is VIA's firmware-RPC feature and deliberately not built). The
sidebar section over Keymap / Combos / Behaviours / Keyboard Test is **Editor** —
"Routes" is retired from user-facing copy.

## Prerequisites

- macOS 14.0 or later; Xcode 16 or later (Swift 6 toolchain).
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.
- `protoc` plus `protoc-gen-swift` (SwiftProtobuf 1.41.0) — needed only to
  regenerate the committed `.pb.swift` messages, not to build.
- Python 3 (`python3`, as a macOS toolchain provides) — needed to regenerate
  the committed bundled Temper layout from `firmware/temper.dtsi`, and to hold
  the machine-wide test lock, not to build the app. The layout's staleness check
  runs in `scripts/check.sh` and in CI, and needs neither a firmware checkout nor
  the network.

## Generate, build, test

The project is generated from the committed `project.yml`; there is no
`.xcodeproj` in git and none should be added ([ADR 0001](docs/adr/0001-xcodegen-managed-project.md)).

```sh
xcodegen generate                                   # always after a clone and after any project.yml change
xcodebuild -list -project Tempered.xcodeproj        # authoritative scheme and target names
xcodebuild -project Tempered.xcodeproj -scheme Tempered \
           -destination 'platform=macOS' -configuration Debug build
xcodebuild -project Tempered.xcodeproj -scheme Tempered \
           -destination 'platform=macOS' test       # unit + UI test targets
```

Notes:

- Scheme and target names live in `project.yml`. After changing it, re-run
  `xcodegen generate` and read `xcodebuild -list` rather than assuming a name.
- The project defines three targets: the app, unit tests, and XCUITest UI tests.
- Conventional helper scripts live under `scripts/` (generate/build/lint/test
  wrappers, the protobuf codegen, the bundled-layout generator with its
  staleness check, and the release pipeline). Prefer a script when one exists for
  the job; the `xcodegen` → `xcodebuild` commands above are what they wrap, so
  this file stays correct if a script is renamed.
- `scripts/check.sh` is the gate and runs, in order: bundled-layout staleness →
  icon slots → lint → generate → build → unit tests. A new gate stage belongs
  there *and* in `.github/workflows/ci.yml`, which runs the individual scripts
  rather than `check.sh` so each stage keeps its own name in the CI log; the two
  are kept stage for stage. Do not weaken a stage to make CI green.
  The lint stage is not a style pass: it runs **seven source guards**, each a grep
  or awk over source that a test bundle could not make. In order: the Frame codec
  imports nothing; no file under `Tests/` reads the checkout; every
  `CriticalFlows` entry resolves to a test method that exists, and no two entries
  claim the same number; the Key Selector's
  drawn keyboard records its provenance and reads no firmware layout; no test
  class declares the same `func test…` name twice; the Keyboard Test never
  names `kIOHIDOptionsTypeSeizeDevice` and its decision files import no platform
  framework; and exactly one production file creates the keyboard event tap
  (`CoreGraphicsEventTap.swift`) — the guard also fails if that file loses the
  call, so capture cannot be deleted by accident and leave a green rule behind.
  Each rule carries its reason above it in `scripts/lint.sh` — read that before
  changing one.
- Generated artefacts — `Tempered.xcodeproj`, `build/`, `DerivedData`, `.pb.swift`
  output produced by a codegen run into a scratch directory — stay out of git.
  Committed generated code (the protocol messages, the bundled Temper layout) is
  committed deliberately, and must be reproducible from its script.
- App data is not a generated artefact, and is not in the tree. Profiles are one
  schema-versioned JSON container at
  `~/Library/Application Support/Tempered/Profiles/profiles.json`, written
  atomically, and the Settings pane's one preference is a single `UserDefaults`
  key (`modifierDisplay`). Both sit outside the checkout and outside every
  TCC-protected folder, so neither is committed, regenerated by a script, or
  relevant to the Documents-folder prompt below. Nothing stores or tracks a
  Profile as the keyboard's live state ([ADR 0003](docs/adr/0003-profiles-stored-app-side.md)).

Where build products live, and why it matters:

- `scripts/_common.sh` keeps DerivedData **outside the checkout**, under
  `~/Library/Caches/Tempered/DerivedData-<checkout>-<path-hash>`. It is keyed by
  the checkout's own path, so worktrees building in parallel never share one
  DerivedData, and a clone anywhere works. Do not move it back inside the repo:
  a checkout under `~/Documents` is inside a macOS-protected folder (TCC,
  `kTCCServiceSystemPolicyDocumentsFolder`), and an app launched from there is
  prompted for access to its own bundle resources on every run. `.build/` is
  still gitignored because older worktrees have DerivedData there — those
  directories are stale, not the live build output. Override with
  `DERIVED_DATA=/some/path`.
- Local builds are signed with a real development identity when the keychain has
  one: `Apple Development` first, then `Developer ID Application`, then ad-hoc.
  Ad-hoc signing (the default in `project.yml`) leaves the app's designated
  requirement as a bare `cdhash H"…"`, which changes on every rebuild, so macOS
  cannot match a permission it already granted and re-asks for it each time a
  local build runs. A real identity anchors that requirement to the certificate
  and team, so a grant survives rebuilds. The same scripts run in CI, where no
  certificate exists: ad-hoc is the fallback, and
  `TEMPERED_CODE_SIGN_IDENTITY=none` forces it so that path can be tested. This
  is local development signing only — release artifacts need Developer ID plus
  hardened runtime and belong to the release pipeline (ticket 24).

## Tests never read the checkout, and never run two at a time

Two harness rules, both learned the hard way. Both are enforced by scripts, not
trust.

**No test reads the checkout at run time.** The unit-test bundle is app-hosted
(`TEST_HOST` is `Tempered.app`), so every file an XCTest touches is touched *by
the app*, under its bundle identifier and its TCC identity. This repository
usually lives under `~/Documents`, so a test that read a source file from the
checkout made the app ask for Documents-folder access on every
`xcodebuild test` — a prompt loop with nothing to do with anything the app does.
Tests may read the built product through `Bundle.main` (it lives in DerivedData,
outside any protected folder) and nothing else: no `#filePath`, no
`FileManager`, no `contentsOf:`. A guard that needs the source text as text
belongs in `scripts/lint.sh`, where the grep runs as your shell and needs no
folder consent. `scripts/lint.sh` enforces that rule and six others — the seven
stages are listed under the gate above — including the Frame codec importing
nothing at all, and the one production file the event tap may live in.

**Test runs are serialised machine-wide.** Every worktree builds an app with the
same bundle id (`com.adrianbonpin.tempered`), so two `xcodebuild test` runs at
once fight over one test host and the loser dies with "The test runner hung
before establishing connection". `scripts/_common.sh` therefore takes a
machine-wide lock for each test invocation (a `python3` `fcntl.flock` on
`~/Library/Caches/Tempered/test.lock`, outside the checkout). Concurrent runs
queue and print why they are waiting instead of failing. The kernel releases the
lock when the holding process dies, so there is no stale lock to clean up; the
lock file is reused, never deleted. `scripts/test.sh` and `scripts/ui-test.sh`
take it; `scripts/check.sh` does not take it again — it runs `test.sh`, which
already holds it.

## Releases

A release is cut by pushing a `v*` tag; `.github/workflows/release.yml` builds
both single-arch DMGs, Developer-ID signs them under the hardened runtime,
notarizes, staples, verifies, and publishes. The logic is in
`scripts/release.sh`, so nothing is trapped in CI YAML.

- **Never publish an artifact `scripts/verify-release.sh` has not passed.** It
  asserts `Authority=Developer ID Application` — an ad-hoc build passes
  `codesign --verify` and is still not shippable. There is no flag that turns
  this assertion off.
- `scripts/release.sh --skip-notarize` produces signed but **unpublishable**
  artifacts; it exists to exercise the pipeline without an App Store Connect
  key. The workflow never passes it. `release.sh` refuses to run when signing or
  notarization credentials are absent, rather than quietly downgrading.
- The seven Apple secrets are Actions secrets only. If you touch the workflow,
  keep every `secrets.*` reference in an `env:` mapping — never interpolate a
  secret into a `run:` body, and never echo one.
- The entitlement set is empty on purpose and enforced by the verifier;
  `Signing/Tempered.entitlements` says why. Adding an entitlement is a reviewed
  decision in two places, not a one-line change.

## XCUITest needs a GUI login session

The UI tests drive the real app, so they need a **local GUI (Aqua) session** — a
user logged in at the console on the machine, with the display available. They
work over SSH *only* when such a session exists on that Mac; there is no headless
substitute for XCUITest. If `xcodebuild test` fails to attach to an application on
a remote machine, this is almost always the cause, not a code bug.

Consequences worth remembering:

- Running the full `test` action in CI means a macOS runner with a GUI session.
  **That viability is settled below, and it is not "no".**
- XCUITest targets Demo Mode, not hardware. Never add a UI test that requires a
  real keyboard, and note that the Keyboard Test is deliberately outside this list:
  Demo Mode has no HID device, so its coverage — including capture, which never
  installs a real tap in a test — is unit tests behind the injectable HID and
  event-tap seams. There are **eleven critical flows**, named in
  `Tests/TemperedUITests/CriticalFlows.swift`, which resolves each to the one test
  that proves it (`scripts/lint.sh` fails the gate if a named test is renamed or
  deleted, so a flow cannot quietly retire):
  1. connect to Demo Mode — the connect screen's own button, pressed on a launch that
     started no session. Flow 10 also may not use `--ui-test-demo` (the first-run flow
     covers the connect screen) and launches with `--ui-test-onboarding` instead;
  2. quick-assign and auto-advance;
  3. combo add and edit;
  4. the unsaved-changes flow;
  5. the export/import round trip — the one flow that replaces a native panel with
     a launch argument (`--ui-test-document-directory`);
  6. exit the editor (disconnect with unsaved changes), driven by the toolbar
     control in Demo Mode, where the verb is *Leave*;
  7. the Key Selector (open, search, pick);
  8. the settings scene — switching the modifier convention relabels the keycaps
     live;
  9. profiles: create from a session, apply, refuse on mismatch;
  10. the first-run onboarding — Welcome → the Input Monitoring step → the Accessibility step →
      Ready → Skip → the connect screen, launched with `--ui-test-onboarding` so a test never
      records a completion on the Mac it runs on;
  11. a behaviour's fixed choices — the grid of squares, the write a pick makes and its ⌘Z, and
      the profile argument that choosing `BT_SEL` reveals beside it. It runs on the CTL layer,
      whose keys carry `&bt`, and it is the one flow that depends on the Synthetic Temper
      describing an **enumeration**: `&bt` reports the two alternative parameter sets the
      firmware does, so the sheet is reachable in Demo Mode at all.
- App launch dominates the suite's cost, so a test that needs nothing from the
  connect screen launches with `XCUIApplication.demo("temper")` — the app's
  `--ui-test-demo <persona-id>` argument (`Sources/Tempered/App/UITestLaunch.swift`),
  which starts the same `EditorSession.startDemo` the connect screen's button
  starts. It is inert without the argument, so a test that asserts the connect
  screen launches with `--ui-test-skip-onboarding` and no `--ui-test-demo`: the flag only
  suppresses the first-run sheet, so the screen and its own controls are the ones a person
  sees after finishing it. Waits go through
  `UITestSupport`'s poll helpers rather than `waitForExistence`, which costs a
  second even when the element is already there.
- A run that times out waiting for an element that is plainly on screen is
  usually the window frame, not the code: macOS restores the frame Tempered saved
  last time, and one that lands off the display makes XCUITest see every element
  at a negative coordinate. `UITestSupport.windowPlacementNote` says so in one
  sentence; `defaults delete com.adrianbonpin.tempered` resets it.
- A UI-test launch gets its own preferences (`TemperedSettings.forLaunch`): the
  settings flow drives the real Settings pane, so a run must never change this
  Mac's `modifierDisplay` — nor inherit a convention an interrupted run left
  behind. The suite that toggles a window's focus should keep the pane in front
  for the clicks that follow, or it will click through to the editor behind it.
- A click that fails as **not hittable at an x coordinate beyond the display** is a
  *second copy of the app*, not a wrong window frame. Two worktrees' runs — or one
  person with Tempered open — share the bundle identifier, so XCTest's queries land
  on whichever window it finds. The machine-wide lock serialises `xcodebuild`; it
  cannot close a window someone else opened, and the failure reads as ten unrelated
  "not hittable" assertions rather than as one cause. `scripts/ui-test.sh` warns at
  start when another Tempered is running; quit it (or wait for the other run) and the
  suite is green again.
- Unit tests have no such constraint and should be the default coverage.

### Hosted runners (spec open question 3, recorded by ticket 23)

A hosted macOS runner **can** run this suite, and the reason is provisioning rather
than luck: `images/macos/scripts/build/configure-machine.sh` in `actions/runner-images`
runs `DevToolsSecurity --enable` and
`automationmodetool enable-automationmode-without-authentication`, and fails the image
build unless automation mode "DOES NOT REQUIRE" authentication. The session that
XCUITest needs is therefore there without a person clicking Allow, which is what the
old reports in that repository (#5410, #7621) were about.

What is *not* settled is geometry. The runner's display is a small virtual screen, so
waits on a control that has to be scrolled to — `rail.export` in the right rail, for
one — and clicks whose target moved because the window is a different size, are the
class of failure that happens only on CI. A public project with a macOS XCUITest suite
reports exactly that (34 tests, 173 s, all executed on `macos-15` arm64; four
geometry-sensitive tests red there and green locally, with the display enlarged to
1920×1080 and still too small).

Two consequences, both enforced by files rather than by memory:

- **The PR gate does not run UI tests.** `ci.yml` stays deterministic. The suite runs
  from a `workflow_dispatch`-only workflow (`.github/workflows/ui-tests.yml`), which
  runs `scripts/ui-test.sh` unchanged and keeps the `.xcresult` on failure. A red run
  there is an answer about the runner, so record it rather than "fixing" it by
  skipping tests.
- **A test that needs more than a small virtual screen is a test to reconsider**, not a
  test to mark flaky. Prefer assertions on the accessibility tree, which does not move
  with the window, over assertions that need a control to be hittable at its drawn
  position.

No hosted run of *this* repository has happened yet at the time of writing: the branch
that added these tests was never pushed. The verdict above is the record of what the
images do and what the risk is; the workflow is the one-click attempt.

## Branching and merging

- **`prod` is the trunk.** Nothing is committed to it directly.
- Work happens on a short-lived branch off `prod`: `feat/…`, `fix/…`, `docs/…`,
  `chore/…`, `test/…`, `refactor/…`. Ticket work may use `ticket-NN`.
- Land changes through a pull request and **squash-merge** it; delete the branch
  afterwards (locally and on the remote).
- If you are already on a feature branch, commit and push to it — do not branch
  again.
- Do not force-push a branch someone else may be reviewing.
- Commit messages use conventional prefixes used in this repository's history:
  `feat:`, `fix:`, `docs:`, `chore:`, `test:`, `refactor:`. Keep the subject
  imperative and under ~72 characters; a squash-merge takes the PR title.

## Non-negotiables while editing code

These come from the spec's constraints; violating one is a bug, not a style
quibble.

- **Native macOS only.** SwiftUI/AppKit. No WebView, no web UI, no embedded
  browser for any surface.
- **Capability probing, never version gating.** At connect, ask for fork-only
  subsystems and read `RPC_NOT_FOUND` as "unsupported". Every route degrades
  gracefully; no flow assumes a capability the device did not confirm.
- **Validate before writing.** The firmware does not range-check `timeout_ms`,
  `require_prior_idle_ms`, or layer masks, and silently ignores unknown config
  keys. The client owns that validation; nothing invalid reaches the wire.
- **Wire discipline.** BLE writes ≤ `ATT_MTU − 3`, small request frames, GATT
  indications confirmed one at a time, correlation by `request_id`, unsolicited
  notifications handled mid-conversation.
- **Lock-gated editing.** No write is offered while locked; lock state and the
  `studio_unlock` instruction are always visible.
- **Demo Mode is always banner-marked.** A synthetic device must never be
  mistakable for the user's keyboard.
- **Destructive verbs need strong confirms.** Reset offers Export first; Discard
  names what it drops.
- **The UI never blocks on RPC I/O.** Transport work off the main thread,
  in-flight writes visibly in flight.
- **Generated artefacts cannot silently go stale.** The bundled Temper layout is
  generated by a committed script with a staleness check that fails the build on
  drift; the protocol messages are regenerated from pinned protos; and the Key
  Selector's drawn keyboard is the opposite case, authored data whose provenance
  note says so — never presented as firmware geometry.
- **Permissions are consents asked in context, never entitlements.** The
  Keyboard Test asks for `kTCCServiceListenEvent` (Input Monitoring) when its
  route opens, and for Accessibility when a person starts capture there —
  pre-flighted, with a path to System Settings, never at launch and never at
  connect. Tempered keeps no entitlement for either (the entitlement set stays
  empty, as the Releases section says), and the test observes: it never seizes a
  device, and its decision files import no IOKit or Core Graphics — a lint stage,
  not a convention.
- **Capture is scoped in time, not by device.** The Keyboard Test's optional
  capture is a modifying event tap in front of the focused app, and macOS reports
  no per-device attribution for one, so while it is on it holds keys back from
  **every** keyboard on the Mac — the surface says so, beside the name of the
  keyboard being tested. It is off by default, off whenever the test is not open,
  and never on while another app is frontmost. Every escape releases it: the
  visible Stop control, window deactivation, the test closing, the session
  ending, app termination, macOS disabling the tap, and the always-passed chord
  ⌃⌥⌘⎋. A tap that cannot install leaves the test observer-only and says why; it
  is never silently re-armed. Only `CoreGraphicsEventTap` may create a tap
  (`scripts/lint.sh`), and nothing seizes a device ([ADR 0007](docs/adr/0007-keyboard-test-capture.md)).
- **No secrets in-tree.** The Apple signing and notarization secrets exist only
  as CI variables — never in a file, a test fixture, or a commit message. See
  [SECURITY.md](SECURITY.md) for disclosure, and the spec for release.
- **No telemetry, no accounts, no localization** in v1.
- **Accessibility is part of correctness**, not polish: the key canvas carries a
  full accessibility representation with row and layer rotors, and editing must
  be completable without a mouse.

## Documentation habits

- Architecture decisions go in `docs/adr/` as `NNNN-kebab-case.md` with
  `Status`, `Date`, `Context`, `Decision`, `Consequences`. Do not rewrite an
  accepted ADR; supersede it with a new one.
- Designs and plans live under `docs/superpowers/specs/`, implementation
  breakdowns under `docs/tickets/`. The spec is the governing text — change it
  deliberately, in its own PR, rather than letting code drift from it.
- New domain vocabulary goes into [GLOSSARY.md](GLOSSARY.md) with its `_Avoid_`
  list; retired terms stay listed as retired.
- Keep [README.md](README.md) for the public: what Tempered is, how to build it,
  how Demo Mode works, where the license and security policy live, and where to
  download and support it. Detail that a visitor does not need on the first
  screen belongs in a `docs/` page the README links to.
- Relative links between documents must resolve in the repository — check them
  before merging.

## Working on the protocol

- The wire grammar is recovered from firmware source and is not negotiable:

  ```
  frame   := SOF byte* EOF
  byte    := ESC any | any-but-(SOF|ESC|EOF)
  SOF = 0xAB    ESC = 0xAC    EOF = 0xAD
  ```

- Protocol messages are generated from the `danielsvane/zmk-studio-messages`
  protos pinned to the revision the firmware builds, with include root
  `proto/zmk`, and the output is committed. Regenerate through the script; do not
  hand-edit generated `.pb.swift`.
- Never infer protocol behaviour from a client library. Recover it from firmware
  source, and pin expected values in tests to the documented grammar.
