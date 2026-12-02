# 02: Editor shell pass — Session-first sidebar, "Editor" rename, no lock icon, collapsible rail

**What to build:** The editor's chrome settles into its v2 shape. The sidebar reads Session first, then the section renamed from "Routes" to **Editor** (Keymap / Combos / Behaviours); the word "Routes" is retired from all user-facing copy. The redundant top-right lock indicator is removed — lock state remains visible in the Session section, the route header, and the lock modal, so lock-gated editing is never obscured. The right rail collapses behind a visible toggle so the canvas can take the full width.

**Type:** feature

**Blocked by:** None (can start immediately)

**Seams:** Editor shell flows — catches the section order, the renamed copy, lock-state visibility after the icon removal, and the rail-collapse behavior at the logic level; misses joined-up feel, covered by the existing app-shell UI tests.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/33
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The sidebar renders Session above Editor; a demo session shows both sections in that order.
- [ ] No user-facing copy says "Routes" anywhere in the app.
- [ ] The top-right lock indicator is gone; lock state remains visible in the Session section, the route header, and the lock modal while a keyboard is locked — and while unlocked, the editor shows it is unlocked.
- [ ] The right rail collapses and restores behind a visible toggle; the collapse state holds for the session; the canvas reflows to use the freed width.
- [ ] Existing app-shell and right-rail UI tests still pass (adapted where the reorder moves their targets).
