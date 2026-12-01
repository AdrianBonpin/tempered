# 04: Frame codec proven against the recovered grammar

**What to build:** Bytes become messages and messages become bytes exactly as the firmware does it: SOF/ESC/EOF byte-stuffed frames with no length field and no checksum, reassembled across chunked writes, proven against golden vectors built from the recovered grammar — with corruption surfacing as a clean decode error rather than a hang.

**Type:** feature

**Blocked by:** 03

**Seams:** Frame codec (spec seam 1). Catches stuffing round-trips, escape edge cases, chunked reassembly, hostile-byte robustness. Misses transport policy (MTU chunking decisions, indication confirmation) — later tickets own those.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/7
**Tracker state:** in_progress
**Status:** done

- [x] Golden vectors derived from the documented grammar round-trip byte-exactly through encode/decode
- [x] A frame delivered across multiple chunked writes reassembles correctly
- [x] Bytes equal to SOF/ESC/EOF inside payloads survive escaping, in both directions
- [x] Corrupted or truncated input yields a typed decode error, never a hang or crash
- [x] The codec exposes no transport concerns — bytes in, bytes out
