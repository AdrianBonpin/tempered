# Tempered — implementation tickets

**Spec:** `docs/superpowers/specs/2026-12-01-tempered-native-client.md`
**Baseline:** `4e0e6cf877fc997f3b46c27fac7dfbde68a005e1` (spec squash-merged at `beb5fda`)
**Branch:** `prod`
**Spec issue:** https://github.com/AdrianBonpin/tempered/issues/2

## Graph

| Ticket | Blocked by | Delivers |
| --- | --- | --- |
| 01 Repo skeleton: XcodeGen + CI | None | Generate → build → test from a fresh clone; CI green on every PR |
| 02 The repository describes itself | None | README, AGENTS.md, LICENSE + NOTICE, SECURITY.md |
| 03 Protocol messages generate and compile | 01 | Committed codegen over pinned fork protos; byte-stable regeneration |
| 04 Frame codec proven against the recovered grammar | 03 | SOF/ESC/EOF stuffing round-trips golden vectors; corruption degrades cleanly |
| 05 RPC client over a scripted Transport | 04 | Correlation, notification pump, lock gating, probing, timeouts |
| 06 Bundled Temper Physical Layout generator | 03 | Generated bundle data with a staleness check |
| 07 Synthetic Device: upstream surface + personas | 05, 06 | In-process peer with locked and stock personas; full client session |
| 08 App shell: routes, connect screen, Demo Mode, unlock, tokens | 07 | The recognizable app with its icon; banner-marked demo; capability-driven routes |
| 09 Keymap canvas | 08 | Keycaps from the reported Physical Layout; zoom; layer strip |
| 10 Quick-assign: Behaviour Picker, auto-advance, undo | 09 | Fast remapping with metadata-driven pickers and ⌘Z |
| 11 Plain-English behaviour tooltips | 10 | Metadata-derived phrases; HID usages named |
| 12 Layer management within firmware bounds | 10 | Create/remove within reported bounds; Reserved Layer honored |
| 13 Unsaved-changes flow end-to-end | 10 | Notification-driven indicator; save/discard; quit warning |
| 14 Synthetic Device fork surface: Temper persona | 07 | Combos + custom behaviours with faithful gaps; full Temper persona |
| 15 Combos route end-to-end | 10, 14 | Sparse slots, canvas position picking, validated writes |
| 16 Behaviours route end-to-end | 08, 14 | Schema-driven forms; per-kind slots from the total max |
| 17 BLE connect end-to-end | 05, 08 | Real keyboard by name over encrypted link; drops recoverable |
| 18 Temper profile recognition at connect | 06, 10, 17 | Named Temper gets bundled layout + picker defaults |
| 19 USB serial connect end-to-end | 17 | CDC-ACM ports by product name; unplug recoverable |
| 20 Keymap document: export + import | 15, 16 | Versioned diff-stable JSON; validate-then-apply; no partial writes |
| 21 Right rail complete | 13, 20 | Layout selector; Export/Import/Reset; Reset = Restore Stock Settings |
| 22 Accessibility deep pass | 19, 21 | VoiceOver completes real editing flows; anti-catalog audit passes |
| 23 XCUITest suite: five critical flows | 15, 21 | The E2E definition of done on Demo Mode, runnable from CLI |
| 24 Release pipeline | 01, 02 | Two notarized stapled DMGs; Authority asserted; secrets in CI only |

Initial frontier: **01, 02**. Serialization edges with reasons: 19←17 (connect
screen), 12/15←10 (canvas interaction model), 22←19+21 (a11y after UI
stabilizes), 20←15+16 (document reuses their write paths and validation).

Open questions from the spec and their homes: bundle identifier → 24;
hosted XCUITest viability → 23; entitlements → 24. Auto-update and a
second demo device stay out of scope (owner: user, post-v1).
**Spec state:** done
