# 04: Reset to Stock Settings reports the truth

**What to build:** Restoring Stock Settings stops misreporting. The reset runs under a dedicated, generous timeout with a live "Restoring…" state; after the reply (or its absence) the client re-reads the keyboard and reports the verdict **from what the keyboard now says**. A reset that happened is never called a failure; a reset that did not happen is never called a success. The stale-report race — confirming Reset while an export is still busy, which today leaves the previous failure on screen over a reset that never ran — is fixed so a reset that never started can never leave a verdict.

**Type:** bug

**Blocked by:** None (can start immediately)

**Seams:** RPC client + Synthetic Device — scripted transports catch slow ack, late ack after timeout, read-back mismatch, and link death after reset, in both error directions; misses real firmware timing, confirmed on hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/35
**Tracker state:** done
**Status:** done

- [x] A reset whose reply arrives slowly (beyond the old five-second global timeout) is reported as restored, not failed.
- [x] The verdict is derived from a post-reset read-back of the keyboard's state, not from the ack alone, and the report says which documents were re-read.
- [x] A reset the keyboard refused is reported as not restored, with the refusal's own words.
- [x] A link death after a completed reset no longer paints "not restored" over a reset that happened; the reconnect path and the honest verdict coexist.
- [x] Confirming Reset while another rail operation is busy no longer leaves a stale verdict on screen; the control state makes the race impossible.
- [x] Scripted-transport tests pin all of the above: slow ack, late ack after timeout, read-back mismatch, link death, and the busy race.
- [x] The reset confirm still offers Export first; the three-verbs distinction copy is unchanged.

## Addendum — the unacknowledged, unreadable reset was called a failure

Corrected after this ticket closed (the tracker issue was reopened for it). The ticket stays
`done` and every box above stays ticked, because every box is delivered; this records one case
their wording did not reach.

**What was wrong.** A failed read-back had two ways in and the boxes named one of them. An
*acknowledged* reset whose read-back then failed became `.acceptedUnread` — unverified, never a
failure, which is what the fourth box asks for. An *unacknowledged* reset whose read-back also
failed fell through the same branch as a refusal and became `.notRestored`, whose one headline
is "Stock Settings were not restored." That is the sentence the spec's user story 44 forbids.
`no_response` is what a slow keyboard produces inside any timeout, and a link that died took the
read-back with it, so neither fact is evidence the reset did not run — and the verdict's own
detail said as much ("there is no evidence the reset happened") while the headline above it
asserted the opposite.

**What it does now.** `StockSettingsResetVerdict` has a third case, `.unsettled(detail:)`, for no
acknowledgement plus no read-back. `DocumentRailReport.stockSettings` renders it as the rail's
`.unverified`, headlined "Tempered could not tell whether <name> restored its Stock Settings."
— never the not-restored headline — with a detail that says there is no evidence either way and
points at re-reading the keyboard to find out. It reports `didChangeKeyboard == true`, so every
route re-reads, because the keyboard may have moved. `.acceptedUnread` keeps its own words, and
only a read-back that *contradicts* the reset is still `.notRestored`, so a reset that did not
happen is still never called a success.

**What pins it.** `ResetVerdictTests.testALinkDeathWithNoAcknowledgementIsNotReportedAsRestored`
asserts the verdict, the rail's colour, the headline, the detail, and the re-read evidence;
`ResetVerdictTests.testAnUnreadableResetIsUnverifiedWhetherOrNotItWasAcknowledged` asserts both
ways into unverified — acknowledged and not — and that neither carries the not-restored
headline; `testOnlyALandedResetChangesTheKeyboard` covers `.unsettled`'s re-read. Putting the old
mapping back turns the first two red.
