# 17: Keyboard Test over BLE

**What to build:** The same Keyboard Test, scoped to the session's Bluetooth keyboard. Capture matches the virtual HID node macOS publishes for the keyboard; because that mapping is unverified on hardware, the surface carries its designed fallback — "press a key to confirm this is the keyboard being tested" — and says so whenever it cannot vouch for the device match. No seizing, no global capture; a keyboard paired elsewhere or absent from this Mac reports its honest state.

**Type:** feature

**Blocked by:** 16

**Seams:** Key-test decisions (BLE variant) — the scoping and confirm-by-press fallback states are pure and unit-tested behind the same injectable seam; misses the real peripheral-to-node mapping, confirmed manually on hardware and recorded.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/48
**Tracker state:** done
**Status:** done

- [x] During a BLE session the Keyboard Test runs scoped to the session's keyboard via the system's virtual HID node; glow, inferred layers, and unobservable copy behave exactly as over USB.
- [x] Where the node mapping cannot vouch for the device, the surface shows its confirm-by-press prompt and only treats the keyboard as confirmed after a keypress.
- [x] A keyboard with no HID presence on this Mac (paired elsewhere, absent) reports that honestly rather than showing an empty test.
- [x] The device is never seized; no global capture exists on this path.
- [x] The BLE scoping and fallback states are unit-tested through the shared decision seam.
- [ ] Manual verification on real hardware — including the mapping verdict that closes the spec's open question — is recorded in the run state.

**Left unticked on purpose:** the hardware criterion is the operator's. No Bluetooth keyboard
was tested this run, so the spec's open question 1 (peripheral → virtual HID node mapping
reliability) is still **open** and no verdict is claimed here. The code is written so that
answer cannot make it wrong: every Bluetooth node is confirmed by a press, so a reliable
mapping buys a shorter path, not a different verdict. What hardware would settle is the
accept-set — `Bluetooth` and `BluetoothLowEnergy` are the ones `HIDDeviceDescription.isBluetooth`
recognises, and any other transport string (including none) degrades to the honest
"no Bluetooth HID node" state rather than to a guess.
