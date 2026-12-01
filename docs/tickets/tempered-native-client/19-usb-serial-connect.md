# 19: USB serial connect end-to-end through the shell

**What to build:** The cable path works too: CDC-ACM ports enumerate by product name, the user picks one, the same handshake, lock, and probe flow runs over the wire — and an unplug surfaces with reconnect offered. Serialized after the BLE ticket because both integrate the connect screen.

**Type:** feature

**Blocked by:** 17

**Seams:** Scripted handshake rides seam 2; real IOKit enumeration is that seam's stated miss — verified manually with a USB-connected keyboard.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/17
**Tracker state:** in_progress
**Status:** in_progress

- [ ] A USB-connected Studio keyboard appears in the serial section by product name and connects
- [ ] The same handshake, lock, and Capability Probe flow completes as over BLE; routes enable identically
- [ ] An unplug surfaces as a visible error with reconnect offered; the app never hangs
- [ ] Manual verification against a real keyboard over USB is recorded in the ticket
