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

## Addendum — verified on hardware, and the mapping verdict

Two things were unverified when this ticket merged. Both are now settled on the real Temper.

**The transport spelling.** macOS states the HID node's transport as **"Bluetooth Low Energy"**
(with spaces). `isBluetooth` accepted only `"Bluetooth"` and `"BluetoothLowEnergy"`, so a real
wireless keyboard was never a candidate and the surface told the owner the Mac could not see a
Bluetooth HID keyboard — while `ioreg` showed the node, `PrimaryUsagePage = 1`,
`PrimaryUsage = 6`, `VendorID = 7504`. The rule is now a normalised exact match
(`bluetooth` / `bluetoothlowenergy`), still narrow enough that `"Virtual Bluetooth"` and a missing
transport are not candidates.

**The mapping verdict (spec open question 1).** The virtual HID node macOS publishes for this
keyboard carries **no peripheral identity** — nothing in the node tree names the BLE device, and
product names are ambiguous between two identical keyboards — so the mapping can never *vouch* for
the device on this hardware. The design already assumed exactly that: Bluetooth is always
`.needsConfirmation`, and the surface shows the "press a key to confirm this is the keyboard being
tested" prompt before it observes anything. **Observed on hardware:** the prompt appears, one
keypress confirms the node, and the canvas then lights the keys that are pressed. The fallback is
therefore not a safety net that might be needed — it is the path, and open question 1 closes with
that verdict rather than a promise of a mapping that would work.
