# 05: Temper firmware — battery config flip

**What to build:** The Temper's host-facing half serves battery again, by config only. In `temper-case-and-config` (the sibling firmware checkout, under that repo's own branch → PR → squash-merge flow and its build-verified rules): on the central half's conf — the BLE Battery Service on, split battery-level fetching on, and the per-half battery proxy on. The retired "off because macOS reads wake it" rationale is rewritten where the old comment stood, recording the new one: the wake trade-off is accepted because the Temper's hardware battery switch cuts power when the keyboard is not in use. The peripheral half's conf and image are untouched.

**Type:** chore

**Blocked by:** None (can start immediately)

**Seams:** Firmware build verification (that repo's own readback discipline) — catches symbol presence in the built `.config` and unchanged peripheral output; misses on-air behavior, confirmed in person once flashed.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/36
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The central build's `.config` readback shows the Battery Service, the split battery-level fetching, and the battery level proxy symbols all enabled; the log shows no "undefined symbol" assignment warnings.
- [ ] The peripheral build's `.config` shows none of the three symbols and no additional HID interface count — the right-half image is unchanged in content.
- [ ] The rewritten conf comments record the accepted wake rationale (hardware battery switch) where the old comment stood, so the firmware repository continues to describe itself truthfully.
- [ ] The change lands through the firmware repo's own flow (branch off its `prod`, PR, squash-merge), with both halves flashed from the same build.
- [ ] On hardware, macOS shows the keyboard's battery in its Bluetooth UI without any Tempered involvement — the service is back and OS-visible.
