# 01: Keycode catalogue — name every ZMK keycode

**What to build:** Every keycode ZMK defines renders as a real name everywhere a binding is described — keycaps, tooltips, plain-English sentences. The full standard keyboard page (including keypad, F13–F24, locks), ZMK's keyboard-page extensions (`K_PP`, `K_STOP2`, `K_PREVIOUS`, `K_NEXT`, `K_EJECT`, the volume/mute/WWW aliases), the standard consumer-page set, the generic-desktop power keys, and the shifted aliases all carry short and plain spellings. ZMK's modifier-wrapped encoding decodes instead of half-reading; the latent bare-id collision (a bare consumer usage read as a keyboard key) is gone; a genuinely unknown usage reads "Unknown usage" with the raw value in technical micro copy. The catalogue carries grouping and search-alias data as data, ready for the Key Selector.

**Type:** bug

**Blocked by:** None (can start immediately)

**Seams:** Keycode naming + selection — catches every label regression including the original `0x700E8` keycap, modifier-wrapped decode, the collision fix, and completeness against ZMK's published keycode list; misses rendering and glyph shape (asserted at the string level).

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/32
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The Temper's `&kp K_PP` binding renders "Play/Pause" on the keycap, in tooltips, and in sentences — never raw hex.
- [ ] Every keycode on ZMK's published keycode list has a short and a plain spelling, pinned by a completeness test against that list, so a future keycode cannot silently miss the tables.
- [ ] Modifier-wrapped keycodes decode per ZMK's encoding: shift+1 renders "!", not "1".
- [ ] Bare-id lookup is page-aware: a bare consumer usage never reads as a keyboard key (regression test pins the old collision).
- [ ] A genuinely unknown usage renders "Unknown usage" copy with the raw value in technical micro copy — hex is never the primary label.
- [ ] The catalogue exposes grouping and search-alias data (used later by the Key Selector) as data, not comments.
- [ ] Existing label-layer tests extend; none are weakened; the full unit suite stays green.
