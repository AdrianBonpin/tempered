# 22: Accessibility deep pass

**What to build:** A VoiceOver user edits without a mouse: the canvas exposes label, value, and actions per keycap with row and layer rotors and stable focus through auto-advance; every route's core flows complete by keyboard and VoiceOver alone; and Keychron's documented failure catalog — mouse-only controls, truncated-only labels, clipped popovers — is audited against and absent.

**Type:** feature

**Blocked by:** 19, 21

**Seams:** Accessibility reachability rides the XCUITest harness (seam 6); the pass itself is manual VoiceOver verification with scripted support. Runs late so its work does not churn against still-moving UI.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/25
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Every keycap exposes its label, current Binding value, and default plus custom actions to VoiceOver
- [ ] Row and layer rotors navigate the canvas; focus stays stable through assign and auto-advance
- [ ] All three routes' core flows complete via keyboard navigation and VoiceOver alone
- [ ] The anti-catalog audit passes: no mouse-only controls, no label whose only overflow strategy is truncation, contrast within the design tokens
- [ ] XCUITest accessibility assertions cover the canvas element structure
