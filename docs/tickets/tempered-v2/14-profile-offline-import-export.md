# 14: Profiles — offline file import and export

**What to build:** Settings files work without hardware. With **no keyboard connected**, importing a settings file creates a Profile after offline structural validation — schema version and self-consistency (duplicate layer ids, key counts, self-consistent behaviour references) — refusing whole with named reasons; the copy states plainly that full validation against a keyboard happens at apply time. Exporting a stored Profile writes a file through the standard save panel. Offline and connected import land in the same Profile list.

**Type:** feature

**Blocked by:** 11

**Seams:** Profile store + document — catches the offline structural validation mode, whole-document refusal, and the export round-trip; misses panel interactions, covered by unit tests of the file-layer outcomes.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/47
**Tracker state:** in_progress
**Status:** in_progress

- [ ] With no keyboard connected, importing a valid settings file creates a Profile in the list with its metadata filled in.
- [ ] Importing a corrupt or structurally invalid file refuses whole with named reasons and creates nothing; an unsupported schema version is refused with its own words.
- [ ] The import surface states that device-level validation happens at apply time, so the offline path never implies more safety than it has.
- [ ] Exporting a Profile writes a file whose payload round-trips back into an identical Profile.
- [ ] A document created offline applies later through the same validated path as any other Profile.
- [ ] Unit tests pin the offline validation mode's refusals and the round-trip.
