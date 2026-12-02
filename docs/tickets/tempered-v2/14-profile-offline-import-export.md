# 14: Profiles — file import and export

**What to build:** Settings files are ordinary documents. Importing a settings file from the **Profiles section of a session** creates a Profile after structural validation — schema version and self-consistency (duplicate layer ids, key counts, self-consistent behaviour references) — refusing whole with named reasons; the copy states plainly that full validation against a keyboard happens at apply time. Exporting a stored Profile writes a file through the standard save panel. Imported and created Profiles land in the same list, and an imported one applies later through the same validated path as any other.

**Amendment (import inside a session).** This ticket's title and first line asked for import "with **no keyboard connected**", so that files became profiles offline. That is not how the app works, and the decision (recorded as [Amendment 1][amendment] in the v2 spec, and named here because this is the ticket that carried the claim) was to amend the claim rather than add an import control to the connect screen: the Import… / Export… controls live in the Profiles sidebar section, which exists only inside a session, and the connect screen is Your Keyboard + Demo. The owner's words: *"it will not make sense to import when there is no keyboard connected."* What the offline mode was asked for survives whole — a file is still validated structurally before anything lands, refusal is still whole, and device validation is still at apply time — so every box below stays ticked for the behaviour it names.

[amendment]: ../../superpowers/specs/2026-12-02-tempered-v2.md#amendments

**Type:** feature

**Blocked by:** 11

**Seams:** Profile store + document — catches the file's structural validation, whole-document refusal, and the export round-trip; misses panel interactions, covered by unit tests of the file-layer outcomes.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/47
**Tracker state:** done
**Status:** done

- [x] Importing a valid settings file from the Profiles section creates a Profile in the list with its metadata filled in — its payload checked structurally first, and nothing written if it does not pass.
- [x] Importing a corrupt or structurally invalid file refuses whole with named reasons and creates nothing; an unsupported schema version is refused with its own words.
- [x] The import surface states that device-level validation happens at apply time, so importing a file never implies more safety than it has.
- [x] Exporting a Profile writes a file whose payload round-trips back into an identical Profile.
- [x] An imported document applies later through the same validated path as any other Profile.
- [x] Unit tests pin the structural validation's refusals and the round-trip.
