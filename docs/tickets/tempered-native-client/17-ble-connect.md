# 17: BLE connect end-to-end through the shell

**What to build:** A real keyboard connects over the air: the connect screen lists BLE keyboards by name with the scan filtered on the Studio service, picking one negotiates the encrypted link, writes respect the negotiated MTU, indications are confirmed one at a time, the handshake and Capability Probes run — and a dropped link surfaces with reconnect offered.

**Type:** feature

**Blocked by:** 05, 08

**Seams:** Scripted handshake tests ride seam 2; real CoreBluetooth is that seam's stated miss — verified manually against real hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/15
**Tracker state:** in_progress
**Status:** in_progress

- [ ] A scanning ZMK keyboard appears by name in the connect screen and connects
- [ ] The handshake completes — device info, lock state, Capability Probes — and routes enable per probe results
- [ ] Writes stay within ATT_MTU−3; responses via indications are confirmed before the next is expected
- [ ] A link drop surfaces as a visible error with reconnect offered; the app never hangs
- [ ] Manual verification against a real Temper (or any Studio-enabled ZMK board) is recorded in the ticket
