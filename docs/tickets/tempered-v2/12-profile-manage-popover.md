# 12: Profiles — inline management popover

**What to build:** Profiles are managed where they live. A popover on each Profile row offers rename, re-icon, re-color, duplicate, and delete. Icon choices come from a curated SF Symbols set and colors from the existing design-token palette — never a free-form image or color picker. Deleting is a destructive verb: it confirms and names what it drops (the stored Profile, never anything on the keyboard).

**Type:** feature

**Blocked by:** 11

**Seams:** Profile store + document — catches metadata updates, duplication, and deletion through the store; misses popover interaction, covered by the app-shell UI tests.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/45
**Tracker state:** in_progress
**Status:** in_progress

- [ ] A popover from a Profile row offers rename, icon, color, duplicate, and delete.
- [ ] Icon choices draw from the curated symbol set and colors from the design-token palette only.
- [ ] Deleting asks first, names what it drops, and removes exactly that Profile.
- [ ] Duplicating creates an independent copy with "Copy" in its title; editing the copy never touches the original.
- [ ] All changes persist across relaunch.
- [ ] The popover is keyboard-navigable and labeled for VoiceOver.
