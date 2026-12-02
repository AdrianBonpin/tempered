# 18: v2 docs pass — README + AGENTS

**What to build:** The repository describes the shipped v2 surfaces. The README gains sections for Profiles (what they are, where they live on disk, how export works), the Settings pane, battery (including the Temper firmware prerequisite and the accepted wake rationale, pointing at the firmware repo's own record), the Keyboard Test and its honest limits (usage-level, inferred layers, Input Monitoring consent), the Key Selector, and the corrected keycode naming. AGENTS' critical-flows list matches the full lint-enforced map, plus notes that profiles/settings persistence is app data under Application Support (not a generated artefact) and that Input Monitoring is a consent asked in context, never an entitlement.

**Type:** docs

**Blocked by:** 01, 02, 03, 04, 05, 06, 07, 08, 09, 10, 11, 12, 13, 14, 15, 16, 17

**Seams:** Documentation — catches copy that names real behavior and links that resolve; misses nothing further (it is the description, not the behavior).

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/49
**Tracker state:** in_progress
**Status:** in_progress

- [ ] The README describes every v2 surface listed above, in the glossary's vocabulary, with no retired terms ("Routes", "preset", "offline mode").
- [ ] The battery section names the firmware prerequisite and points at the firmware repo's recorded rationale rather than restating it.
- [ ] AGENTS' critical-flows list matches the lint-enforced flow map exactly (all flows from v2 tickets included).
- [ ] AGENTS records the Application Support app-data note and the Input Monitoring consent rule.
- [ ] Every relative link in the touched documents resolves in the repository.
