# 05: RPC client over a scripted Transport

**What to build:** Tempered can hold a Studio conversation with no hardware: requests correlate by request_id across interleaved unsolicited notifications, lock state tracks the firmware's events, RPC errors map to typed failures, stalled peers time out visibly, and the Capability Probe turns RPC_NOT_FOUND into a distinct "unsupported" result the UI can key off — all proven against scripted byte-stream conversations.

**Type:** feature

**Blocked by:** 04

**Seams:** Transport + RPC client (spec seam 2). Catches request correlation, mid-conversation notifications, unlock gating, error mapping, capability probing. Misses real CoreBluetooth/IOKit behavior, verified manually in the BLE and serial tickets.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/9
**Tracker state:** in_progress
**Status:** in_progress

- [ ] A scripted device-info request/response round-trip correlates correctly by request_id
- [ ] An unsolicited unsaved-changes notification arriving between request and response is pumped without breaking correlation
- [ ] UNLOCK_REQUIRED responses are typed distinctly; lock state reflects the lock query and its change notification
- [ ] Capability probes (combos, custom behaviours) return distinct "unsupported" results on RPC_NOT_FOUND
- [ ] A stalled scripted peer times out into a typed error, never a hang
- [ ] Requests are size-capped conservatively; no frame assumes firmware buffer sizes
