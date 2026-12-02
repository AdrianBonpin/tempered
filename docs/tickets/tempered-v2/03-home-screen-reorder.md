# 03: Home screen — Your Keyboard first, compact Demo card

**What to build:** The connect screen leads with the real transports. "Your Keyboard" (Bluetooth LE + USB serial panels) appears above Demo; Demo shrinks to one compact card — a single line of copy and an Enter Demo Mode button, with the three personas (Temper / Temper freshly booted / Stock ZMK Studio) behind a small picker beside the button.

**Type:** feature

**Blocked by:** None (can start immediately)

**Seams:** Editor shell flows (connect-screen variant) — catches the section order and the compact card's states; misses visual polish, verified by the existing connect-screen UI tests.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/34
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The real-transports section renders above the Demo section on launch.
- [ ] The Demo block is a single compact card: one line of copy, one Enter button, personas chosen from a small picker — no three-row persona list on screen.
- [ ] Entering Demo Mode with each persona still works, including the "you cannot dismiss the banner" behavior.
- [ ] The link-failure banner and reconnect affordance still render above the sections when a session failed.
- [ ] Connect-screen UI tests pass, adapted to the new order and card shape.
