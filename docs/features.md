# The editor, in detail

What Tempered does once you are connected, why it is a native app, and what it
works against. The front page ([README.md](../README.md)) gives the short version;
this page is the full one.

- [Why a native client](#why-a-native-client)
- [Connecting](#connecting)
- [The keymap canvas](#the-keymap-canvas)
- [Quick-assign and plain-English labels](#quick-assign-and-plain-english-labels)
- [Combos and runtime behaviours](#combos-and-runtime-behaviours)
- [Layers](#layers)
- [Saving, discarding, and leaving](#saving-discarding-and-leaving)
- [Export, Import, Reset](#export-import-reset)
- [Settings](#settings)
- [What it works against](#what-it-works-against)
- [Degrading gracefully](#degrading-gracefully)

## Why a native client

The existing ZMK Studio desktop client is a web-technology app: Tauri wraps a
React UI in a WebView, so its windows, menus, text input, and accessibility are
web behaviour wearing a Mac bundle. Tauri does produce a genuine signed Mach-O
application — this is not about escaping a web page. It is about replacing the
interface layer with one that behaves like a Mac app.

Tempered is that client: native navigation, native menus and shortcuts, native
text editing, native VoiceOver, dark-first design tokens that honour the system
appearance. It is Swift 6 / SwiftUI, with AppKit where the platform demands it.
The protocol layer stays exactly where the firmware left it, so the same keyboard
works with Tempered and with the web client.

The web client is not replaced. It remains the fallback, untouched.

## Connecting

Tempered connects to a keyboard over **Bluetooth LE** or **USB CDC-ACM serial**.
Devices are listed by name, and the keyboard's lock state is visible and
instruction-rich: press `studio_unlock` on the keyboard and Tempered tells you so,
rather than hiding every control behind a dead end.

Over USB you pick the port yourself, because the protocol has no VID/PID
discovery. Over Bluetooth the scanner filters on the ZMK Studio service, so only
keyboards that speak the protocol appear.

No session is stored or re-established behind your back: a session starts when you
start it, and ends when you end it or close the app.

## The keymap canvas

The canvas draws the keymap against the keyboard's own reported **Physical
Layout** — positions, sizes, rotations — so a split board or an ortholinear board
looks like itself, not like a stretched grid. One layer is shown at a time, with a
layer strip and zoom.

Keycaps carry a deliberate, small, proportionate gap that is a rendering inset:
the firmware's geometry is untouched and remains authoritative.

Layer-switch bindings carry a marker on the canvas, and the layer they hold open
says which key is holding it.

## Quick-assign and plain-English labels

**Quick-assign**: select a key, pick a behaviour whose parameters arrive
pre-filled with defaults from the behaviour's own metadata, and it applies
immediately. Selection then advances to the next key in row order, so filling a
row is one pass, not nine round trips. `⌘Z` writes the previous binding back.

**Plain-English tooltips** are derived from the firmware's metadata — "Hold =
Layer 1, Tap = Space" — so choosing a binding never requires knowing ZMK syntax.
Hex is never the primary label; the eight modifiers follow
[Modifier display](#settings), so the same binding can read `⌘`, `⊞` or `LGUI`,
but never a different *key*.

## Combos and runtime behaviours

Combos and Behaviours are first-class sections of the Editor, alongside Keymap:

- **Combos** — add, edit and remove chords: key positions, binding, timeout,
  prior-idle, layer mask, slow-release. The pool is sparse, so an empty slot is
  absent rather than present-and-empty.
- **Behaviours** — create hold-tap and sticky-key behaviours. Their forms are
  rendered generically from the firmware's `ConfigSchema`, never hard-coded per
  behaviour, so a firmware that reports a new field gets a field rather than a
  silent drop.

Slot identity and per-kind availability are shown truthfully: the firmware
reports a *total* slot count, not a per-kind one, so the client does the
accounting it owes.

## Layers

Layers are selectable, creatable and removable within the bounds the firmware
reports — never a layer the keyboard cannot hold. Renaming is offered where the
firmware allows it, and refused where it does not.

## Saving, discarding, and leaving

**Save** and **Discard Unsaved Changes** are always visible when changes exist,
and are driven by the firmware's own unsolicited notification rather than by the
client's bookkeeping. Quitting, or disconnecting with changes unsaved, raises a
confirm that names what would be lost.

**Disconnect** ends the session from the toolbar or the app menu, and raises the
same confirm when there are Unsaved Changes.

## Export, Import, Reset

All three live in the right rail:

- **Export** writes the full editable state as versioned, diff-stable JSON
  ([the keymap document](keymap-document.md)).
- **Import** validates a document against the *connected* keyboard before
  applying anything, and refuses a bad one whole, naming each issue.
- **Reset** restores Stock Settings behind a strong confirmation that offers
  Export first.

Import is not one undoable step, which the surface says rather than implies;
`⌘Z` still walks back binding edits individually.

## Settings

The standard macOS Settings scene, `⌘,`. There is exactly one preference,
**Modifier display**, so the pane is one question with three answers:

| Convention | `&kp LGUI` keycap | `&mt LGUI A` sentence |
| --- | --- | --- |
| Icons (macOS) — the default | `⌘` | `Mod Tap: Hold = ⌘, Tap = A` |
| Icons (Windows) | `⊞` | `Mod Tap: Hold = ⊞, Tap = A` |
| Text — the literal spellings | `LGUI` | `Mod Tap: Hold = Left GUI, Tap = A` |

The preference drives the label layer, so a keycap label *and* the plain-English
sentence beside it render whatever is chosen — no surface can pick its own
convention and disagree with the keycap next to it. There is no Apply button: the
click is the write, and the change reaches an editor that is already on screen.

It is a preference, not a document: one string under `modifierDisplay` in the
app's own `UserDefaults`, which is why it survives a relaunch without being a
file. Profiles and exported documents stay on disk (see
[Profiles](profiles.md)).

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
[ADR 0002](adr/0002-capability-probing-not-version-gating.md).

## Degrading gracefully

- Fork-only sections are **absent or visibly disabled** on a stock ZMK keyboard,
  not broken.
- Transport drops are surfaced with reconnect offered, never a silent hang.
- Protocol errors become visible errors with a reason, never a spinner forever.
- Everything is reachable by VoiceOver: the key canvas carries labels, values,
  actions, and row and layer rotors, and editing can be completed without a
  mouse.
