# 15: Battery in the Session section during a BLE session

**What to build:** During a Bluetooth session, the Session section shows the keyboard's battery. On demand, every Battery Service instance on the connected keyboard is read — the keyboard's own level plus any per-half proxy characteristics — sequenced so the Studio channel is never disturbed. Keyboards whose firmware serves no battery read "Battery not reported by this firmware"; a USB-serial session reads "No battery channel over this connection"; a reported 0% is labelled as possibly meaning the other half is not connected. Tempered never opens or wakes a link to check battery — reads happen only inside an existing session.

**Type:** feature

**Blocked by:** 02

**Seams:** Battery decisions — pure logic above CoreBluetooth (the scan-filter pattern): multi-instance enumeration, honest-absence copy, the 0%-ambiguity handling, and the never-connect-to-poll gate are all unit-tested with the radio absent; misses real radio behavior, confirmed manually on hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/42
**Tracker state:** done
**Status:** done

- [x] During a BLE session the Session section shows the keyboard's battery level, read on demand, with the read sequenced so the Studio channel is provably undisturbed.
- [x] Multiple Battery Service instances are enumerated and rendered distinctly (the keyboard's own level and each proxy half), never "first characteristic wins".
- [x] A keyboard serving no battery shows "Battery not reported by this firmware"; a USB-serial session shows "No battery channel over this connection".
- [x] A reported 0% renders as ambiguous with "other half not connected" rather than a bare "0%".
- [x] No code path opens or wakes a connection to poll battery — a state-machine test pins that reads exist only within a live session.
- [ ] On hardware with the flipped Temper firmware (ticket 05), both halves' levels display; on stock firmware, the honest absence shows.
- [x] All battery verdict logic is pure and unit-tested; the radio never appears in tests.

## Addendum — half the hardware criterion, observed

The owner tested this on the real Temper over Bluetooth, with the battery-flipped firmware
from ticket 05, and the Session section drew **both halves**: two rows, "This keyboard 87%"
and "Other half 85%". That is the first half of the unticked criterion above — the proxy
characteristic enumerated as its own row, rather than the first characteristic winning or
the central half standing in for both.

The second half has **not** been tested. No stock-ZMK keyboard has been connected since, so
a firmware that serves no Battery Service and the "Battery not reported by this firmware"
row have not been seen on hardware. The copy and the verdict behind it are pinned by unit
tests; what is missing is the reading off a screen.

So the box stays unticked, and says why: what was observed is one session against one
keyboard on one firmware build, and what is not is the contrast the criterion is made of.
Neither `Status` nor the tracker state changes — a partial observation is not a delivery.
