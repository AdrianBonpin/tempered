# 13: Unsaved-changes flow end-to-end

**What to build:** RAM-live edits never surprise: the unsaved-changes indicator is driven by the firmware's unsolicited notification — even one arriving mid-conversation — Save and Discard are visible whenever changes exist, and quitting or disconnecting with changes warns first.

**Type:** feature

**Blocked by:** 10

**Seams:** Transport + RPC client (seam 2, the notification pump) + Synthetic Device (seam 3). Catches notification-driven truthfulness and save/discard semantics. Misses hardware disconnect timing.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/20
**Tracker state:** in_progress
**Status:** done

- [x] An edit flips the indicator via the notification, not local guesswork
- [x] Save persists via save_changes and the indicator clears on the notification
- [x] Discard reloads from NVS and names what it drops in a confirm
- [x] Quitting or disconnecting with unsaved changes raises a warning offering Save/Discard first
- [x] A notification arriving mid-conversation never corrupts in-flight requests (scripted test)
