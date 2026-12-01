# AGENTS.md

Conventions for anyone — human or agent — working in the Tempered repository.
Read this before changing code. The governing document is
[the Tempered spec](docs/superpowers/specs/2026-12-01-tempered-native-client.md);
where this file and the spec disagree, the spec wins.

## Orientation

| Document | What it settles |
| --- | --- |
| [GLOSSARY.md](GLOSSARY.md) | The project's vocabulary and its retired terms |
| [ADR 0001](docs/adr/0001-xcodegen-managed-project.md) | `project.yml` is the source of truth; the `.xcodeproj` is generated and never committed |
| [ADR 0002](docs/adr/0002-capability-probing-not-version-gating.md) | Features are probed at connect, never gated on a firmware version |
| [Design tokens](docs/design-tokens.md) | The token table with its gridline sources, the font fallbacks, and the generated app icon |
| [Spec](docs/superpowers/specs/2026-12-01-tempered-native-client.md) | Problem, solution, constraints, testing seams, open questions |
| [Tickets](docs/tickets/tempered-native-client/README.md) | The build order and per-ticket scope |

Naming: the application is **Tempered**. `zmk-studio-native` is a retired working
title — do not reintroduce it in code, docs, bundles, or commit messages. The
glossary's `_Avoid_` lists are binding: say Demo Mode (not "offline mode"),
Synthetic Device (not "mock device"), Frame (not "packet"), Capability Probe (not
"version check"), Quick-assign (not "remap mode"), Slot (not "row"), Unsaved
Changes (not "dirty state"), Stock Settings (not "factory reset").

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
  lint → generate → build → unit tests. A new gate stage belongs there *and* in
  `.github/workflows/ci.yml`, which runs the individual scripts rather than
  `check.sh` so each stage keeps its own name in the CI log. Do not weaken a
  stage to make CI green.
- Generated artefacts — `Tempered.xcodeproj`, `build/`, `DerivedData`, `.pb.swift`
  output produced by a codegen run into a scratch directory — stay out of git.
  Committed generated code (the protocol messages, the bundled Temper layout) is
  committed deliberately, and must be reproducible from its script.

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
folder consent. `scripts/lint.sh` enforces both halves: the Frame codec imports
nothing at all, and no file under `Tests/` reaches the filesystem.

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
  That viability is an explicit open question in the spec — do not assume hosted
  runners can do it, and do not quietly delete or skip UI tests to make CI green.
- XCUITest targets Demo Mode, not hardware: connect-to-demo, quick-assign +
  auto-advance, combo add/edit, the unsaved-changes flow, export/import
  round-trip. Never add a UI test that requires a real keyboard.
- App launch dominates the suite's cost, so a test that needs nothing from the
  connect screen launches with `XCUIApplication.demo("temper")` — the app's
  `--ui-test-demo <persona-id>` argument (`Sources/Tempered/App/UITestLaunch.swift`),
  which starts the same `EditorSession.startDemo` the connect screen's button
  starts. It is inert without the argument, so a test that asserts the connect
  screen uses a plain `launch()` and no arguments. Waits go through
  `UITestSupport`'s poll helpers rather than `waitForExistence`, which costs a
  second even when the element is already there.
- A run that times out waiting for an element that is plainly on screen is
  usually the window frame, not the code: macOS restores the frame Tempered saved
  last time, and one that lands off the display makes XCUITest see every element
  at a negative coordinate. `UITestSupport.windowPlacementNote` says so in one
  sentence; `defaults delete com.adrianbonpin.tempered` resets it.
- Unit tests have no such constraint and should be the default coverage.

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
  drift; the protocol messages are regenerated from pinned protos.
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
  how Demo Mode works, where the license and security policy live.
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
