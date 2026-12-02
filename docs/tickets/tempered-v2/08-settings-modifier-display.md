# 08: Settings pane — modifier display (macOS / Windows / Text)

**What to build:** Tempered gains its standard macOS Settings scene (⌘,) with one v2 preference: **modifier display**. Three states — Icons (macOS ligatures ⌘⌥⌃⇧, the default), Icons (Windows ⊞ and friends), and Text (`LGUI`, `LALT`, `LCTRL`, the v1 behavior). The setting drives the label layer, so keycap labels *and* plain-English sentences render the chosen convention ("Hold = ⌘" vs "Hold = Left GUI"); no surface can disagree. Nothing else is added to Settings in v2.

**Type:** feature

**Blocked by:** 01

**Seams:** Keycode naming + selection — catches the three spelling sets and their selection; misses the pane's visual layout. Editor shell flows + the settings-scene XCUITest critical flow — catches the joined-up preference change reaching the canvas.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/39
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The Settings scene opens from the standard menu item (⌘,) with a single pane and one preference.
- [ ] Switching to Icons (macOS) — the default on first run — renders modifier spellings as macOS ligatures on keycaps and inside plain-English sentences.
- [ ] Switching to Icons (Windows) renders the Windows convention (⊞ for GUI, Alt for Alt, and so on) across the same surfaces.
- [ ] Switching to Text restores the literal v1 spellings.
- [ ] The preference persists across relaunches.
- [ ] The settings-scene XCUITest critical flow (switch the setting, see keycap labels change) joins the lint-enforced flow map.
- [ ] No other preference is added to the pane.
