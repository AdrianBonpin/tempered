# 05: Temper firmware — battery config flip

**What to build:** The Temper's host-facing half serves battery again, by config only. In `temper-case-and-config` (the sibling firmware checkout, under that repo's own branch → PR → squash-merge flow and its build-verified rules): on the central half's conf — the BLE Battery Service on, split battery-level fetching on, and the per-half battery proxy on. The retired "off because macOS reads wake it" rationale is rewritten where the old comment stood, recording the new one: the wake trade-off is accepted because the Temper's hardware battery switch cuts power when the keyboard is not in use. The peripheral half's conf and image are untouched.

**Type:** chore

**Blocked by:** None (can start immediately)

**Seams:** Firmware build verification (that repo's own readback discipline) — catches symbol presence in the built `.config` and unchanged peripheral output; misses on-air behavior, confirmed in person once flashed.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/36
**Tracker state:** ready
**Status:** ready

- [x] The central build's `.config` readback shows the Battery Service, the split battery-level fetching, and the battery level proxy symbols all enabled; the log shows no "undefined symbol" assignment warnings.
- [x] The peripheral build's `.config` shows none of the three symbols and no additional HID interface count — the right-half image is unchanged in content.
- [x] The rewritten conf comments record the accepted wake rationale (hardware battery switch) where the old comment stood, so the firmware repository continues to describe itself truthfully.
- [x] The change lands through the firmware repo's own flow (branch off its `prod`, PR, squash-merge), with both halves flashed from the same build.
- [x] On hardware, macOS shows the keyboard's battery in its Bluetooth UI without any Tempered involvement — the service is back and OS-visible.

## Evidence

Delivered in `temper-case-and-config` (not this repository): branch
`chore/central-battery-service`, PR #52, squash-merged to that repo's `prod` as
`e83f976cf7acd269a96f0b9c3c1b5025e2172931`, branch deleted.

- Central `zephyr/.config` gained exactly four lines over the parent commit
  (`4ad5607`): `CONFIG_BT_BAS=y`,
  `CONFIG_ZMK_SPLIT_BLE_CENTRAL_BATTERY_LEVEL_FETCHING=y`,
  `CONFIG_ZMK_SPLIT_BLE_CENTRAL_BATTERY_LEVEL_PROXY=y`, and the fetch's default
  `…_QUEUE_SIZE=1`. Zero `attempt to assign … undefined symbol` lines in all
  four matrix jobs.
- Peripheral (`temper_right`, both artwork entries) `.config` is identical to the
  parent commit's, and both RIGHT images plus the RESET image are byte-for-byte
  identical (SHA-256), so the peripheral image is unchanged in content. The
  peripheral's pre-existing `CONFIG_BT_BAS=y` base default remains — it is the
  service the Central now fetches from, and it was there before this change.
- The retired wake rationale was rewritten in place in
  `boards/shields/temper/temper_left.conf`.
- Runs: dispatch `46907406460` (readback), PR `46908563684`, post-merge push
  `46909258478` — all success.

**Verified on hardware after flashing the LEFT half from the post-merge run
`46909258478`** (`system_profiler SPBluetoothDataType`, 2026-12-02)::

    RanTemper: Connected
        Battery Level: 100%
        Services: 0x400020 < HID BLE >
        Minor Type: Keyboard

macOS reads the keyboard's battery with no Tempered involvement — the Battery
Service is back and OS-visible, which is the whole point of the flip.

Flagged, not touched (outside this ticket's scope, both in
`temper-case-and-config`): `boards/shields/temper/temper_right.conf:14-16`
("Fetching is not enabled on this base today…") and `scripts/marks/README.md:25`
("…currently off") are now stale sentences; the historical record in
`docs/tickets/temper-firmware-display-and-base/10-shield-configuration-applies.md`
was left as a historical record.
