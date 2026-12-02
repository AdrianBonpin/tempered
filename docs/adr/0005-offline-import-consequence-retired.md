# 0005: The offline-import consequence is retired, not the decision behind it

**Status:** Accepted
**Date:** 2026-12-03

## Context

ADR 0003 accepted the application's first persistent store, and closed with
what that made easier: "one-click create and apply of layouts; offline
import; profiles that survive restarts; no file choreography for everyday
switching". Its Context paraphrased the v2 objective the same way —
"importable/exportable including offline".

Neither sentence describes a surface that ships. The Import… and Export…
controls live in the **Profiles section of a session**, and that section
exists only while a session does, so there is no way to import a settings
file with no keyboard connected. That is deliberate, not a gap: the owner
settled it with *"it will not make sense to import when there is no keyboard
connected"*, and the v2 spec carries the correction as Amendment 1 rather
than as a silent edit.

What ADR 0003 actually decided was never in question, and nothing in the
app contradicts it: Profiles are app-stored, schema-versioned user data, the
keyboard's NVS remains the device's only authority, and no Profile is ever
tracked as the keyboard's live state. Only the surrounding narrative went
stale — one consequence, and one paraphrase in the Context.

## Decision

ADR 0003's decision stands unchanged and is not superseded. Two sentences of
it are retired: the **Consequences** clause that "offline import" gets
easier, and the **Context** paraphrase "importable/exportable including
offline" — because the shipped app has no import path reachable with no
keyboard connected. The file actions live in the session's Profiles section,
and device-level validation against a keyboard happens at apply time.

What the offline mode was asked for survives whole, which is why only the
surface claim is retired: the file format stays independent of a keyboard, an
imported file is validated **structurally** (schema version and
self-consistency) before anything lands, refusal is whole and named, and the
full device-level check runs when the Profile is applied, through the same
validated path as any other Profile.

The governing record is [Amendment 1](../superpowers/specs/2026-12-02-tempered-v2.md#amendments)
in the v2 spec, which carries the same correction for the spec's own text and
the owner's words above; ticket 14 records it where the claim was first
written.

## Consequences

What gets easier: reading the record. ADR 0003 keeps its authority on the
decision that matters, and the one claim in it the app never honoured is named
in a place a reader can find, without an accepted ADR being rewritten under
anyone who already cited it.

What gets harder: the ADR set can no longer be read as a flat description of
the app. 0003 is right on its Decision and stale on one consequence, and the
difference lives here rather than in an edit to 0003 — so a reader who quotes
either sentence has to follow this ADR to know which one still holds. The same
care the spec's Amendments section asks for now applies to the ADRs.

We are committed to: superseding rather than rewriting an accepted ADR, and
saying in the superseding record exactly what changed and what did not. A later
ADR that genuinely reverses ADR 0003 — an app-side import surface with no
session, or a Profile tracked as the keyboard's live state — supersedes it and
must say so; this ADR does not, and it is not the place to record such a
reversal.
