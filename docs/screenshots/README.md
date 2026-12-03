# Screenshots

The images the READMEs draw from, captured from the built app rather than
composed: every file here is a screen capture of a running `Tempered.app`, at the
window's native **2×** resolution. They are not downscaled and carry no
annotations, because the thing a README image should prove is that the app really
draws what the prose says it draws.

All but `01-connect.png` and `08-onboarding.png` are **Demo Mode** against the
Synthetic Temper, so nothing in them is anybody's keyboard: no serial port, no
BLE identifier, no live state. Demo Mode reports the firmware's own keyboard name
(`RanTemper`, from `CONFIG_ZMK_KEYBOARD_NAME` in the Temper board's
`Kconfig.defconfig`), which is the name every keyboard running that firmware
gives — it is the board, not a particular person's device. The two shots that are
not Demo Mode are the connect screen (both transports found nothing, so neither
lists a device) and the first-run flow (which is over the connect screen, still
listing nothing).

| File | What it shows |
| --- | --- |
| `01-connect.png` (2560×1600) | The connect screen: "Your Keyboard" with Bluetooth LE and USB serial, both reporting no device on the machine that shot it, and the Demo Mode card under them. |
| `02-editor-keymap.png` (2560×1600) | Demo Mode, the Keymap route: the canvas with keycaps and modifiers drawn, the layer strip, the sidebar's Session / Editor / Profiles sections, and the right rail as it opens — collapsed. |
| `03-key-selector-grid.png` (2560×1600) | The Key Selector in **List** mode over the Behaviour Picker, with the pointer on a keycap square so the line under the grid reads `HOVER A · Letters`. The square holding the key's current keycode carries the blue ring. |
| `04-key-selector-keyboard.png` (2560×1600) | The same sheet in **Keyboard** mode: the drawn reference board fills the sheet, with the note that it is authored data and not this keyboard's physical layout. |
| `05-behaviour-options.png` (2560×1600) | The options sheet for a `Bluetooth` cell (key 8 on the CTL layer, `&bt BT_SEL 1`): six squares with their labels wrapped inside them, the detail line (`CURSOR Select Profile · …`), and — behind the sheet — the parameter row with the **Profile** argument the command brings with it. |
| `06-profiles.png` (2560×1600) | The Profiles section with one Profile saved from the session: its colour dot, icon and title, above "Save current state as Profile…" and "Import…". The row's verbs (Apply / Manage / Export) are quiet at rest, which is how the app draws them. |
| `06b-profiles-info.png` (660×390) | The section heading's ⓘ popover — "About Profiles" — where the section's prose lives. A crop of the popover itself; see the note below. |
| `07-settings.png` (1200×984) | The Settings window: Modifier display (Icons (macOS) chosen) with its detail lines, and Permissions showing both consents, each with its live state. |
| `08-onboarding.png` (2560×1600) | The first-run flow's last step, "You're ready": the three summary rows (both permissions, and the keyboard — not connected) and the "what next" rows, with the connect screen behind the sheet. |

## How these were shot, so they can be re-shot

Build first (`./scripts/build.sh`), then launch the built binary directly — not
through `open` — because the Demo Mode and onboarding launches below are
arguments:

```sh
APP=~/Library/Caches/Tempered/DerivedData-<checkout-key>/Build/Products/Debug/Tempered.app
"$APP/Contents/MacOS/Tempered" --ui-test-demo temper          # the editor surfaces
"$APP/Contents/MacOS/Tempered"                                # connect screen, first run
```

- **One frame for every window.** Set it through the accessibility API before
  each capture — `set position of window 1 to {100, 100}` and
  `set size of window 1 to {1280, 800}` from AppleScript's System Events, or the
  AX equivalent — and capture exactly that rectangle with
  `screencapture -x -o -R 100,100,1280,800 <file>`. That keeps the desktop, the
  menu bar and every other app out of the image, and keeps the images the same
  size as each other.
- **Hover is a real pointer move.** Two lines in these shots depend on it
  (`03`), and the tracking is an AppKit mouse-move monitor
  (`ChoiceGridPointerOverlay`), not a hover purely in SwiftUI: park the pointer
  outside the window, then move it onto the square, and capture while it stays
  there. `screencapture` does not draw the cursor.
- **`05`'s detail line is `CURSOR`, not `HOVER`.** That sheet is a popover, and
  pointer moves do not reach its overlay (the monitor sees only its own window's
  events), so the line was driven from the keyboard instead — ↑ ↓ ← → move the
  cursor, and the line names the square under it. It is the same affordance and
  a person can drive it the same way.
- **`06` needs one Profile saved first** — press "Save current state as
  Profile…" — and the store must not be the one the Mac's own owner uses. Add
  `--ui-test-profile-directory /tmp/tempered-profiles` to the launch: it is
  honoured only in Demo Mode (`ProfileStore.app`), so the shot is filled from a
  scratch store and `~/Library/Application Support/Tempered/Profiles` is never
  touched. Do not let the pointer rest on the save row: its `.help` tooltip is a
  window, and it lands in the capture.
- **`06b` is a crop.** The ⓘ popover is anchored to the section heading, which
  sits 60 pt from the window's left edge, so the 300 pt popover hangs ~73 pt
  left of the window — a window-aligned capture cuts the first words off. It was
  captured from a wider region and cropped to the popover, which is why it is the
  one image that is not 2560×1600.
- **`07` is 1200×984 because the pane is.** The Settings scene has a fixed
  600×492 window (`AXUIElementSetAttributeValue` on its size returns an error),
  so it cannot be shot at the editor's 1280 width; its Permissions list scrolls
  at that height, and the shot is the top of it. Both consents read **Granted**
  here because both were granted on the machine that shot it — the rows show
  whatever the Mac reports.
- **`08` needs the flag cleared first.** `defaults delete
  com.adrianbonpin.tempered onboarding.completed`, launch with no arguments,
  press Return three times (Welcome → Input Monitoring → Accessibility →
  You're ready) and capture. The app records the completion as it presents the
  flow, so the flag is `true` again afterwards; leave it that way, or the owner
  of the Mac gets the flow again on their next launch.
