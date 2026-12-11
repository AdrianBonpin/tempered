# Profiles

A **Profile** is a named, icon- and colour-marked snapshot of one keyboard's full
editable state. It is not a copy of the keyboard's live state and it is not stored
on the keyboard: it is *restorable input*, offered back to a keyboard through the
same validated path as Import
([ADR 0003](adr/0003-profiles-stored-app-side.md)). Nothing in the app tracks
which Profile is "active", because nothing may.

- [What is in one](#what-is-in-one)
- [Where they live](#where-they-live)
- [In the sidebar](#in-the-sidebar)
- [Applying one](#applying-one)
- [Files](#files)

## What is in one

The payload is exactly what an exported document holds — the keymap, its
bindings, its combos, its runtime behaviours — wrapped in a schema-versioned
envelope: title, icon, colour, the origin keyboard's name, a creation date, and a
stable id. Creating one snapshots the connected session, and its payload is the
payload Export would have written.

## Where they live

In the app's own data store, never inside a folder macOS protects:

```
~/Library/Application Support/Tempered/Profiles/profiles.json
```

One schema-versioned JSON container holds the whole list — not one file per
Profile — so a list-shaped change (create, rename, duplicate, delete) is always
one write. Writes are atomic: the store writes a sibling `profiles.json.tmp` and
replaces the live file in one step, so a crash mid-save leaves the *previous*
store whole.

A first run has no file and that is the empty state, not an error. A file this
build cannot read refuses whole, with a named reason, and the app still launches
and says so in the Profiles section.

## In the sidebar

Profiles is the sidebar's third section, under Session and Editor. Rows carry
their icon, colour and title; a popover on a row renames, re-icons, re-colours,
duplicates and deletes.

Icons come from a curated SF Symbols set and colours from the design-token
palette — never a free-form image or colour picker. Deleting asks first and names
what it drops: the stored Profile, never anything on the keyboard. A duplicate is
independent, with "Copy" in its title.

## Applying one

One click validates the whole stored payload against the connected keyboard, then
writes through the same applier Import uses — which means the result is
**Unsaved Changes** in RAM, and only an explicit Save puts it in NVS.

Any mismatch refuses the whole Profile with named reasons and leaves the keyboard
untouched; a Profile made on one keyboard, offered to another, either validates
cleanly or refuses, never partially. Applying over existing Unsaved Changes
confirms first, naming what it overwrites.

An apply is not one undoable step, exactly like Import: `⌘Z` still walks back
binding edits only.

## Files

The two file actions live in the Profiles section, beside "Save current state as
Profile…", so importing needs a session — the connect screen offers your keyboard
and Demo Mode and nothing else. Exporting a Profile writes it through the
standard save panel as JSON — a Profile titled `Travel board` suggests
`Travel-board-profile.json`.

Importing a file is checked against itself first: the schema version, and whether
it is one self-consistent keymap — key counts, duplicate layer ids and dangling
behaviour references included. A file that fails is refused whole with named
reasons, and nothing is written. That structural check is what makes the format
portable, and it is deliberately not the whole story: **full validation against a
keyboard happens at apply time**, which the import surface says plainly.

Import also accepts a bare keymap document — what the right rail's Export writes
— filling the envelope from the facts the file carries. An imported Profile sits
in the same list as one created from a session, and applies later through the same
validated path as any other.

The document format itself is documented in
[the keymap document](keymap-document.md).
