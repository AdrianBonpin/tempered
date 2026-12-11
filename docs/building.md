# Building, testing, and the repository

Everything needed to build Tempered from source, run the suites, and find your way
around the tree. If you only want to use the app, download a release instead — see
[the front page](../README.md).

- [Requirements](#requirements)
- [Build from source](#build-from-source)
- [Testing](#testing)
- [The gate](#the-gate)
- [Repository layout](#repository-layout)

## Requirements

- macOS 14.0 or later (the app's deployment floor: `NavigationSplitView`,
  `@Observable`, `.inspector`, `.onKeyPress`).
- A Swift 6 toolchain — Xcode 16 or later.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
  The Xcode project is generated, never committed; see
  [ADR 0001](adr/0001-xcodegen-managed-project.md).
- `protoc` and the pinned `protoc-gen-swift` (SwiftProtobuf 1.41.0's plugin) only
  if you are regenerating the committed protocol messages — see
  [Message codegen](protocol.md#message-codegen).
- `python3` (the one a macOS toolchain provides) only if you are regenerating the
  bundled Physical Layout — see
  [Bundled Physical Layout](protocol.md#bundled-physical-layout). The staleness
  check uses it too, and needs nothing else: no firmware checkout, no network.

## Build from source

```sh
brew install xcodegen            # once

xcodegen generate                # writes Tempered.xcodeproj from project.yml
open Tempered.xcodeproj          # or stay on the command line
```

The command-line equivalents, which are also what CI runs for build and unit
tests:

```sh
xcodegen generate
xcodebuild -list -project Tempered.xcodeproj           # scheme and target names
xcodebuild -project Tempered.xcodeproj -scheme Tempered \
           -destination 'platform=macOS' -configuration Debug build
xcodebuild -project Tempered.xcodeproj -scheme Tempered \
           -destination 'platform=macOS' test
```

Scheme and target names are declared in `project.yml` — `xcodebuild -list` is the
authoritative way to see them after any change to the project definition. The
project defines three targets: the app, unit tests, and XCUITest UI tests.

### Where build products land, and why

Build products do not land in the checkout. The scripts put DerivedData in
`~/Library/Caches/Tempered/DerivedData-<checkout>-<hash>` — keyed per checkout, so
parallel worktrees stay independent — because a checkout under `~/Documents` is
inside a folder macOS protects, and an app launched from there asks for access to
its own bundle resources every time it runs.

### Signing locally

Local builds are signed with the first development identity found in your keychain
(`Apple Development`, then `Developer ID Application`), falling back to ad-hoc
signing when there is none, as on CI. Ad-hoc signing changes the app's code
identity on every rebuild, which is why macOS keeps re-asking for a folder you
already allowed; a real identity keeps the permission.

Release signing is the [release pipeline](release.md)'s job, not these scripts'.

### Scripts

Conventional helper scripts live under `scripts/` (generate, build, test, the
protobuf codegen, the bundled-layout generator, the gate, and the release
pipeline). Where such a script exists, prefer it over hand-rolled commands; the
`xcodegen` → `xcodebuild` flow above is what those scripts wrap.

Contributor and agent conventions, including the XCUITest GUI-session requirement,
are in [AGENTS.md](../AGENTS.md).

## Testing

The suite is organised around one public interface per significant module:

| Seam | Catches |
| --- | --- |
| Frame codec | Stuffing round-trips and SOF/ESC/EOF edge cases against golden vectors built from the recovered grammar |
| Transport + RPC client | `request_id` correlation, mid-conversation notifications, unlock gating, error mapping, capability probing — over scripted byte streams, no real radios |
| Synthetic Device | Client correctness against a faithful server; the fixture for the two seams above and for the UI flows |
| Device model + capability degradation | Route availability and client-side validation derived from a probed capability set |
| Keymap document | Export/import round-trip: format stability, diff stability, reject-invalid-without-partial-apply |
| Profile store + document | Store round-trip, atomic write, a file's structural validation, whole-document refusal, the corrupted-store and empty states, and the Profile file round-trip |
| Keycode catalogue | Completeness against ZMK's published keycode list, modifier-wrapped decoding, page-aware bare ids, the unknown-usage fallback, and the search aliases |
| Battery decisions | Every Battery Service instance kept distinct, the two honest absences, the `0%` ambiguity, and the gate that no read exists outside a live Bluetooth session |
| Keyboard Test decisions | Consent, scoping, capture, glow, inferred layers and unobservable bindings — every verdict driven with the HID driver absent |
| XCUITest | The joined-up UI: the eleven flows in `Tests/TemperedUITests/CriticalFlows.swift` (see [AGENTS.md](../AGENTS.md#xcuitest-needs-a-gui-login-session)) |

Expected values are derived independently — golden frames from the documented
grammar, persona scripts, round-tripped documents — rather than from mocks of
internals.

XCUITest runs against Demo Mode and needs a **local GUI login session**. It works
over SSH as long as a console login session exists on the machine; there is no
headless substitute. This is why the UI tests are part of the definition of done
but not a hosted-runner assumption. See [AGENTS.md](../AGENTS.md).

## The gate

`scripts/check.sh` is the gate CI runs, stage for stage: it checks the committed
generated data against its source (the bundled Physical Layout, and the app icon's
macOS slots against the committed master), lints, generates the project, builds
and runs the unit tests, failing on the first red stage.

The lint stage is seven source guards, not a style pass: the Frame codec imports
nothing, no test reads the checkout, the critical flows resolve, the Key Selector's
drawn keyboard stays authored data, no test class declares one test name twice, the
Keyboard Test never seizes a device or imports IOKit/Core Graphics into a decision,
and exactly one production file creates the keyboard event tap.
[AGENTS.md](../AGENTS.md) keeps the list with the reasons.

## Repository layout

```
.
├── AGENTS.md                     # build/test conventions for agents and contributors
├── GLOSSARY.md                   # project vocabulary; retired terms
├── LICENSE                       # Apache License 2.0
├── NOTICE                        # third-party attribution
├── README.md                     # the front page: what it is, download, support
├── SECURITY.md                   # disclosure policy
├── assets/icon/                  # icon masters: tempered.svg, tempered.icon, tempered-1024.png
├── docs/
│   ├── adr/                      # architecture decision records
│   ├── superpowers/specs/        # the governing specs (v1 and v2)
│   └── tickets/                  # implementation tickets, v1 and v2
├── firmware/                     # pinned Temper devicetree, vendored (firmware/README.md)
├── project.yml                   # XcodeGen source of truth (ADR 0001)
├── proto/zmk/                    # pinned ZMK Studio protos, vendored (proto/README.md)
├── Signing/                      # the entitlement set (empty, and documented as such)
├── scripts/                      # committed codegen, gate and release scripts
├── Sources/Tempered/             # the app
└── Tests/                        # unit tests and XCUITest UI tests
```

`Tempered.xcodeproj` and build products are generated artefacts and are not
committed. Everything else in that shape is the shipped tree; the build order that
produced it is recorded ticket by ticket under [v1 tickets](tickets/tempered-native-client/README.md)
and [v2 tickets](tickets/tempered-v2/README.md).
