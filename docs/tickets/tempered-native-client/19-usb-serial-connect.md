# 19: USB serial connect end-to-end through the shell

**What to build:** The cable path works too: CDC-ACM ports enumerate by product name, the user picks one, the same handshake, lock, and probe flow runs over the wire — and an unplug surfaces with reconnect offered. Serialized after the BLE ticket because both integrate the connect screen.

**Type:** feature

**Blocked by:** 17

**Seams:** Scripted handshake rides seam 2; real IOKit enumeration is that seam's stated miss — verified manually with a USB-connected keyboard.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/17
**Tracker state:** in_progress
**Status:** in_review

- [x] A USB-connected Studio keyboard appears in the serial section by product name and connects *(**observed on a real cable**: the section reported "1 port" and listed **`RanTemper` — `/dev/cu.usbmodem2101`**; Connect opened the shell with device name `RanTemper` and no demo banner. Proven by test too: `SerialPortListTests`, `SerialSessionConnectTests.testChoosingAListedPortByNameConnectsIt` — see [the verdict](#manual-hardware-verification-the-real-cables-verdict))*
- [x] The same handshake, lock, and Capability Probe flow completes as over BLE; routes enable identically *(**observed on a real cable**: device info and lock state came back over USB, the keyboard was locked at connect (unlock modal, Combos and Behaviours "Not confirmed" and disabled), and ~15 s later the lock re-read settled to Unlocked — the modal closed and **both fork routes enabled**, i.e. the deferred probes settled over the cable. Same code path: `EditorSession.begin(transport:demo:link:closeLink:)`, not a copy. Proven by test too: `testTheHandshakeReportsDeviceInfoLockStateAndProbedCapabilities`, `testAKeyboardWithoutTheForkClosesTheForkOnlyRoutes`, `testALockedKeyboardStillConnectsAndSettlesItsProbesAfterTheUnlock`)*
- [x] An unplug surfaces as a visible error with reconnect offered; the app never hangs *(proven by test: `testAnUnplugIsAVisibleFailureWithReconnectOffered`, `testTheAppNeverReconnectsOnItsOwn`, `testReconnectingAfterAnUnplugRunsTheWholeHandshakeAgain`, `testABusyPortExplainsItselfAndStillOffersThePort`, `testAPortThatIsGoneExplainsItself`. **The unplug itself was not observed on hardware**: nobody pulled the cable during the run, and a 90 s hold of a live USB session saw no drop and no self-reconnect — see [what remains](#what-remains-unobserved))*
- [x] Manual verification against a real keyboard over USB is recorded in the ticket — the record below, for criteria 1 and 2; the unplug step of criterion 3 stays open

## What landed

**The transport is three layers, and only the bottom one is IOKit** — the same
shape ticket 17 gave BLE, because the same lesson applies: a `CBPeripheral` cannot
be fabricated in a test, and neither can an `IOSerialBSDClient`.

| Layer | Type | What it decides |
| --- | --- | --- |
| IOKit adapter | `IOKitSerialDriver`, `SerialTransport` | Nothing: walk the registry, read the facts each node states, open the tty, set raw mode, read bytes, write Frames, report the end |
| Decisions | `SerialPortFilter`, `SerialPortList`, `SerialPort`, `SerialLinkError`/`SerialFailureMapping`, `SerialReconnectPolicy`, `SerialLineDiscipline` | Everything: which nodes are CDC-ACM ports, what a port is called when it has no name, what an `errno` means, what an end-of-stream means, what to offer next, what termios attributes a Frame needs |
| Session | `SerialPortDiscovery`, `EditorSession` | Listing bookkeeping, then the same handshake Demo Mode and BLE run |

The seam is `SerialPortDriving` (`SerialPortDiscovery` never sees IOKit) and
`SerialPortLinking` (`EditorSession` never sees IOKit at all). Both are faked in
the unit tests (`FakeSerialDriver`), which is why every decision above is proven
without a cable.

**The listing has no filter that could pick "the keyboard", and the section says
so.** CoreBluetooth could filter a scan on the Studio service; a CDC-ACM port
carries nothing that identifies its device as a keyboard, and the protocol has no
VID/PID discovery. So the section lists what macOS reports and states plainly that
the port is the user's to pick. What it *does* filter is the serial nodes macOS
makes for itself — the Bluetooth modem port, the debug console, the wireless debug
port — which are serial ports and not keyboards. `SerialPortFilter` recognises a
CDC-ACM port from three independent registry facts (a USB interface class of 2 or
10, a driver class naming the CDC stack, or a `cu.usbmodem…` node), none of which
a built-in node has; `SerialPortList` folds the two nubs of one USB tty (dial-in
and callout, which state the same callout path) into **one row**.

**The list is a snapshot, refreshed while the section is on screen.** IOKit
publishes no hot-plug event for a tty, so `SerialPortDiscovery` re-asks every two
seconds while the connect screen is visible — which is how a cable plugged in after
the screen appeared still turns into a row, and how a cable pulled removes one.
Unlike the radio, this needs no permission prompt, so the section looks on
appearance instead of making the user press a button first.

**An unplug is the same drop the radio produces.** `SerialTransport`'s read side
ending (end-of-stream, or `EIO`/`ENXIO`/`ENODEV` from `read(2)`) is classified by
`SerialFailureMapping.lossError` as `.unplugged`, the transport reports
`.disconnected`, `StudioClient` finishes its streams, and `EditorSession`'s lock
observer ending is what notices — the drop signal ticket 17 built, with no new
plumbing per transport. `reportLinkLoss()` ends the session, writes the sentence
and sets `reconnectTarget` for the port; nothing reconnects on its own.

Two session-model changes were needed for a second transport to be honest rather
than BLE-shaped:

- `SessionLink` (`.bluetooth(BLEKeyboard)` / `.serial(SerialPort)`) replaces the
  session's `bluetoothKeyboard`, and `reconnectTarget` is one of those — so a drop
  names the cable that dropped and the Reconnect button calls the transport that
  owns it (`connectBLE` / `connectSerial`), instead of the shell having a
  BLE-only field and a second parallel one.
- `EditorSession.begin(transport:demo:link:closeLink:)` takes the link rather than
  a keyboard. The handshake, the lock gate, the deferred Capability Probes and
  `resynchroniseLockState()` are the same code for three paths: Demo Mode, BLE and
  USB.

**Raw mode, and why baud is deliberately not chosen.** CDC-ACM ignores line
coding, so `IOKitSerialDriver` keeps whatever speed the port was left at — picking
one would imply it mattered. What it *does* set is the tty's line discipline:
canonical mode buffers a Frame until a newline it never contains, `OPOST` expands
bytes on the way out, and echo sends the Frame back down the wire. All three
corrupt a Framed protobuf conversation silently. `SerialLineDiscipline.raw(_:)` is
a pure function of the current attributes (and is why that part is unit-tested),
and `SerialLineDiscipline.isRaw(_:)` is the check it cannot make about itself.

## Entitlements: no change was needed (finding, with evidence)

Ticket 17 found Bluetooth needed one Info.plist usage description and no
entitlement. Serial needs **neither**: `Signing/Tempered.entitlements` is still an
empty dict and `project.yml` gained no key.

- **No TCC service is involved.** A serial port is a device node, not a privacy
  surface: there is no consent prompt for enumerating the IORegistry or opening
  `/dev/cu.*`, and the running Debug app listed the registry's serial nodes on
  appearance with no prompt (see the verification record).
- **The nodes are world-writable and opening one is a POSIX permission, not an
  entitlement.** `/dev/cu.*` on this machine is `crw-rw-rw- root:wheel`; a plain
  uid-501 process opened `/dev/cu.Bluetooth-Incoming-Port` with
  `O_RDWR|O_NOCTTY|O_NONBLOCK`, read its termios and closed it, with no privilege
  and no entitlement.
- **`com.apple.security.device.serial` / `device.usb` are *sandbox* entitlements,
  and Tempered is not sandboxed** (spec open question 4, `Signing/Tempered.entitlements`).
  They are meaningless without App Sandbox, exactly as
  `com.apple.security.device.bluetooth` was for BLE.
- **Hardened runtime adds no device restriction.** It governs code injection
  (dyld environment, JIT, unsigned libraries), not file descriptors or IOKit
  registry reads.
- **The release pipeline still passes, with the serial transport compiled in.**
  `scripts/verify-release.sh` fails closed on any entitlement outside its
  (empty) allow list, so this is asserted rather than assumed:

      APPLE_SIGNING_IDENTITY="Developer ID Application: Adrian Alfred Bonpin (RYYQYRYY9T)" \
          ./scripts/release.sh --arch arm64 --skip-notarize
      …
      identity:   Authority=Developer ID Application: Adrian Alfred Bonpin (RYYQYRYY9T)
      runtime:    hardened (flags=…runtime)
      entitlements: none (minimal verified set: empty)
      arch:       arm64 (single-arch, as expected)
      verify-release: PASS — 2 artifact(s) Developer ID signed (arm64)
      release: PASS

  and the signed artifact's own signature agrees: `codesign -d --entitlements -`
  prints an empty `[Dict]`.

`--skip-notarize` is used only because there is no App Store Connect key on this
machine; the pipeline refuses to notarize without one rather than downgrading, so
notarization itself remains unchecked here (unchanged from ticket 17).

## Verification record

**Unit tests — `./scripts/check.sh` → `==> check passed`, 497 tests, 0 failures**
(442 before this ticket; the new 55 are below). **After merging the integration
branch's tip into this branch, 514 unit tests, 0 failures** — the extra 17 are
the label work that landed there, not this ticket's:

| Suite | Tests | What it pins |
| --- | --- | --- |
| `SerialPortListTests` | 16 | The rows, from a fake IORegistry surface: product name, one row for a two-nub tty, the documented no-name fallback (`Serial port (usbmodem14101)`), the empty case, the built-in nodes excluded, a vendor-specific USB serial port excluded, each of the three CDC-ACM evidence sources alone, ordering, and the node name an accessibility identifier uses |
| `SerialLinkFailureTests` | 11 | `errno` → `SerialFailureCode` → `SerialLinkError` for busy/absent/permission/I/O, end-of-stream and the yanked-cable errnos as `.unplugged`, a failure with the device still attached as `.linkLost`, a refused write, and `SerialReconnectPolicy`'s offer for each |
| `SerialLineDisciplineTests` | 5 | Raw mode clears canonical/echo/signal/`OPOST`/`ICRNL`/`IXON`, keeps `CREAD`/`CLOCAL`/8-bit/no-parity and the port's speed, reads as soon as a byte arrives, is recognisable as raw (and cooked mode is not), and is idempotent |
| `SerialPortDiscoveryTests` | 10 | The section lists what the registry reports by name, answers the empty case honestly, filters macOS's own nodes, shows an unreadable registry as a visible failure, picks up a cable plugged in later by re-listing, stops re-listing when stopped, releases the driver, types a connect refusal, and records a live link's death **without reconnecting** |
| `SerialSessionConnectTests` | 13 | A listed port connects by product name (criterion 1); the full handshake and route availability, a stock keyboard's closed routes, and a locked keyboard's deferred probes settling after unlock (criterion 2); an unplug as a visible failure with the port offered, no self-reconnect, a second connect running the whole handshake again, a busy port and a gone port explaining themselves (criterion 3); leaving and the connecting-phase copy |

**UI tests — `./scripts/ui-test.sh`, `** TEST SUCCEEDED **`, 17 tests, 0
failures**, before and after the integration merge. The ticket-08 first-launch
test now asserts the serial section's live
behaviour instead of the retired "Not available yet" placeholder: the section is
present, says it lists CDC-ACM ports by product name, offers an enabled **Refresh**
(no permission is needed to list), and reaches an answer — a port row, or the
honest "No serial devices found. Plug the keyboard in with a USB data cable; macOS
names the port after the keyboard." The assertion is written to pass whether or not
a cable is attached to the machine running it.

**In the running app (Xcode Debug build).** Launched and inspected by hand at
both ends of the state space — no screenshot is committed, because this repository
carries no binary assets under `docs/`:

- **No CDC-ACM device attached:** **USB serial**, status **No ports**, an enabled
  **Refresh**, the copy explaining that the port is the user's to pick, and the
  empty sentence "No serial devices found. Plug the keyboard in with a USB data
  cable; macOS names the port after the keyboard." Nothing clipped, no permission
  prompt.
- **The real keyboard on a USB cable:** status **1 port** and one row,
  **`RanTemper`** with `/dev/cu.usbmodem2101` beneath it and an enabled **Connect**
  (see the hardware verdict below for what Connect then did).

**The registry walk, run for real.** A throwaway probe using the same IOKit calls
as `IOKitSerialDriver.descriptions()`, before the reflash, when only macOS's own
serial nodes existed:

    == IOSerialBSDClient nodes
      callout=/dev/cu.wlan-debug type=IOSerialStream classes=AppleSamsungSerial < AppleH15IO < AppleARMPE
      callout=/dev/cu.debug-console type=IOSerialStream classes=AppleSamsungSerial < AppleH15IO < AppleARMPE
      callout=/dev/cu.LGRN7EB type=IOSerialStream classes=IOUserSerial < IOUserService < IOBluetoothHCIController
      callout=/dev/cu.Bluetooth-Incoming-Port type=IOSerialStream classes=IOUserSerial < IOUserService < IOBluetoothHCIController

All four are filtered out (no CDC interface class, no CDC driver name, no
`usbmodem` node), which is exactly the app's "No ports". The same probe walked up
from a **real USB interface** to prove the two properties the CDC branch reads are
the right ones on this macOS:

    == IOUSBHostInterface nodes
      bInterfaceClass=17 USBProductName=Billboard Device
      bInterfaceClass=3  USBProductName=RanTemper

and, after the reflash, it read the real port — the description the app builds for
it is in the hardware verdict below.

**A note for whoever runs the UI suite next:** `xcuitest` fails oddly — every
element at a negative y, the app reported `Disabled` — when the app's *restored*
window frame is mostly off-screen. The frame is saved in the app's preferences
(`NSWindow Frame SwiftUI.WindowGroup…`), so a window moved there by hand breaks the
suite until it is moved back. This bit this ticket once and cost an hour of
diagnosis; it is an environment problem, not a code one.

## Manual hardware verification: the real cable's verdict

**Run against the owner's real Temper over USB CDC-ACM. Criteria 1 and 2 PASS.**
Criterion 3's unplug was not observed (see [what remains](#what-remains-unobserved)).
The probe was a **temporary XCUITest** — written, run against the real app, and
deleted before this branch's commit; AGENTS.md keeps hardware out of the committed
UI suite, so nothing in `TemperedUITests` needs a keyboard.

**What had to change first was the firmware, not Tempered.** An earlier attempt in
this ticket found no serial port at all: the flashed build exposed one USB
interface, of class 3 (HID), so the host created no tty. The repository has carried
`snippet: studio-rpc-usb-uart` since its first commit (and in released v1.5.1); the
keyboard was simply running an older flash. After reflashing the central half, it
enumerates three interfaces:

    ioreg -c IOUSBHostInterface
      bInterfaceClass 17 (billboard), 2 (CDC comm), 10 (CDC data), 3 (HID)
    ls -l /dev/cu.usbmodem2101
      crw-rw-rw-  1 root  wheel

and Tempered's own enumeration reads it as:

    callout=/dev/cu.usbmodem2101
      productName=RanTemper
      interfaceClasses=[10, 10]
      driverClassNames=["AppleUSBACMData", "AppleT8122USBXHCI", "AppleH15IO", …]

Note what that dump says about the filter: the ACM driver is **`AppleUSBACMData`**,
whose name contains no "CDC", and its `IOSerialBSDClientType` is `IOSerialStream` —
not `IODialinDevice`. The two facts that do match are the CDC data interface class
(10, inherited onto the driver) and the `usbmodem…` node name. Had the filter
depended on either the driver's name or the BSD client type, a real ZMK keyboard
would not have been listed at all.

### Criterion 1 — listed by product name, and connects (PASS)

    PROBE: row name = RanTemper
    PROBE: usb status = 1 port
    PROBE: device name = RanTemper
    PROBE: demo banner = false

The row's label is exactly what the keyboard reports as its USB product string, the
status counts one port, and **Connect** reached the shell with the device name the
keyboard gave in `core.get_device_info` — the handshake ran over the wire, so the
link carried real Frames in both directions.

### Criterion 2 — the same handshake, lock and probe flow (PASS)

    PROBE: t+0s  lock=Locked   modal=true  combosEnabled=false combosBadge=true  behavioursEnabled=false
    PROBE: t+5s  lock=Locked   modal=true  combosEnabled=false combosBadge=true  behavioursEnabled=false
    PROBE: t+10s lock=Locked   modal=true  combosEnabled=false combosBadge=true  behavioursEnabled=false
    PROBE: t+15s lock=Unlocked modal=false combosEnabled=true  combosBadge=false behavioursEnabled=true
    PROBE: t+25s lock=Unlocked modal=false combosEnabled=true  combosBadge=false behavioursEnabled=true

That is the whole lock/probe story on a cable, and it matches what BLE did on the
same keyboard in ticket 17's round 2: connected locked → the unlock modal shown and
the fork-only routes visibly **"Not confirmed"** and disabled (the `SECURED`-handler
deferral), then the lock state re-read by the ticket-17 poll settling to
**Unlocked**, the modal closing and **Combos and Behaviours enabling** — the
deferred Capability Probes answering over USB. No unlock gesture was performed
during the run: the session's own re-read of `get_lock_state` is what moved it.

### What remains unobserved

- **Criterion 3's unplug was not observed on hardware.** Nobody pulled the cable
  during the run (correctly — this ticket does not touch the owner's hardware
  without being asked), so the live-session drop is proven by unit test only. A
  90 s hold of the live session showed `shell=true`, `usbFailure=none`,
  `reconnect=false` for every sample: no hang, and no reconnect on its own.
  To finish it: pull the cable mid-session and expect the connect screen with
  "The cable to … was disconnected, or the port went away. … Tempered will not
  reconnect on its own …", an enabled **Reconnect**, and one click to come back.
- **One observation, not a ticket-19 defect:** in the locked part of the run the
  keymap panel showed "The keymap could not be read." (`get_keymap` is `SECURED`)
  and it stays that way after the unlock settles — the canvas does not retry its
  read when the lock opens. The same thing happens over BLE; it belongs to the
  keymap loader, not to the transport, and is recorded here so it is not mistaken
  for a USB fault.

### What was and was not proven

- **Proven on real hardware:** enumeration of a real USB CDC-ACM port, the product
  name the row shows, opening the tty and carrying a full handshake, the lock state,
  the deferred Capability Probes settling, and both fork routes enabling.
- **Proven by test only:** the unplug/drop path and its reconnect offer, a busy or
  absent port, the raw-mode attributes, and the registry facts for nodes that are
  not CDC-ACM (this machine's four built-in serial nodes — filtered out, exactly as
  the app showed).
