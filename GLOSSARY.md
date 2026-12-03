# Tempered

A native macOS client for ZMK Studio: edit keymaps, combos and runtime
behaviours on ZMK keyboards over BLE or USB, with a device-free demo mode.

## Language

**Tempered**:
The application this repository builds — a native macOS (SwiftUI/AppKit, no
WebView) client for ZMK Studio.
_Avoid_: "zmk-studio-native" (retired working title), "the native app",
"the studio rewrite".

**Demo Mode**:
A fully interactive editor session running against a **Synthetic Device**
with no hardware attached, always marked by a visible banner.
_Avoid_: "offline mode", "test mode", "sandbox".

**Synthetic Device**:
The in-process implementation of the ZMK Studio RPC surface that Demo Mode
talks to, modelling a Temper.
_Avoid_: "mock device", "fake keyboard", "demo backend".

**Transport**:
A byte path between Tempered and a keyboard — BLE GATT or USB CDC-ACM
serial — carrying **Frames**.
_Avoid_: "connection" when the byte path specifically is meant; "link"
(that word belongs to the split's halves).

**Serial Port**:
A CDC-ACM tty macOS creates for a USB device, named by the USB product string
the device reports — the USB transport's row on the connect screen. Tempered
never picks one for the user: a CDC-ACM port carries nothing that identifies
its device as a keyboard, so the port is the user's choice.
_Avoid_: "device" (that is the keyboard); "COM port" (Windows); "modem port"
(a dial-up node — and what macOS calls its own Bluetooth serial port, which
Tempered deliberately does not list).

**Frame**:
The ZMK Studio wire envelope: SOF/EOF delimited, ESC byte-stuffed,
containing one serialized protobuf message. It has no length field and no
checksum.
_Avoid_: "packet"; "message" when the envelope rather than the protobuf
payload is meant.

**Capability Probe**:
Feature detection by request: ask the firmware for a fork-only subsystem
and read `RPC_NOT_FOUND` as "unsupported". The only such mechanism — the
protocol has no version negotiation.
_Avoid_: "version check", "protocol negotiation" (none exists).

**Quick-assign**:
Select a key, pick a behaviour with sensible defaults; it applies
immediately and selection advances to the next key in row order.
_Avoid_: "remap mode" (Keychron's term for its flat-keycode flow).

**Behaviour Picker**:
The bottom panel where a key's behaviour and parameters are chosen,
populated from the firmware's own behaviour metadata and rendered from its
parameter schemas.
_Avoid_: "keycode palette" (QMK's flat model, deliberately not built).

**Slot**:
An index-identified pool entry — a combo slot or a runtime-behaviour slot.
Identity is the index; absent indices are empty slots, not
present-and-empty ones.
_Avoid_: "row"; "ID" when the integer index is meant.

**Unsaved Changes**:
Edits live in firmware RAM but not yet in NVS; disclosed by an unsolicited
notification and cleared by save or discard.
_Avoid_: "dirty state", "pending changes".

**Stock Settings**:
The firmware's compiled-in configuration. Reset restores them.
_Avoid_: "factory reset"; "default keymap" (ambiguous with the devicetree
Keymap itself).

**Profile**:
A named, icon- and color-marked snapshot of one keyboard's full editable
state — the same content an exported document holds — stored by the
application, never on the keyboard, and applied through the validated
Import path. No Profile is ever treated as the keyboard's live state.
_Avoid_: "preset"; "active layout" (nothing tracks which profile is live).

**Key Selector**:
The modal that chooses a single keycode — a full keyboard view or a
grouped, searchable list — fed by the complete ZMK keycode catalogue.
_Avoid_: "keycode palette" (QMK's flat model); "key picker" when the
behaviour panel is meant (the Behaviour Picker is the bottom panel).

**Keyboard Test**:
The editor surface that lights up keycaps from keystrokes pressed on the
session's own keyboard — usage-level, device-scoped observation, with layers
shown by inference — and that can optionally **capture** those keys so they do
not type into the app behind the window.
_Avoid_: "test matrix" (VIA's firmware-RPC feature, deliberately not
built); "key tester" for anything that is not this surface.

**Capture**:
The Keyboard Test's optional mode: a modifying event tap in front of the focused
application that holds keystrokes back, so testing a key no longer types into
whatever is behind the window. It is scoped **in time** — only while the test is
open — because macOS reports no per-device attribution for an event tap, so while
it is on it holds back every keyboard on the Mac. Nothing is seized, and the
canvas still lights every press.
_Avoid_: "seize" / "take over the keyboard" (Tempered never does); "key logging"
(nothing is recorded or sent); "global capture" without saying it is scoped to
the open test; "capture" for the HID observer, which *reads* and is what the
canvas draws.

**Accessibility**:
The macOS consent (`kTCCServiceAccessibility`) that lets **capture** hold a
keystroke back from the focused app. The second user consent the Keyboard Test
needs, distinct from **Input Monitoring**, and never an entitlement.
_Avoid_: the UI's own accessibility work (that is "accessibility is part of
correctness", not this permission); "automation permission".

**Disconnect**:
The verb that ends a session, offered in the toolbar and the app menu; with
**Unsaved Changes** it raises the confirm whose answers are Save and
Disconnect, Discard and Disconnect, or Cancel. Demo Mode is **left**, not
disconnected — a Synthetic Device is not connected hardware, so the same
control reads *Leave Demo Mode* there.
_Avoid_: "log out", "close the connection" (the control ends the session,
not the link), "quit" (that is the app's own termination and keeps its
own warning).

**Modifier display**:
The Settings pane's one preference, and the label layer's selection: which
spelling the eight modifier keys take on every surface — macOS glyphs
(`⌘ ⌥ ⌃ ⇧`, the default), the Windows convention (`⊞` plus Ctrl / Alt /
Shift), or v1's literal text (`LGUI`, `Left GUI`).
_Avoid_: "keyboard layout" (that is the **Physical Layout**); "modifier keys"
(a setting is not a set of keys); "glyph mode" / "text mode" (the retired
two-way framing — there are three conventions).

Carried from the firmware repo (`temper-case-and-config/GLOSSARY.md`),
same meanings:

**Keymap**: the authoritative description of what each key does on each
layer. _Avoid_: "keymap file" for a copy of one.

**Binding**: a behaviour plus up to two parameters; the unit the editor
edits. _Avoid_: "keycode" for a binding.

**Keycode**: a single HID usage value; only ever a parameter of a
**Binding**. _Avoid_: using it to mean a behaviour.

**Physical Layout**: the geometry a Keymap is drawn against — each key's
position, size, rotation. _Avoid_: "layout" unqualified.

**Reserved Layer**: a layer declared reserved with no bindings, kept in the
Keymap so Studio can create layers at runtime. _Avoid_: "empty layer",
"spare layer", "placeholder layer".

## Relationships

- A **Transport** carries **Frames** between Tempered and a keyboard's
  Studio service.
- A **Keymap** holds many layers; a layer holds one **Binding** per key
  position.
- A **Physical Layout** indexes the key positions of exactly one
  **Keymap**.
- A combo or runtime behaviour occupies one **Slot**.
- **Demo Mode** binds the editor to a **Synthetic Device**; a connected
  session binds it to a real keyboard through a **Transport**.
- A **Profile** stores the same full editable snapshot an exported document
  holds, records its origin keyboard, and is applied through the same
  validated path as **Import**.
- **Modifier display** chooses the words the label layer uses; a keycap, the
  sentence beside it and the pickers' option lists all read that one choice.
- The **Keyboard Test** observes the session's own keyboard through the
  platform's HID side, never through the protocol; the layer it shows is
  inferred from the bindings, never read from the firmware. Its **Capture** mode
  is scoped to the open test, not to a device, and every escape from it is
  stated on the surface.

## Flagged ambiguities

- "Reset" vs "Discard" vs "Import" — three different verbs. Resolved: the
  right-rail **Reset** restores **Stock Settings**; **Discard Unsaved
  Changes** reloads RAM from NVS; **Import** applies a JSON document. None
  of them means either of the others.
- "Routes" — resolved at the v2 spec: the sidebar section over Keymap /
  Combos / Behaviours / Keyboard Test is **Editor**; "Routes" is retired
  from user-facing copy.
- "Native" — resolved in the firmware repo's glossary: say "native macOS"
  when platform-UI is meant. The existing Tauri client also builds a real
  Mach-O bundle, so "native" alone claims nothing.
- "Settings" — resolved at the v2 spec: **Settings** is the macOS scene (⌘,)
  and its one v2 preference is **Modifier display**; a keyboard's stored
  settings are **Stock Settings** only in the Reset verb's sense.
