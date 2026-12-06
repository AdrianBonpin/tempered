<table>
  <tr>
    <td width="104"><img src="assets/icon/tempered-1024.png" alt="Tempered" width="88" height="88"></td>
    <td>
      <h1>Tempered</h1>
      <p><strong>A native macOS client for ZMK keyboards.</strong><br>
      Edit keymaps, combos and runtime behaviours over Bluetooth LE or USB — a real Mac
      app, no WebView, no account, no telemetry.</p>
    </td>
  </tr>
</table>

<img width="49%" alt="Connect screen: your keyboard, above a compact Demo Mode card" src="docs/screenshots/01-connect.png"> <img width="49%" alt="The editor: keymap canvas with layer-switch markers" src="docs/screenshots/02-editor-keymap.png">

Tempered edits a ZMK keyboard over **Bluetooth LE** or **USB serial**: the keymap on the
keyboard's own Physical Layout, the combo pool, and runtime behaviours, with quick-assign,
plain-English labels, whole-document validation before anything is written, and Export /
Import / Reset of the entire editable state as diffable JSON. On top of that it keeps
**Profiles** — named snapshots stored by the app, never on the keyboard — reads **battery**
during a session, offers a **Keyboard Test** that lights up the canvas as you type, and runs
the whole editor against a synthetic keyboard in **Demo Mode** with no hardware attached.

It is Swift 6 / SwiftUI with AppKit where the platform demands it. The ZMK Studio wire
protocol is unchanged: Tempered is a client, not a firmware change, so the same keyboard
works here and in the web client.

