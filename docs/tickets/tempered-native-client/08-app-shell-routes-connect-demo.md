# 08: App shell: routes, connect screen, Demo Mode, unlock, design tokens

**What to build:** The app is recognizably Tempered: a native window with sidebar routes Keymap / Combos / Behaviours (fork-only routes visibly disabled when capability probes fail), a first-run connect screen offering Demo Mode, a banner-marked demo session against the synthetic Temper, an instruction-rich unlock modal, and gridline's design tokens honoring both appearances — with a native menu bar and shortcuts.

**Type:** feature

**Blocked by:** 07

**Seams:** Synthetic Device (seam 3) + device-model capability degradation (seam 4) for route availability. Catches the demo session end-to-end, capability-driven routes, and the unlock flow. Misses real transports, which arrive in the BLE and serial tickets.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/11
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Launch with nothing connected shows a connect screen offering Demo Mode, with transport sections that later tickets populate
- [ ] Entering Demo Mode runs the editor against the synthetic Temper under an always-visible demo banner
- [ ] While locked, a non-dismissable modal explains the studio_unlock key; the synthetic unlock reopens editing
- [ ] Under the stock persona, Combos and Behaviours routes are visibly disabled with graceful copy; under the Temper persona all three routes are active
- [ ] Design tokens render dark-first and honor light appearance; shape-by-role and the tiny type scale match the design language
- [ ] The app displays the Tempered icon — rendered from the committed icon masters (vector source, Icon Composer project, 1024 raster) — in the Dock, Finder, and About, at every macOS icon size
- [ ] A native menu bar exists with app-standard items and shortcuts (About, Quit, Edit basics)
