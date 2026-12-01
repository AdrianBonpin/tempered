# 19: USB serial connect end-to-end through the shell

**What to build:** The cable path works too: CDC-ACM ports enumerate by product name, the user picks one, the same handshake, lock, and probe flow runs over the wire — and an unplug surfaces with reconnect offered. Serialized after the BLE ticket because both integrate the connect screen.

**Type:** feature

**Blocked by:** 17

**Seams:** Scripted handshake rides seam 2; real IOKit enumeration is that seam's stated miss — verified manually with a USB-connected keyboard.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/17
**Tracker state:** in_progress
**Status:** in_review

- [x] A USB-connected Studio keyboard appears in the serial section by product name and connects *(unit-proven, not hardware-observed: `SerialPortListTests` derives the rows from a fake IORegistry surface, `SerialSessionConnectTests.testChoosingAListedPortByNameConnectsIt` connects the listed port. **No CDC-ACM port exists on this machine to try it on** — see [manual verification](#manual-hardware-verification-not-performed))*
- [x] The same handshake, lock, and Capability Probe flow completes as over BLE; routes enable identically *(unit-proven: `SerialSessionConnectTests.testTheHandshakeReportsDeviceInfoLockStateAndProbedCapabilities`, `testAKeyboardWithoutTheForkClosesTheForkOnlyRoutes`, `testALockedKeyboardStillConnectsAndSettlesItsProbesAfterTheUnlock`; the connect path is the same `EditorSession.begin(transport:demo:link:closeLink:)` BLE and Demo Mode use, not a copy)*
- [x] An unplug surfaces as a visible error with reconnect offered; the app never hangs *(unit-proven: `testAnUnplugIsAVisibleFailureWithReconnectOffered`, `testTheAppNeverReconnectsOnItsOwn`, `testReconnectingAfterAnUnplugRunsTheWholeHandshakeAgain`, `testABusyPortExplainsItselfAndStillOffersThePort`, `testAPortThatIsGoneExplainsItself`)*
- [ ] Manual verification against a real keyboard over USB is recorded in the ticket — **not performed**, and it cannot be on the current firmware; see [manual verification](#manual-hardware-verification-not-performed) for the two proofs and the exact steps a human must take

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

**In the running app (Xcode Debug build).** Launched and inspected by hand —
no screenshot is committed, because this repository carries no binary assets
under `docs/`. With no CDC-ACM device attached the section renders as intended:
**USB serial**, status **No ports**, an enabled **Refresh**, the copy explaining
that the port is the user's to pick, and the empty sentence "No serial devices
found. Plug the keyboard in with a USB data cable; macOS names the port after the
keyboard." Nothing is clipped at the default window size, and no permission
prompt appeared. The same screen was launched again from the post-merge build and
inspected again, with the same result. That is the only state this machine can show
(see below), so the degradation is what was inspected.

**The registry walk, run for real.** A throwaway probe using the same IOKit calls
as `IOKitSerialDriver.descriptions()`:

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

`bInterfaceClass` and the ancestor search for `USB Product Name` both work on real
hardware — including naming the keyboard (`RanTemper`) — so the only unexercised
part is the class-2/10 case itself, because no device here has a CDC interface.

## Manual hardware verification: NOT PERFORMED

Criterion 4 is open, and it could not be discharged on this machine. **This is a
firmware configuration gap, not a defect in Tempered** — nothing in the serial
transport was observed to fail, because no port ever existed to test it with.

**The keyboard is attached over USB right now and exposes no serial port at all:**

    ioreg -p IOUSB
      RanTemper@02100000  <class IOUSBHostDevice>  idVendor 0x1D50  idProduct 0x615E
    ls /dev/cu.*
      cu.Bluetooth-Incoming-Port  cu.debug-console  cu.LGRN7EB  cu.wlan-debug
      (no /dev/cu.usbmodem*, no /dev/tty.usb*)

**Decisive: the device has one interface and it is HID.**

    IOUSBHostInterface@0    bInterfaceClass = 3 (HID)   bInterfaceSubClass = 0

There is no class-2 CDC interface, so the host creates no tty and there is nothing
for any client to open. The host is not the problem: `com.apple.driver.usb.cdc` and
`com.apple.driver.usb.cdc.acm` are both loaded, and the probe above reads the USB
tree correctly.

**The firmware does not build the USB Studio endpoint.** In the firmware checkout
(`temper-case-and-config`, read-only): nothing in any `.conf`/`.defconfig` enables
CDC/ACM, `config ZMK_STUDIO default y` is set in
`boards/shields/temper/Kconfig.defconfig`, and `temper_right.conf` sets
`CONFIG_ZMK_USB=n` for the peripheral half. So the USB side is a HID keyboard with
no Studio transport.

### What a human must do to discharge criterion 4

1. Flash a Temper build with the USB Studio endpoint enabled (CDC-ACM console +
   `CONFIG_ZMK_USB=y` on the half that is plugged in), so the device enumerates a
   CDC interface alongside HID.
2. Plug it into this Mac with a USB **data** cable; `ls /dev/cu.usbmodem*` should
   show one node, and `ioreg -p IOUSB` should show a second interface with
   `bInterfaceClass = 2`/`10`.
3. Build and launch Tempered (`./scripts/build.sh`), open the connect screen and
   confirm the serial section lists the port **by product name** (the USB product
   string) within ~2 s, next to the BLE section.
4. Press **Connect** and confirm the shell opens with the device name from
   `core.get_device_info`, the lock indicator, and Combos/Behaviours enabled on a
   Temper (or "Not confirmed" while locked, settling after `&studio_unlock`).
5. Pull the cable mid-session: the connect screen must return with the
   "The cable to … was disconnected, or the port went away. … Tempered will not
   reconnect on its own …" sentence and an enabled **Reconnect**, no hang, and no
   reconnect without a click. Plug it back in and press Reconnect once.
6. Record the result here, as ticket 17's round 2 did.

### What was and was not proven without it

- **Proven by test:** the port list and naming rule from registry facts, the whole
  handshake/lock/probe flow over the transport seam, the unplug path, the reconnect
  offer and its policy, the busy/absent-port copy, and the raw-mode attributes.
- **Proven against a real USB device, but not a real port:** the IOKit property
  names and the ancestor walk (`bInterfaceClass`, `USB Product Name`, driver
  classes) — see the probe output above.
- **Not proven anywhere:** the CDC-ACM branch of the filter against a device that
  actually has a CDC interface, and any bytes over a real `/dev/cu.usbmodem…`.
  That is exactly what criterion 4's script above would settle.
