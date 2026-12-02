# 11: Profiles — store, create, survive relaunch

**What to build:** The app's first persistent store. "Save current state as Profile…" snapshots the connected session into a Profile — a schema-versioned envelope (title, icon, color, origin device name, created date, stable id) around the same payload an export writes — and the sidebar gains its third section, **Profiles**, listing rows with icon, color, and title, plus an honest empty state. Profiles survive relaunch. A corrupted store refuses to load with a named reason; the app still launches and the section explains itself. No Profile is ever treated as the keyboard's live state.

**Type:** feature

**Blocked by:** 02

**Seams:** Profile store + document — catches the store round-trip, atomic writes, the empty and corrupted-store states, and schema stability; misses sidebar wiring, covered by the app-shell UI tests.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/41
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Saving the current state from a session creates a Profile whose payload equals what export would have written, with the envelope's metadata filled in (title defaulted, icon and color defaulted, origin device recorded).
- [ ] The Profiles section renders as the sidebar's third section with rows showing icon, color, and title; with no profiles it explains itself and points at the save action.
- [ ] Quitting and relaunching keeps the list intact.
- [ ] The store writes atomically under the app's own data location (Application Support), never inside a macOS-protected folder; nothing in the app treats a Profile as the keyboard's live state.
- [ ] A corrupted store file refuses to load with a named reason, the app launches anyway, and the section shows its honest failed-store copy.
- [ ] The store round-trip, envelope schema stability, and refusal paths are pinned by unit tests.
