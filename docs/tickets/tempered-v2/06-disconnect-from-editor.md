# 06: Disconnect from the editor

**What to build:** A real way out of the editor. A Disconnect control in the toolbar and the app menu ends the session; with Unsaved Changes it raises the existing confirm (Save and… / Discard and… / Cancel), and on confirmation the app returns to the connect screen. Quitting with unsaved changes keeps its existing warning.

**Type:** feature

**Blocked by:** 02

**Seams:** Editor shell flows — the pending-ending machinery already models this exit; catches the confirm branches and the return to the connect screen. RPC client + Synthetic Device — the scripted session end is already tested; this ticket adds the control and the joined-up flow.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/38
**Tracker state:** in_progress
**Status:** in_progress

- [ ] A Disconnect control is reachable in the toolbar and the app menu during a connected session.
- [ ] With no Unsaved Changes, disconnecting returns to the connect screen immediately; the session tears down cleanly (device name, lock state, capabilities cleared).
- [ ] With Unsaved Changes, the confirm offers Save and Disconnect, Discard and Disconnect, and Cancel; each branch does exactly what it says.
- [ ] The exit-editor XCUITest critical flow (disconnect with unsaved changes) joins the lint-enforced flow map.
- [ ] Quitting the app with unsaved changes still warns first.
