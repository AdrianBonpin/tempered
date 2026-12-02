# 15: Battery in the Session section during a BLE session

**What to build:** During a Bluetooth session, the Session section shows the keyboard's battery. On demand, every Battery Service instance on the connected keyboard is read — the keyboard's own level plus any per-half proxy characteristics — sequenced so the Studio channel is never disturbed. Keyboards whose firmware serves no battery read "Battery not reported by this firmware"; a USB-serial session reads "No battery channel over this connection"; a reported 0% is labelled as possibly meaning the other half is not connected. Tempered never opens or wakes a link to check battery — reads happen only inside an existing session.

**Type:** feature

**Blocked by:** 02

**Seams:** Battery decisions — pure logic above CoreBluetooth (the scan-filter pattern): multi-instance enumeration, honest-absence copy, the 0%-ambiguity handling, and the never-connect-to-poll gate are all unit-tested with the radio absent; misses real radio behavior, confirmed manually on hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/42
**Tracker state:** in_progress
**Status:** in_progress

- [ ] During a BLE session the Session section shows the keyboard's battery level, read on demand, with the read sequenced so the Studio channel is provably undisturbed.
- [ ] Multiple Battery Service instances are enumerated and rendered distinctly (the keyboard's own level and each proxy half), never "first characteristic wins".
- [ ] A keyboard serving no battery shows "Battery not reported by this firmware"; a USB-serial session shows "No battery channel over this connection".
- [ ] A reported 0% renders as ambiguous with "other half not connected" rather than a bare "0%".
- [ ] No code path opens or wakes a connection to poll battery — a state-machine test pins that reads exist only within a live session.
- [ ] On hardware with the flipped Temper firmware (ticket 05), both halves' levels display; on stock firmware, the honest absence shows.
- [ ] All battery verdict logic is pure and unit-tested; the radio never appears in tests.
