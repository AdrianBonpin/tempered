# 04: Reset to Stock Settings reports the truth

**What to build:** Restoring Stock Settings stops misreporting. The reset runs under a dedicated, generous timeout with a live "Restoring…" state; after the reply (or its absence) the client re-reads the keyboard and reports the verdict **from what the keyboard now says**. A reset that happened is never called a failure; a reset that did not happen is never called a success. The stale-report race — confirming Reset while an export is still busy, which today leaves the previous failure on screen over a reset that never ran — is fixed so a reset that never started can never leave a verdict.

**Type:** bug

**Blocked by:** None (can start immediately)

**Seams:** RPC client + Synthetic Device — scripted transports catch slow ack, late ack after timeout, read-back mismatch, and link death after reset, in both error directions; misses real firmware timing, confirmed on hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/35
**Tracker state:** in_progress
**Status:** in_progress

- [ ] A reset whose reply arrives slowly (beyond the old five-second global timeout) is reported as restored, not failed.
- [ ] The verdict is derived from a post-reset read-back of the keyboard's state, not from the ack alone, and the report says which documents were re-read.
- [ ] A reset the keyboard refused is reported as not restored, with the refusal's own words.
- [ ] A link death after a completed reset no longer paints "not restored" over a reset that happened; the reconnect path and the honest verdict coexist.
- [ ] Confirming Reset while another rail operation is busy no longer leaves a stale verdict on screen; the control state makes the race impossible.
- [ ] Scripted-transport tests pin all of the above: slow ack, late ack after timeout, read-back mismatch, link death, and the busy race.
- [ ] The reset confirm still offers Export first; the three-verbs distinction copy is unchanged.
