# 16: Behaviours route end-to-end

**What to build:** Runtime behaviours are first-class: create hold-tap and sticky-key behaviours from the fork's own schema, see per-kind slot availability derived from the total max, edit config fields rendered generically, remove cleanly — with sub-bindings displayed read-only.

**Type:** feature

**Blocked by:** 08, 14

**Seams:** Synthetic Device (seam 3) + device-model validation (seam 4). Catches schema-driven form generation, per-kind slot counting, and range validation. Misses hardware.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/14
**Tracker state:** in_progress
**Status:** in_progress

- [ ] Creating a hold-tap renders a form from the reported schema: tapping term, quick tap, prior-idle with its −1 floor, flavor, and the boolean switches
- [ ] Creating a sticky-key renders its schema fields: release-after, quick release, lazy, ignore modifiers
- [ ] Per-kind availability is visible and accurate, derived from the total max — NO_SPACE never surprises
- [ ] Sub-bindings display read-only with an explanatory note
- [ ] Edit and remove round-trip against the synthetic device
- [ ] hold-trigger key positions cap at 32 with a clear refusal beyond
