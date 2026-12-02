# The keymap document

A JSON file holding a keyboard's editable state: its keymap, its combos, its runtime
behaviours, the **name** of the Physical Layout its key positions are numbered against,
and the keyboard's name. Export writes one; Import reads one back.

The code is `Sources/Tempered/Document/`; this page is what a person migrating the format
(or hand-editing a file) needs to know.

## Versioning

| Field | Meaning |
| --- | --- |
| `schema_version` | The format this file was written in. Currently `1`. |

Export always writes the current version. Import reads the version **first**, on its own,
and refuses a version it does not know — whole, naming the version it found. Nothing else
in the file is trusted until the version is: a newer document may hold fields this build
would silently drop on the way back out, and a half-applied document is worse than a
refused one.

A format change therefore means a new `schema_version` and a deliberate migration, not a
tolerant reader.

## Shape

Field order is **lexicographic at every level** (the encoder sorts keys), and arrays keep
the keyboard's own order, because that order is state. That is what makes two exports of
unchanged state byte-identical, and a document diffable.

`"/* … */"` comments are illustrative; the file is plain JSON.

```jsonc
{
  "schema_version": 1,
  "device": { "name": "RanTemper" },
  "physical_layout": { "name": "Default Layout" },

  "layers": [
    {
      "id": 0,             /* the device's layer_id — the identity a write names */
      "name": "KEY",       /* the keyboard's display name for it */
      "bindings": [        /* one per key position, in the Physical Layout's order */
        { "behavior_id": 0, "param1": 20, "param2": 0 },
        …
      ]
    },
    …
  ],

  "combos": [              /* the sparse pool: an absent index is an empty slot */
    {
      "index": 3,
      "key_positions": [0, 1],
      "binding": { "behavior_id": 0, "param1": 41, "param2": 0 },
      "layers": 0,             /* layer mask; 0 means every layer */
      "timeout_ms": 50,
      "require_prior_idle_ms": 0,   /* −1 means disabled */
      "slow_release": false
    }
  ],

  "custom_behaviours": [   /* the claimed runtime-behaviour slots */
    {
      "id": 15,            /* the pool slot's local_id */
      "kind": "hold-tap",
      "display_name": "Home Row",
      "config": [          /* every field the keyboard reported, in descriptor order */
        { "key": "tapping_term_ms", "value": { "int": 175 } },
        { "key": "flavor", "value": { "enum": 1 } },
        { "key": "retro_tap", "value": { "bool": false } },
        { "key": "hold_trigger_key_positions", "value": { "positions": [5, 6] } }
      ]
    }
  ]
}
```

Every config value is a **one-key object** (`int`, `bool`, `enum`, `positions`,
`behavior_ref`, `hid_usage`), because a bare number cannot say whether it is an integer,
an index into the keyboard's option names, or a HID usage.

### Geometry is never embedded

`physical_layout` carries the layout's **name and nothing else**. A Physical Layout is
firmware data; a document that froze one would go stale the day the geometry changed, and
would let a file from another keyboard claim key positions it does not have. Import checks
the name instead: a document written against a different active layout is a document for a
different keyboard.

## What Import validates, and against what

Everything is checked against the **connected** keyboard's own answers, before anything is
written — never against a version, and never against a table of this client's:

- the schema version (above);
- every layer id exists, with the same number of key positions and the same name;
- every behaviour a binding or a combo fires is one the keyboard reports, or one the
  document itself creates;
- combos exist at all when the document has any, each slot is inside the pool, and the
  chord, the two millisecond fields and the layer mask pass `ComboValidation` — the Combos
  route's own rules;
- runtime behaviours exist at all when the document has any, each kind is one the
  keyboard's pool holds, there is a free slot for each new instance, a slot already
  claimed holds the same kind, and each config value fits the schema the keyboard reports
  for that kind.

A document that fails any of them is refused **whole**: the issues name the item, the
number that disagreed and what to do, and no request is made.

## What applying does

The plan is deterministic: runtime behaviours first (so a binding can name one), then
bindings, then combos. Every write is the editor's own call (`set_layer_binding`,
`set_combo`, `add_custom_behavior`, `set_custom_behavior`), so the lock gate, the request
size cap and the device's own validation apply exactly as they do to an edit — and an
import raises **Unsaved Changes** through the keyboard's own announcement.

Items the keyboard already matches are not written. Items the keyboard holds that the
document does not describe are **reported and left alone**: Import writes a document, it
does not wipe a keyboard.

### There is no transaction, so the report is per item

The protocol has none. A document is applied as a series of requests, and a behaviour's
config is several requests of its own (the client's frame budget is 128 bytes). So a
refusal halfway through leaves the keyboard holding the writes that already landed.

The rule is therefore **never silently partial, never claim nothing was applied**:
applying stops at the first refusal, and every item the document describes ends with one
status — written, already matched, refused (with the keyboard's reason and its protocol
code), or not attempted because the pass stopped first. `KeymapArchiveOutcome.headline`
says it in a sentence and `.details` names the items.

Because every write lands in firmware RAM, **Discard Unsaved Changes** is the undo for a
partial import: it reloads each subsystem from NVS, which is the state the keyboard had
before the import began. Import never calls `save_changes`, so nothing an import writes
reaches NVS until the person saves.

## Where the verbs live

The right rail (`Sources/Tempered/UI/DocumentRailView.swift`, `DocumentRailModel`) is the
document's face: the keyboard's Physical Layouts, **Export**, **Import** and **Reset**,
beside the canvas they belong to.

- Export and Import run the native macOS save and open panels
  (`Sources/Tempered/Document/KeymapArchiveFile.swift`). The suggested file name is the
  keyboard's own reported name reduced to something safe — `RanTemper-keymap.json`, or
  `keymap.json` when the keyboard reported no name (or a name that is nothing but
  punctuation). Export reads the keyboard **before** it shows the panel, so a locked
  keyboard says why instead of asking for a file name and then failing.
- Import shows the refusal list whole and names every item it is about; when a document is
  applied it reports `KeymapArchiveOutcome.headline` and `.details` verbatim, so a partial
  application cannot be presented as a clean one.
- The active Physical Layout is switched through the keyboard's own operation
  (`keymap.set_active_physical_layout`) and never by drawing a layout the keyboard did not
  choose. A keyboard reporting one layout — a Temper — says so instead of offering a choice
  that does not exist.

### Reset is not Discard, and not Import

Three verbs in this app can read as "throw my edits away", and only one of them restores
**Stock Settings**:

| Control | RPC | What it does |
| --- | --- | --- |
| **Reset to Stock Settings** (right rail) | `core.reset_settings` | The keyboard's compiled-in configuration: the devicetree keymap, an empty combo pool, the pool's own defaults. Written to NVS. |
| **Discard Unsaved Changes** (the bar, whenever changes exist) | `discard_changes` per subsystem | Reloads what the keyboard has stored in NVS, and touches nothing else. |
| **Import** (right rail) | the editor's own writes | Applies a document over the keyboard's RAM. Never saves. |

Reset's confirmation (`StockSettingsReset`) offers the **Export** first — as a button, in
the sheet, before the destructive one — because the current state is not on disk unless it
was exported, and a reset cannot be undone.
