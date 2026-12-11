<table>
  <tr>
    <td width="112"><img src="assets/icon/tempered-1024.png" alt="Tempered" width="96" height="96"></td>
    <td>
      <h1>Tempered</h1>
      <p><strong>Edit your ZMK keyboard from your Mac.</strong><br>
      Change your keymap, combos and behaviours over Bluetooth or USB — in a real
      macOS app. No browser, no account, nothing sent anywhere.</p>
    </td>
  </tr>
</table>

[![Latest release](https://img.shields.io/github/v/release/AdrianBonpin/tempered?label=download&style=flat-square&color=blue)](https://github.com/AdrianBonpin/tempered/releases/latest)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?style=flat-square&logo=apple)](https://github.com/AdrianBonpin/tempered/releases/latest)
[![License: Apache 2.0](https://img.shields.io/badge/license-Apache%202.0-lightgrey?style=flat-square)](LICENSE)
[![No telemetry](https://img.shields.io/badge/telemetry-none-brightgreen?style=flat-square)](#what-tempered-will-not-do)
[![Ko-fi](https://img.shields.io/badge/support-Ko--fi-ff5e5b?style=flat-square&logo=ko-fi&logoColor=white)](https://ko-fi.com/adrianbonpin)

## Download

Tempered needs **macOS 14 or later**. Grab the build for your Mac, open the
`.dmg`, and drag **Tempered** into Applications.

| Your Mac | Download | File |
| --- | --- | --- |
| **Apple silicon** (M1, M2, M3, M4…) | **[Download for Apple silicon »](https://github.com/AdrianBonpin/tempered/releases/latest)** | `Tempered-<version>-arm64.dmg` |
| **Intel** | **[Download for Intel »](https://github.com/AdrianBonpin/tempered/releases/latest)** | `Tempered-<version>-x86_64.dmg` |

Every release is Developer-ID signed, notarized and stapled by Apple, so it opens
without a Gatekeeper detour. All builds and notes are on the
**[Releases page »](https://github.com/AdrianBonpin/tempered/releases)**.

> **No keyboard handy?** Tempered opens with **Demo Mode** — the entire editor
> running against a synthetic keyboard. Try every screen before you plug anything
> in. [How Demo Mode works »](docs/demo-mode.md)

**[I'd rather build it from source »](#requirements-and-building-from-source)**
· **[Where the hard details live »](#documentation)**

## What it looks like

<img width="100%" alt="The Tempered editor: keymap canvas with the layer strip, a sidebar of Session, Editor and Profiles, and the right rail" src="docs/screenshots/02-editor-keymap.png">

That is a real session in Demo Mode: the keymap drawn on the keyboard's own
Physical Layout, one layer at a time, with the sidebar on the left and the
right rail (Export / Import / Reset, Save / Discard) on the right.

| | |
| --- | --- |
| <img alt="Key Selector: grouped keycode squares with an explanation line" src="docs/screenshots/03-key-selector-grid.png"> <br>**Every key has a name.** Pick a keycode from grouped squares — `&kp K_PP` reads *Play/Pause*, never raw hex | <img alt="Key Selector: drawn reference keyboard" src="docs/screenshots/04-key-selector-keyboard.png"> <br>**…or click a drawn keyboard.** A reference HID layout authored for the picker, always searchable |
| <img alt="Behaviour options sheet for a Bluetooth command" src="docs/screenshots/05-behaviour-options.png"> <br>**Behaviours, in plain English.** A behaviour's fixed commands as squares, with arguments when it has them | <img alt="Profiles section with a saved profile" src="docs/screenshots/06-profiles.png"> <br>**Profiles.** Save a keyboard's whole editable state under a name, and put it back in one click |
| <img alt="Settings: modifier display and permissions" src="docs/screenshots/07-settings.png"> <br>**One preference, two consents.** Switch ⌘ / ⊞ / text labels live, and see the live state of each permission | <img alt="Onboarding, ready step" src="docs/screenshots/08-onboarding.png"> <br>**A first run that explains itself.** What the app is, the two optional permissions, and what next |

<sub>Every image is a real capture of the running app — no mockups, no annotations.
All but the connect and first-run screens are **Demo Mode** against a synthetic
keyboard, so nothing in them is anybody's device.
[The caption for each image](docs/screenshots/README.md) says which launch mode
produced it.</sub>

## What Tempered does

Tempered changes the keyboard in front of you, over **Bluetooth LE** or a **USB
cable**, and shows you exactly what it is about to write.

- **Your keymap, drawn properly** — on the keyboard's own Physical Layout, with
  layer strip and zoom. Splits and ortholinear boards look like themselves.
- **Quick-assign** — select a key, pick a binding, and it applies; selection
  moves to the next key so a whole row is one pass. `⌘Z` puts the old binding back.
- **Plain-English labels** — "Hold = Layer 1, Tap = Space". No ZMK syntax required,
  and no raw hex as a primary label.
- **Combos and behaviours** — chords with timeout, prior-idle and layer mask;
  hold-tap and sticky-key behaviours, generated from what your firmware reports.
- **Validated before anything is written** — the whole document is checked against
  *your* keyboard first. A bad import is refused whole, with named reasons, and
  nothing reaches the keyboard.
- **Profiles** — named snapshots of a keyboard's editable state, kept by the app,
  applied again in one click. [More »](docs/profiles.md)
- **Battery** during a BLE session — every channel it can find, and an honest
  sentence when there is none. [More »](docs/battery.md)
- **Keyboard Test** — the canvas lights up as you type, with optional capture so
  testing a key doesn't type it into whatever is behind the window.
  [More »](docs/keyboard-test.md)
- **Export / Import / Reset** — versioned, diff-stable JSON in the right rail;
  Reset offers Export first. [The file format »](docs/keymap-document.md)
- **No firmware changes** — Tempered is a ZMK Studio client, not a firmware fork,
  so the same keyboard works here and in the web client.

The full walkthrough — canvas, quick-assign, combos, behaviours, layers, save and
discard — is in **[the editor, in detail](docs/features.md)**.

### Will it work with my keyboard?

Tempered talks to anything running **ZMK Studio**, using the protocol unchanged:

| Your keyboard | What you get |
| --- | --- |
| Stock ZMK with ZMK Studio | the full core surface; fork-only sections (combos, runtime behaviours) are shown as unsupported rather than broken |
| `danielsvane/zmk@customkeyboards` | everything, including combos and runtime behaviours |
| **Temper** | recognised by name, with its Physical Layout bundled and sane picker defaults |

Features are **probed, never version-gated**: at connect Tempered asks the keyboard
what it supports, so the message is always "this keyboard does not do that", never
"your firmware is too old" ([why](docs/adr/0002-capability-probing-not-version-gating.md)).

## Installing, and the two permissions

1. Open the `.dmg` and drag **Tempered** into **Applications**.
2. Launch it and pick your keyboard — or choose **Demo Mode**.
3. If you want the Keyboard Test, Tempered walks you through its two optional
   permissions once. Everything else works without them, and nothing is ever
   requested at launch.

| Permission | Powers | Without it |
| --- | --- | --- |
| **Input Monitoring** | the Keyboard Test's key highlights | everything else works; the test says so |
| **Accessibility** | *capture* — holding keystrokes back while testing | the test lights up, but keys also type behind the window |

Both are macOS consents you can revoke in System Settings, and **Settings →
Permissions** (⌘,) always shows their live state. There is no entitlement behind
either. **[The full permissions page »](docs/permissions.md)**

## What Tempered will not do

A keyboard app deserves a straight answer:

- **No telemetry, no accounts, no analytics, no update pings.** Nothing leaves
  your Mac.
- **Your keyboard stays the authority.** Profiles are input, never live state;
  nothing is written to NVS without you pressing **Save**.
- **No firmware changes.** The Studio protocol is untouched; no battery RPC, no
  key events.
- **No pretending.** The Keyboard Test is usage-level, not per-key matrix
  testing — layers shown there are *inferred*, and the surface says so.

## Requirements and building from source

You need a Mac on macOS 14 or later. To build it yourself: Xcode 16 or newer,
Swift 6, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
open Tempered.xcodeproj        # ⌘R to run
```

The project file is generated from `project.yml` and never committed
([why](docs/adr/0001-xcodegen-managed-project.md)). Signed and unsigned artifacts,
the test suites, the gate, and the repository layout are all in
**[building and testing](docs/building.md)**.

## Documentation

The front page stays short on purpose. The hard details live in their own files:

| If you want to know… | Read |
| --- | --- |
| What the editor does, screen by screen | [The editor, in detail](docs/features.md) |
| How profiles are stored and applied | [Profiles](docs/profiles.md) |
| How keycodes are named and picked | [The Key Selector](docs/key-selector.md) |
| The JSON export/import format | [The keymap document](docs/keymap-document.md) |
| The two permissions and what they power | [First run](docs/permissions.md) |
| The Keyboard Test, capture, and its limits | [The Keyboard Test](docs/keyboard-test.md) |
| Battery, and what absence means | [Battery](docs/battery.md) |
| Demo Mode and the Synthetic Device | [Demo Mode](docs/demo-mode.md) |
| Frame grammar, transports, validation | [Protocol notes](docs/protocol.md) |
| Design language and information architecture | [Design](docs/design.md) · [Design tokens](docs/design-tokens.md) |
| Building, testing, repository layout | [Building and testing](docs/building.md) |
| Signing, notarization, releases | [Release](docs/release.md) |
| Why each architecture decision was made | [Decision records](docs/adr/) |
| The governing specs | [v1 spec](docs/superpowers/specs/2026-12-01-tempered-native-client.md) · [v2 spec](docs/superpowers/specs/2026-12-02-tempered-v2.md) |
| The project's vocabulary | [GLOSSARY.md](GLOSSARY.md) |
| Contributor and agent conventions | [AGENTS.md](AGENTS.md) |

## Support

Tempered is free: nothing to buy, no account to make, no feature held back.

If it earns a place in your day, you can
**[buy me a coffee on Ko-fi »](https://ko-fi.com/adrianbonpin)** — the same page is
inside the app, under **Help → Support Tempered…**. Nothing is sent when you click:
the app hands the URL to your browser and learns nothing about the answer.

Bug reports and feature requests are welcome on the
**[issue tracker](https://github.com/AdrianBonpin/tempered/issues)**.

## License and security

Tempered is licensed under the [Apache License, Version 2.0](LICENSE).
[NOTICE](NOTICE) carries the attribution this project owes: the ZMK Studio protocol
and message definitions, gridline's design language, and Keychron Launcher's
information-architecture inspiration.

Please do not report vulnerabilities in public issues — see [SECURITY.md](SECURITY.md).

<sub>Tempered is a community client: it is not affiliated with ZMK, ZMK Studio,
Keychron or gridline.</sub>
