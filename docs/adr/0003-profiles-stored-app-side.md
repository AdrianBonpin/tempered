# 0003: Profiles are stored app-side

**Status:** Accepted
**Date:** 2026-12-02

## Context

The v1 spec held that "the app never holds authoritative state — the
keyboard does (NVS) and the user's disk does (exported documents)." That
principle kept v1 honest and simple: nothing in the app could drift out of
sync with the keyboard, because nothing in the app persisted at all.

The v2 objective asks for Profiles: named, icon-and-color-marked layouts,
created from a live session in one click, applied in one click, surviving
restarts, and importable/exportable including offline. None of that survives
in the v1 model — a profile the app cannot store is just an exported file
with extra steps, and "quick switching" becomes re-navigating save panels.
The feature requires the app's first persistent store, which is exactly the
thing the v1 sentence ruled out.

## Decision

Tempered gains a persistent, app-owned store (the user's Application Support
directory): schema-versioned JSON envelopes — title, icon, color, origin
device, created date — around the existing keymap-archive payload, written
atomically. The keyboard's NVS remains the device's only authority:
applying a Profile runs the whole-document validator against the connected
keyboard and then the same RAM-write path Import uses, ending in the Unsaved
Changes flow; nothing lands in NVS without an explicit Save. No Profile is
ever tracked as the active one — a Profile is restorable input, never live
state. The v1 sentence is amended accordingly: *the app holds user data,
never authoritative device state.*

## Consequences

What gets easier: one-click create and apply of layouts; offline import;
profiles that survive restarts; no file choreography for everyday switching.

What gets harder: the app now owns a data format that must stay compatible
across releases — the version-probe discipline the archive already has
becomes load-bearing here too; a corrupted store must refuse with a named
reason, never half-load; and every future migration is deliberate work.

We are committed to: atomic writes, schema versioning from the first byte,
whole-document refusal on any validation issue, and honest empty/failed
store states. Anyone extending the store later inherits those rules.