**[Download the latest release »](https://github.com/AdrianBonpin/tempered/releases/latest)** ·
[Build from source](#build-from-source) ·
[Why another ZMK client](#why-another-zmk-client)

## Install

Tempered needs **macOS 14 or later**. Download the `.dmg` from
[Releases](https://github.com/AdrianBonpin/tempered/releases), open it, and drag **Tempered**
into Applications. Release builds are Developer-ID signed, notarized and stapled, so they
open without a Gatekeeper detour.

To run from source instead, see [Build from source](#build-from-source).

## First run, and the two permissions

Tempered asks for nothing it does not use, and **both permissions are optional** — every
surface except the ones named below works without them. The first run walks through them once
and you can come back any time from **Settings → Permissions** (⌘,). Nothing is requested at
launch by the app itself, and there is no entitlement behind either: they are macOS consents you
can revoke in System Settings.

| Permission | What it powers | Without it |
| --- | --- | --- |
| **Input Monitoring** | the **Keyboard Test** — macOS delivers the keystrokes of the keyboard you are testing, and the matching keycap lights up | everything else works; the test says the permission is off instead of watching nothing |
| **Accessibility** | **capture** in the Keyboard Test — while capture is on, keystrokes are held back before they reach the app behind the window | the test still lights every key you press, but the keys also type into whatever is behind the window |

Two things worth knowing before you grant the second one. Capture is **global for as long as it
is on**, because macOS reports no per-keyboard attribution for an event tap: it holds keys back
from every keyboard on the Mac, not only the one being tested. And it is **on only while the
Keyboard Test is in front** — it ends when you click away, close the test, or press
⌃⌥⌘⎋, which is always passed through. Tempered never seizes a device.

## Screenshots

| | |
| --- | --- |
| <img alt="Key Selector: grouped squares with an explanation line" src="docs/screenshots/03-key-selector-grid.png"> <br>**Key Selector** — every keycode ZMK defines as grouped squares; hover or move onto one and the line beneath says what it does | <img alt="Key Selector keyboard view" src="docs/screenshots/04-key-selector-keyboard.png"> <br>**…or a drawn keyboard** — a reference HID layout authored for the picker, not the keyboard's physical layout |
| <img alt="Behaviour options sheet for a Bluetooth command" src="docs/screenshots/05-behaviour-options.png"> <br>**Behaviour options** — a behaviour's fixed commands as squares, with its arguments when it has them | <img alt="Profiles section with a saved profile" src="docs/screenshots/06-profiles.png"> <br>**Profiles** — named snapshots kept by the app, applied through the same validated path as Import |
| <img alt="Settings: modifier display and permissions" src="docs/screenshots/07-settings.png"> <br>**Settings** — one preference, and the live state of both consents | <img alt="Onboarding, ready step" src="docs/screenshots/08-onboarding.png"> <br>**First run** — what it is, the two permissions, and what to do next |

Everything above is captured in **Demo Mode**, against a synthetic keyboard: the same screens,
no hardware. Demo Mode is always banner-marked, so a synthetic keyboard can never be mistaken
for yours. [The caption for every image](docs/screenshots/README.md) says which launch mode
produced it.

## What it will not do

Worth stating plainly, because a keyboard app deserves a straight answer:

- **No telemetry, no accounts, no analytics, no update pings.** Nothing leaves your Mac.
- **The keyboard remains the only authority.** Profiles are input, never live state; nothing is
  written to NVS without you pressing Save.
- **No firmware changes.** The Studio protocol is untouched; no battery RPC, no key events.
- **The Keyboard Test is usage-level**, not per-key matrix testing — the protocol carries no
  position events. Layers shown there are **inferred** from the keys you press, and the surface
  says so.

## Contents

- [Install](#install)
- [First run, and the two permissions](#first-run-and-the-two-permissions)
- [Screenshots](#screenshots)
- [What it will not do](#what-it-will-not-do)
- [Why another ZMK client](#why-another-zmk-client)
- [What Tempered does](#what-tempered-does)
- [Profiles](#profiles)
- [Settings](#settings)
- [Battery](#battery)
- [The Keyboard Test](#the-keyboard-test)
- [Choosing a keycode](#choosing-a-keycode)
- [Demo Mode](#demo-mode)
- [What it works against](#what-it-works-against)
- [Requirements](#requirements)
- [Build from source](#build-from-source)
- [Testing](#testing)
- [Release](#release)
- [Protocol notes](#protocol-notes)
- [Design language and information architecture](#design-language-and-information-architecture)
- [Repository layout](#repository-layout)
- [Documentation](#documentation)
- [License](#license)
- [Security](#security)

## Why another ZMK client

The existing ZMK Studio desktop client is a web-technology app: Tauri wraps a
React UI in a WebView, so its windows, menus, text input, and accessibility are
web behaviour wearing a Mac bundle. Tauri does produce a genuine signed Mach-O
application — this is not about escaping a web page. It is about replacing the
interface layer with one that behaves like a Mac app.

Tempered is that client: native navigation, native menus and shortcuts, native
text editing, native VoiceOver, dark-first design tokens that honour the system
appearance. The protocol layer stays exactly where the firmware left it, so the
same keyboard works with Tempered and with the web client.

The web client is not replaced. It remains the fallback, untouched.

## What Tempered does

- **Connect** to a keyboard over BLE or USB CDC-ACM serial, with devices listed
  by name, and with lock state visible and instruction-rich: press
  `studio_unlock` and Tempered tells you so.
- **Draw the keymap** against the keyboard's reported Physical Layout —
  positions, sizes, rotations — one layer at a time, with a layer strip and zoom.
- **Quick-assign**: select a key, pick a behaviour whose parameters arrive
  pre-filled with defaults from the behaviour's own metadata, and it applies
  immediately with selection advancing to the next key in row order. `⌘Z`
  writes the previous binding back.
- **Plain-English tooltips** on behaviours — "Hold = Layer 1, Tap = Space" —
  derived from the firmware's metadata, so choosing one never requires knowing
  ZMK syntax.
- **Combos** and **Behaviours** as first-class sections of the Editor alongside
  Keymap: add, edit, and remove combos (key positions, binding, timeout,
  prior-idle, layer mask, slow-release) and create hold-tap and sticky-key
  behaviours, with slot identity and per-kind availability shown truthfully.
- **Profiles**: save the connected session's full editable state under a name,
  icon and colour, then apply it again in one click through the same validated
  path Import uses. Profiles live in the app's own data store and export to
  files; Import… and Export… sit in the Profiles section, inside a session (see
  [Profiles](#profiles)).
- **Layers** selectable, creatable, and removable within the bounds the firmware
  reports — never a layer the keyboard cannot hold.
- **Save and Discard Unsaved Changes** always visible when changes exist, driven
  by the firmware's unsolicited notification, with a warning on quit or
  disconnect while changes are unsaved. **Disconnect** ends the session from the
  toolbar or the app menu, raising the same confirm when there are Unsaved
  Changes.
- **Export / Import / Reset** in the right rail: Export writes the full editable
  state as versioned, diff-stable JSON; Import validates a document against the
  connected keyboard before applying anything; Reset restores Stock Settings
  behind a strong confirmation that offers Export first.
- **Settings** (⌘,) with one v2 preference — **Modifier display**: macOS glyphs
  (the default), the Windows convention, or v1's literal spellings. One choice
  drives every keycap and every plain-English sentence, so the two cannot
  disagree. It persists under `modifierDisplay` in the app's own preferences
  (`UserDefaults`), while Profiles and exported documents stay files on disk.
- **Read what the platform exposes** rather than inventing protocol features: the
  keyboard's battery over the Bluetooth Battery Service, and keystrokes for the
  **Keyboard Test** through IOKit HID — each device-scoped, consent-first where
  consent is needed, and honest when absent ([ADR 0004](docs/adr/0004-non-rpc-device-surfaces.md)).
- **Degrade gracefully**: on a stock ZMK keyboard, the fork-only sections are
  absent or visibly disabled rather than broken. Transport drops are surfaced with
  reconnect offered; protocol errors become visible errors, never a hang.
- **Be fully navigable** by VoiceOver: the key canvas carries labels, values,
  actions, and row and layer rotors.

## Profiles

A **Profile** is a named, icon- and colour-marked snapshot of one keyboard's full
editable state. It is not a copy of the keyboard's live state and it is not stored
on the keyboard: it is *restorable input*, offered back to a keyboard through the
same validated path as Import ([ADR 0003](docs/adr/0003-profiles-stored-app-side.md)).
Nothing in the app tracks which Profile is "active", because nothing may.

**What is in one.** The payload is exactly what an exported document holds — the
keymap, its bindings, its combos, its runtime behaviours — wrapped in a
schema-versioned envelope: title, icon, colour, the origin keyboard's name, a
creation date, and a stable id. Creating one snapshots the connected session, and
its payload is the payload Export would have written.

**Where they live.** In the app's own data store, never inside a folder macOS
protects:

```
~/Library/Application Support/Tempered/Profiles/profiles.json
```

One schema-versioned JSON container holds the whole list — not one file per
Profile — so a list-shaped change (create, rename, duplicate, delete) is always
one write. Writes are atomic: the store writes a sibling `profiles.json.tmp` and
replaces the live file in one step, so a crash mid-save leaves the *previous*
store whole. A first run has no file and that is the empty state, not an error; a
file this build cannot read refuses whole, with a named reason, and the app still
launches and says so in the Profiles section.

**In the sidebar.** Profiles is the sidebar's third section, under Session and
Editor. Rows carry their icon, colour and title; a popover on a row renames,
re-icons, re-colours, duplicates and deletes. Icons come from a curated SF
Symbols set and colours from the design-token palette — never a free-form image
or colour picker. Deleting asks first and names what it drops: the stored
Profile, never anything on the keyboard. A duplicate is independent, with "Copy"
in its title.

**Applying one.** One click validates the whole stored payload against the
connected keyboard, then writes through the same applier Import uses — which
means the result is **Unsaved Changes** in RAM, and only an explicit Save puts it
in NVS. Any mismatch refuses the whole Profile with named reasons and leaves the
keyboard untouched; a Profile made on one keyboard, offered to another, either
validates cleanly or refuses, never partially. Applying over existing Unsaved
Changes confirms first, naming what it overwrites. An apply is not one undoable
step, exactly like Import: `⌘Z` still walks back binding edits only.

**Files.** The two file actions live in the Profiles section, beside "Save
current state as Profile…", so importing needs a session — the connect screen
offers your keyboard and Demo Mode and nothing else. Exporting a Profile writes
it through the standard save panel as JSON — a Profile titled `Travel board`
suggests `Travel-board-profile.json`.

Importing a file is checked against itself first: the schema version, and
whether it is one self-consistent keymap, key counts, duplicate layer ids and
dangling behaviour references included. A file that fails is refused whole with
named reasons, and nothing is written. That structural check is what makes the
format portable, and it is deliberately not the whole story: **full validation
against a keyboard happens at apply time**, which the import surface says
plainly. Import also accepts a bare keymap document — what the right rail's
Export writes — filling the envelope from the facts the file carries. An
imported Profile sits in the same list as one created from a session, and
applies later through the same validated path as any other.

## Settings

The standard macOS Settings scene, ⌘,. v2 has exactly one preference, **Modifier
display**, so the pane is one question with three answers:

| Convention | `&kp LGUI` keycap | `&mt LGUI A` sentence |
| --- | --- | --- |
| Icons (macOS) — the default | `⌘` | `Mod Tap: Hold = ⌘, Tap = A` |
| Icons (Windows) | `⊞` | `Mod Tap: Hold = ⊞, Tap = A` |
| Text — v1's spellings | `LGUI` | `Mod Tap: Hold = Left GUI, Tap = A` |

The preference drives the label layer, so a keycap label *and* the plain-English
sentence beside it render whatever is chosen — no surface can pick its own
convention and disagree with the keycap next to it. There is no Apply button: the
click is the write, and the change reaches an editor that is already on screen.

It is a preference, not a document: one string under `modifierDisplay` in the
app's own `UserDefaults`, which is why it survives a relaunch without being a
file. Profiles and exported documents stay on disk (see [Profiles](#profiles)).

## Battery

During a Bluetooth LE session the Session section shows the keyboard's battery.
The first read happens when the session becomes live and a **Refresh** control
asks for another; both run *inside* the session that already exists, over the
link it already owns, and take the link's one ATT transaction slot so no Studio
Frame is in flight while a level is read. Tempered never opens or wakes a
Bluetooth link to check battery ([ADR 0004](docs/adr/0004-non-rpc-device-surfaces.md)).

**Every channel, not the first one.** The read enumerates every Battery Service
instance on the link and renders each distinctly — the half the Mac is connected
to, plus each per-half proxy channel the firmware publishes — because a split
keyboard legitimately has more than one and "first characteristic wins" would
label a half's level as the keyboard's.

**What absence says.** Three different facts, three different sentences:

| Session | What the Session section says |
| --- | --- |
| Firmware serves no Battery Service | "Battery not reported by this firmware" |
| USB CDC-ACM serial — a tty has no Battery Service | "No battery channel over this connection" |
| A Synthetic Device | nothing: Demo Mode does not pretend to have a battery |

A reported `0%` is labelled as ambiguous rather than printed bare: ZMK's central
half reports 0 for a peripheral it has not heard from, so `0%` may mean this
battery is flat or that the other half is not connected.

**What has been verified, and what has not.** Two different claims, kept apart. The
**firmware** flip is confirmed on hardware: after the LEFT half was flashed, macOS
reported `RanTemper … Battery Level: 100%` with Tempered closed, which is the
Battery Service being back and OS-visible (this repository's
[ticket 05](docs/tickets/tempered-v2/05-firmware-battery-flip.md) records the
readback). Tempered's own side is proven as **decisions** with the radio absent —
enumerating every instance, the two honest absences, the `0%` ambiguity, and the
rule that no read exists outside a live session — and seeing *both* halves' levels
rendered in a live Bluetooth session is the one item still open on hardware
([ticket 15](docs/tickets/tempered-v2/15-battery-session.md), whose hardware
criterion is unticked). Nothing here claims otherwise.

**Firmware prerequisite for a Temper.** A Temper needs the battery config flip in
its own repository before it serves a level over the host-facing (LEFT) half:
the BLE Battery Service, split battery-level fetching, and the per-half battery
proxy, with the peripheral half's image untouched. It landed in
`temper-case-and-config` as
[PR #52](https://github.com/AdrianBonpin/temper-case-and-config/pull/52),
squash-merged as
[`e83f976`](https://github.com/AdrianBonpin/temper-case-and-config/commit/e83f976cf7acd269a96f0b9c3c1b5025e2172931),
with both halves flashed from the same build; this repository's
[ticket 05](docs/tickets/tempered-v2/05-firmware-battery-flip.md) records the
config readback and the on-hardware confirmation. Stock ZMK serves the Battery
Service by default, so a stock board needs nothing.

The trade-off that config flip re-opens — a battery read can wake the keyboard —
was accepted, and the reasoning is recorded where the old rationale stood, in that
repository's own words rather than restated here:
[PR #52](https://github.com/AdrianBonpin/temper-case-and-config/pull/52) rewrote
the conf comment in `boards/shields/temper/temper_left.conf`, and it stands at
[`e83f976`](https://github.com/AdrianBonpin/temper-case-and-config/commit/e83f976cf7acd269a96f0b9c3c1b5025e2172931).

## The Keyboard Test

The **Keyboard Test** is a surface in the Editor section: the keymap canvas, lit by
the keys a person actually presses on the keyboard being edited. It is offered
during a live session over a cable **and** over Bluetooth, and it is absent — not
disabled — in Demo Mode and with no session, because a Synthetic Device has no
HID device and there would be nothing to test.

**Consent first, in context.** The test reads keystrokes through IOKit HID, which
macOS gates behind **Input Monitoring** (`kTCCServiceListenEvent`). That is a
user consent, not an entitlement. Opening it pre-flights the current
answer without prompting, then asks in context — or, when the answer is already
"no", offers the exact System Settings pane, because asking again will not
re-prompt. Nothing requests input permission at launch, at connect, or anywhere
else in the app.

**Scoped to this keyboard, never seizing it.** Over USB the test joins the
session's serial port to the parent USB device's HID interfaces by location id —
usually two, the keyboard collection and the consumer collection, which is what
makes media keys glow. Over Bluetooth it can only look at the virtual HID node
macOS publishes, and the registry states nothing that links that node to the
peripheral on the desk, so **every** Bluetooth node is confirmed by a press:
"press a key to confirm the keyboard", with the first interface that reports a
keystroke becoming the one the test follows. A device held by another app is
reported as seized, a keyboard with no HID presence here says so, and a capture
that cannot start says that too — the surface is never blank. Tempered never
seizes a keyboard: capture is a Core Graphics event tap in front of the focused
application, never exclusive access to a HID device.

**Capture, while the test is open — and only then.** Testing a key used to type
it into whatever was behind the window, which changed the thing being tested
around. The surface now offers **capture**: a modifying event tap that holds
keystrokes back from the focused app, so pressing a key only lights its keycap.
It needs **Accessibility** (`kTCCServiceAccessibility`) — a second user consent,
distinct from Input Monitoring and never an entitlement — pre-flighted silently
and asked in context, with the exact System Settings pane when the answer is
already no. Capture is off by default and off whenever the test is not open.
macOS reports no per-device attribution for an event tap, so **while capture is
on it holds keys back from every keyboard on this Mac, not only the one being
tested**; the surface says that plainly instead of implying the capture is
scoped to the tested keyboard. The canvas still lights every press, because the
HID observer reads upstream of the tap. The escape cannot be swallowed: the
visible **Stop capture** control, switching away from Tempered, closing the test,
ending the session, quitting the app, macOS disabling the tap, and the documented
chord **⌃⌥⌘⎋** all release it. Without Accessibility the test keeps working
observer-only and says why capture is unavailable.

**Usage-level, and honest about it.** A press glows every keycap on the visible
layer whose binding produces that HID *usage*; when two keys share a binding both
glow and the surface says why. The **layer** on screen is *inferred*, never read —
the protocol carries no active-layer notification — so a held layer key narrows
the candidate layer by which bindings could have produced the press. The drawn
layer's chip carries an `inferred` badge with the press that forced it explained
beside it, rather than being drawn as though it had been read; the VoiceOver name
says it too (`NAV — inferred`). Bindings that emit nothing observable — `&trans`,
`&none`, and every layer-switch behaviour — are named as unobservable in the
surface's own copy rather than left as keys that never light.

**What has been verified, and what has not.** Every decision above is a value
proven by unit tests with the HID driver absent, and the driver decides nothing.
Capture's state machine, every escape from it, the frontmost guard, and the fact
that the observer keeps lighting the canvas while a tap is swallowing keys are
unit tests behind the injectable event-tap and Accessibility seams; no test
installs a real tap or touches TCC. Real HID capture has *not* yet been confirmed
on hardware: the Bluetooth peripheral→virtual-HID-node mapping is still an open
question in the
[v2 spec](docs/superpowers/specs/2026-12-02-tempered-v2.md#open-questions), which
is exactly why every Bluetooth node is confirmed by a press and why an
unrecognised transport string degrades to "no Bluetooth HID node" instead of a
guess. A reliable mapping would buy a shorter path, not a different verdict.
Capture is offered only with Accessibility already granted — it is a user
consent, and Tempered never prompts for it at launch or at connect.

## Choosing a keycode

### Every keycode has a name

The keycode catalogue names every keycode ZMK defines, and a completeness test
pins it against ZMK's published list so a future keycode cannot silently miss
the tables: the standard keyboard page including the keypad, F13–F24 and the
locks; ZMK's own extensions (`K_PP`, `K_STOP2`, `K_PREVIOUS`, `K_NEXT`,
`K_EJECT`, the volume / mute / WWW aliases); the consumer page; the generic-desktop
power keys; and the shifted aliases.

That is why `&kp K_PP` reads **Play/Pause** — on the keycap, in tooltips, and
inside the sentence beside it — and never as raw hex. Modifier-wrapped values
decode per ZMK's encoding, whose modifier bits sit above the page: `&kp
LS(NUMBER_1)` (which is what `&kp EXCL` compiles to) reads `!`, not `1`. Bare-id
lookup is page-aware, so a bare consumer usage is never read as a keyboard key
(the two pages overlap: `0xE2` is Left Alt on one and Mute on the other). A usage
the catalogue genuinely cannot name reads **Unknown usage**, with its raw value in
technical micro copy (`KP 0x700A5`) — hex is never the primary label.

The eight modifiers themselves follow [Modifier display](#settings), so the same
binding can read `⌘`, `⊞` or `LGUI` — but never a different *key*.

### The Key Selector

There is one way to pick a keycode: the **Key Selector**, a modal opened from the
keycode parameter control in the editor and in the Combos section. The flat keycode
menu is gone. The selector has two view modes, toggled in its header, sharing one
catalogue and one write path:

- **List** — every keycode this parameter admits, grouped and searchable.
- **Keyboard** — a drawn HID reference keyboard (modifier row, function row,
  letters, digits, navigation, keypad, media strip) where clicking a key picks
  it. This board is **hand-authored data for the selector**, not the keyboard's
  Physical Layout and not generated from any firmware geometry; the canvas is the
  surface that draws the real thing. A key this parameter would not write back is
  drawn in place and disabled, with the reason, rather than omitted.

Search matches short spellings, plain spellings, and every alias ZMK publishes,
plus the words a keymap owner actually searches by — `cmd` finds `LGUI`, `play`
finds the media keys. It deliberately stays on the catalogue's words under every
modifier convention: what a key *is* is not a preference, and a `⌘` glyph is
neither typeable nor ZMK's name for the key.

What the selector offers is what the parameter path both writes and reads back as
itself, which is why the list is not literally every catalogue row. Three classes of row
are not offered, and each would be a different key on the wire from the one the row names:

- **ZMK's 24 modifier-wrapped aliases** (`!` is `LS(NUMBER_1)`, and a keycode parameter
  carries one usage, so a pick of `!` would arrive as `1`).
- **Rows a keyboard's bounds or spelling would rename** — a bare-speaking keyboard's `F20`
  (bare `0x6F` is Brightness Up), a `K_PP` above a metadata bound.
- **The three page-`0x01` generic-desktop power keys** (`SYSTEM_POWER`, `SYSTEM_SLEEP`,
  `SYSTEM_WAKE_UP`). ZMK's binding validation accepts the keyboard and consumer pages and
  refuses every other page, so a pick of one would be a write the keyboard itself rejects
  (spec, Amendment 2).

Picking writes through the existing parameter path, participates in the existing undo,
and leaves quick-assign's auto-advance unchanged.

## Demo Mode

Tempered's first screen offers real keyboards **and** Demo Mode. Demo Mode is the
complete editor — canvas, picker, combos, behaviours, export/import — running
against an in-process Synthetic Device that models a Temper, with the bundled
Temper layout and realistic defaults.

That makes the app useful on the first launch, before any hardware exists: you
can explore every section, take screenshots, and evaluate the editor on a Mac with
nothing plugged in. The synthetic device is also the fixture the test suite
drives, and it can be scripted into personas — a stock upstream keyboard that
answers `RPC_NOT_FOUND` to fork-only requests, or a locked keyboard — so
degradation is exercised rather than assumed.

A Demo Mode session is always marked by a visible banner. No one should ever
mistake the synthetic device for their own keyboard.

## What it works against

| Target | Support |
| --- | --- |
| Stock ZMK firmware with ZMK Studio | Full core surface; fork-only sections disabled |
| `danielsvane/zmk@customkeyboards` (what Temper runs) | Full surface: combos, runtime behaviours |
| Temper | Recognised at connect by name; bundled Physical Layout and Temper-appropriate picker defaults |

There is no version negotiation in this protocol, so Tempered never gates a
feature on a firmware version. At connect it **probes capability**: it asks for
fork-only subsystems and reads `RPC_NOT_FOUND` as "unsupported", which disables
the corresponding section. The consequence, and the design intent, is that "your
firmware is too old" is a message the app cannot produce — it can only say "this
keyboard does not do that". See
[ADR 0002](docs/adr/0002-capability-probing-not-version-gating.md).

## Requirements

- macOS 14.0 or later (the app's deployment floor: `NavigationSplitView`,
  `@Observable`, `.inspector`, `.onKeyPress`).
- A Swift 6 toolchain — Xcode 16 or later.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
  The Xcode project is generated, never committed; see
  [ADR 0001](docs/adr/0001-xcodegen-managed-project.md).
- `protoc` and the pinned `protoc-gen-swift` (SwiftProtobuf 1.41.0's plugin) only
  if you are regenerating the committed protocol messages — see
  [Message codegen](#message-codegen).
- `python3` (the one a macOS toolchain provides) only if you are regenerating the
  bundled Physical Layout — see
  [Bundled Physical Layout](#bundled-physical-layout). The staleness check uses
  it too, and needs nothing else: no firmware checkout, no network.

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

Build products do not land in the checkout. The scripts put DerivedData in
`~/Library/Caches/Tempered/DerivedData-<checkout>-<hash>` — keyed per checkout,
so parallel worktrees stay independent — because a checkout under `~/Documents`
is inside a folder macOS protects, and an app launched from there asks for access
to its own bundle resources every time it runs.

Local builds are signed with the first development identity found in your
keychain (`Apple Development`, then `Developer ID Application`), falling back to
ad-hoc signing when there is none, as on CI. Ad-hoc signing changes the app's
code identity on every rebuild, which is why macOS keeps re-asking for a folder
you already allowed; a real identity keeps the permission. Release signing is the
release pipeline's job, not these scripts'.

Conventional helper scripts live under `scripts/` (generate, build, test, the
protobuf codegen, and the bundled-layout generator). Where such a script exists,
prefer it over hand-rolled commands; the `xcodegen` → `xcodebuild` flow above is
what those scripts wrap. Contributor and agent conventions, including the
XCUITest GUI-session requirement, are in [AGENTS.md](AGENTS.md).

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
| XCUITest | The joined-up UI: the eleven flows in `Tests/TemperedUITests/CriticalFlows.swift` (see [AGENTS.md](AGENTS.md#xcuitest-needs-a-gui-login-session)) |

Expected values are derived independently — golden frames from the documented
grammar, persona scripts, round-tripped documents — rather than from mocks of
internals.

XCUITest runs against Demo Mode and needs a **local GUI login session**. It works
over SSH as long as a console login session exists on the machine; there is no
headless substitute. This is why the UI tests are part of the definition of done
but not a hosted-runner assumption. See [AGENTS.md](AGENTS.md).

`scripts/check.sh` is the gate CI runs, stage for stage: it checks the committed
generated data against its source (the bundled Physical Layout, and the app
icon's macOS slots against the committed master), lints, generates the project,
builds and runs the unit tests, failing on the first red stage. The lint stage is
seven source guards, not a style pass: the Frame codec imports nothing, no test
reads the checkout, the critical flows resolve, the Key Selector's drawn keyboard
stays authored data, no test class declares one test name twice, the Keyboard
Test never seizes a device or imports IOKit/Core Graphics into a decision, and
exactly one production file creates the keyboard event tap. [AGENTS.md](AGENTS.md)
keeps the list with the reasons.

## Release

A release is two single-arch disk images, built with no hand-run steps:

| Artifact | Architecture |
| --- | --- |
| `Tempered-<version>-arm64.dmg` | aarch64 — Apple silicon |
| `Tempered-<version>-x86_64.dmg` | x86_64 — Intel |

Each one is archived with `xcodebuild archive` for its own architecture, signed
with a Developer ID Application identity under the hardened runtime and a secure
timestamp, notarized with `xcrun notarytool` using an App Store Connect API key,
stapled, verified, and only then published as a GitHub Release with notes.
[`.github/workflows/release.yml`](.github/workflows/release.yml) is the CI entry
point; the work itself is in `scripts/release.sh`, so the same pipeline runs on a
maintainer's Mac.

### Cut a release

```sh
git checkout prod && git pull
git tag v0.2.0             # the marketing version, as in project.yml
git push origin v0.2.0     # fires the Release workflow
```

Or run it by hand: **Actions → Release → Run workflow**, with the existing tag as
the input. The workflow never creates a tag, refuses a tag that does not exist,
and publishes only artifacts it has already verified.

### Secrets

The seven Apple credentials live only in repository Actions secrets. They are
read from `secrets.*` into environment variables and never written into a file
in the tree, echoed into a log, or interpolated into a shell command line;
`scripts/require-release-secrets.sh` fails the job before anything is compiled
when one is missing, and prints only their names.

| Secret | What it is |
| --- | --- |
| `APPLE_CERTIFICATE` | base64 of the Developer ID Application `.p12` |
| `APPLE_CERTIFICATE_PASSWORD` | the password that `.p12` was exported with |
| `APPLE_SIGNING_IDENTITY` | `Developer ID Application: Name (TEAMID)` |
| `KEYCHAIN_PASSWORD` | any throwaway password for the temporary keychain |
| `APPLE_API_KEY` | App Store Connect API Key ID |
| `APPLE_API_ISSUER` | App Store Connect issuer UUID |
| `APPLE_API_KEY_CONTENT` | contents of `AuthKey_<KeyID>.p8` |

### Check a download yourself

No secret is needed to verify a published artifact:

```sh
./scripts/verify-release.sh --require-notarized ~/Downloads/Tempered-0.2.0-arm64.dmg
```

It asserts `Authority=Developer ID Application` — never the ad-hoc `-` that also
passes `codesign --verify` — plus the hardened runtime and secure timestamp on
the app, an empty entitlement set, the single architecture the filename claims,
a stapled notarization ticket, and that Gatekeeper accepts the download.

### Build signed artifacts locally

```sh
export APPLE_SIGNING_IDENTITY="Developer ID Application: Name (TEAMID)"
export APPLE_API_KEY=... APPLE_API_ISSUER=... APPLE_API_KEY_PATH=.../AuthKey_....p8
./scripts/release.sh                    # both arches, notarized and stapled

./scripts/release.sh --skip-notarize    # signed only; needs no App Store key
```

`--skip-notarize` exists to exercise the pipeline without Apple's service. Its
artifacts pass the Developer ID assertions but carry no notarization ticket, so
they are not publishable.

Tempered's entitlement set is deliberately empty:
[`Signing/Tempered.entitlements`](Signing/Tempered.entitlements) records why each
candidate entitlement is absent (no WebView, no sandbox, no JIT, no plugin
loading), and the verification fails on any entitlement key it was not told to
expect.

## Protocol notes

Tempered speaks ZMK Studio's protocol unchanged. The details that shape the
client follow.

### Frame grammar

Every message travels inside a frame. There is no length field and no checksum —
frames are delimited, and reserved bytes inside the payload are escaped:

```
frame   := SOF byte* EOF
byte    := ESC any | any-but-(SOF|ESC|EOF)

SOF = 0xAB    ESC = 0xAC    EOF = 0xAD
```

An `ESC` means "the next byte is literal", so a payload byte that happens to be
`0xAB`, `0xAC`, or `0xAD` is sent as `0xAC` followed by itself. A frame carries
exactly one serialised protobuf message. This grammar is recovered from firmware
source, not inferred; the codec is proven against golden vectors built from it.

### Wire discipline

- BLE writes stay within `ATT_MTU − 3`; request frames stay small, and the client
  never assumes a firmware buffer size.
- BLE responses arrive as GATT indications and are confirmed one at a time.
- Requests are correlated by `request_id`.
- Unsolicited notifications (`lockStateChanged`, `unsaved_changes_status_changed`)
  arrive on the same transport at any moment, including mid-conversation, and
  must be handled as they land.
- Every write is `SECURED`: it answers `UNLOCK_REQUIRED` until `studio_unlock`
  has been pressed on the keyboard. No edit is offered while locked.
- The UI never blocks on RPC I/O. Transport work happens off the main thread and
  in-flight writes are shown as in flight.

### Transports

- **BLE** via CoreBluetooth: scan filtered on service
  `00000000-0196-6107-c967-c5cfb1c2482a`, with the characteristic whose UUID
  shares that base and ends in `0001`, write-in / indicate-out, over an
  encrypted link (standard ZMK pairing).
- **USB** via IOKit: CDC-ACM ports are enumerated and **you** pick the port —
  the protocol has no VID/PID discovery, so port choice is the user's. Baud rate
  is irrelevant.

### Subsystems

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

### Persistence

Writes land in RAM immediately and are live on the next keypress; NVS only on
`save_changes`, and `discard_changes` reloads RAM from NVS. The unsaved-changes
indicator is therefore driven by firmware truth, not by the client's own
bookkeeping.

Tempered's own state is kept apart from the keyboard's, and apart from each
other: Profiles are one schema-versioned JSON container at
`~/Library/Application Support/Tempered/Profiles/profiles.json`; exported
documents are ordinary JSON files the user chooses a home for; and the Settings
pane's one preference is a single `UserDefaults` key (`modifierDisplay`) — a
preference, not a document. None of the three is ever treated as the keyboard's
live state; applying a Profile ends in Unsaved Changes like any Import.

### Validation the client owes

The firmware does not defend itself everywhere, so Tempered validates before
anything reaches the wire:

- `timeout_ms`, `require_prior_idle_ms` (including its `−1` floor), and `layers`
  are not range-checked server-side.
- Unknown `ConfigField.key`s are silently ignored rather than rejected.
- `hold_trigger_key_positions` is capped at 32 positions.
- Slot capacity must be counted per kind, from a total.

Errors map to visible outcomes: `RPC_NOT_FOUND` disables a section,
`MSG_DECODE_FAILED` and oversized or slow responses surface as errors, and
`UNLOCK_REQUIRED` sends the user to the unlock instruction rather than a dead
end.

### Message codegen

The Swift message types in `Sources/Tempered/Protocol/Generated/` are generated
and committed, never hand-edited. They come from the pinned protos in
`proto/zmk/` — a verbatim copy of
`danielsvane/zmk-studio-messages@d06625ce` (the revision the firmware builds),
carrying upstream's `core`, `behaviors` and `keymap` messages plus the fork's
`combos` and custom-behaviour extensions. The protos are vendored so
regeneration needs no network and so the pin is a commit rather than a branch
tip that can move; [proto/README.md](proto/README.md) records the provenance and
how to verify the copy.

```sh
./scripts/proto-codegen.sh           # regenerate (needs protoc + protoc-gen-swift 1.41.0)
./scripts/proto-codegen.sh --check   # fail if the committed output is stale
```

The runtime and the generator are pinned together: `project.yml` resolves
SwiftProtobuf at exactly `1.41.0`, and the script refuses any other
`protoc-gen-swift`. Regeneration is byte-stable, so a diff after running it is a
real change — a moved pin or a toolchain mismatch — not noise.

### Bundled Physical Layout

The Temper layout ships as generated data, never hand-copied. The source is the
firmware's own declaration — the `physical_layout0` node of
`boards/shields/temper/temper.dtsi`, vendored verbatim in
[`firmware/temper.dtsi`](firmware/temper.dtsi) at
`AdrianBonpin/temper-case-and-config@f7b1b4f` (provenance and the verification
recipe: [firmware/README.md](firmware/README.md)). The generator transcribes its
36 `key_physical_attrs` cells into the protocol's own
`zmk.keymap.PhysicalLayout` shape, in centi-units and centi-degrees exactly as
the wire reports them, so the bundled geometry and a connected keyboard's
geometry are one type and can be compared.

```sh
./scripts/layout-codegen.sh           # regenerate Sources/Tempered/Device/Generated/TemperLayout.swift
./scripts/layout-codegen.sh --check   # fail if the committed output is stale
```

`--check` is part of `scripts/check.sh` and of CI, so editing the vendored
source without regenerating is a red build rather than a stale bundle, and
`TemperLayoutTests` pins hand-derived geometry so a silent misparse fails the
unit tests instead of painting a wrong keycap. Nothing here draws anything: the
canvas owns rendering.

## Design language and information architecture

Both are inherited deliberately, and both are recorded in the spec.

**Design language** — gridline's raw values: dark and light colour tokens (zinc
ramp, one blue accent), shape by role (pill buttons, `lg` inputs, `xl` panels,
`2xl` glass dialogs), 1px borders as the only separation device, Outfit for UI
with Space Mono reserved for keycap labels, HID usage codes, and layer indices,
a deliberately tiny type scale, and a 150 ms motion curve. Only values transfer —
gridline is a Tailwind app, and no class strings come with them. The values, with
the gridline source for each, the font decision, and the icon pipeline, are in
[docs/design-tokens.md](docs/design-tokens.md).

**Information architecture** — Keychron Launcher's shell, re-sectioned: a sidebar
in three sections — **Session** (the keyboard in front of you: its facts, lock
state and battery), **Editor** (what you change on it: Keymap / Combos /
Behaviours / Keyboard Test) and **Profiles** (what you kept from it) — a centre
canvas, a right rail (Physical Layout selector, Export / Import / Reset, Save /
Discard) that collapses behind a visible toggle so the canvas can take the full
width, and the bottom Behaviour Picker. Two substitutions are forced. Launcher's
bottom panel is a flat QMK keycode palette, which cannot express a ZMK binding, so
it becomes a behaviour and parameter picker populated from firmware metadata; and
choosing the keycode *inside* a binding is the [Key Selector](#the-key-selector)'s
job, not a menu. On the canvas, keycaps keep a small proportionate gap that is a
rendering inset — the firmware's Physical Layout geometry is untouched and
remains authoritative — and every layer-switch binding carries a marker, with a
"held open by" note on the layer it holds open.

## Repository layout

```
.
├── AGENTS.md                     # build/test conventions for agents and contributors
├── GLOSSARY.md                   # project vocabulary; retired terms
├── LICENSE                       # Apache License 2.0
├── NOTICE                        # third-party attribution
├── README.md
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
committed. Everything else in that shape is the shipped tree; the build order
that produced it is recorded ticket by ticket under
[docs/tickets](docs/tickets/tempered-native-client/README.md) (v1) and
[docs/tickets/tempered-v2](docs/tickets/tempered-v2/README.md) (v2).

## Documentation

| Document | For |
| --- | --- |
| [GLOSSARY.md](GLOSSARY.md) | The words this project uses — and the ones it refuses |
| [ADR 0001](docs/adr/0001-xcodegen-managed-project.md) | Why the Xcode project is generated from `project.yml` |
| [ADR 0002](docs/adr/0002-capability-probing-not-version-gating.md) | Why features are probed, never version-gated |
| [ADR 0003](docs/adr/0003-profiles-stored-app-side.md) | Why Profiles are stored app-side, and what that amends |
| [ADR 0004](docs/adr/0004-non-rpc-device-surfaces.md) | Why battery and the Keyboard Test read platform channels outside the protocol |
| [ADR 0005](docs/adr/0005-offline-import-consequence-retired.md) | Why ADR 0003's decision stands and its "offline import" consequence does not |
| [The v1 spec](docs/superpowers/specs/2026-12-01-tempered-native-client.md) | Problem, solution, constraints, seams, and open questions |
| [The v2 spec](docs/superpowers/specs/2026-12-02-tempered-v2.md) | Profiles, Settings, battery, the Keyboard Test, and the editor's rough edges |
| [v1 tickets](docs/tickets/tempered-native-client/README.md) | The v1 build order, ticket by ticket |
| [v2 tickets](docs/tickets/tempered-v2/README.md) | The v2 build order, ticket by ticket |
| [AGENTS.md](AGENTS.md) | Commands, GUI-session requirement, branching conventions |

## Support

Tempered is free and unlicensed: there is nothing to buy, no account to make and no
feature held back. If it earns a place in your day, you can
[buy me a coffee on Ko-fi](https://ko-fi.com/adrianbonpin) — the same page is in the app,
under **Help → Support Tempered…**. Nothing is sent when you click: the app hands the URL
to your browser and learns nothing about the answer.

## License

Tempered is licensed under the [Apache License, Version 2.0](LICENSE).

[NOTICE](NOTICE) carries the attribution this project owes: the ZMK Studio
protocol and message definitions (upstream `zmkfirmware/zmk-studio` and the
`danielsvane/zmk-studio-messages` fork), gridline's design language, and Keychron
Launcher's information-architecture inspiration.

Releases are Developer ID signed, notarized, and stapled, as two single-arch
DMGs. Verification asserts `Authority=Developer ID Application` — never an
ad-hoc signature that merely looks valid. See [Release](#release).

## Security

Please do not report vulnerabilities in public issues. See
[SECURITY.md](SECURITY.md) for how to disclose privately and which releases are
supported.

Tempered has no telemetry, no accounts, and no network services: it talks to a
keyboard over a local transport and to nothing else. The one external address it
can open is the Ko-fi link under **Help → Support Tempered…**, and only when you
click it.
