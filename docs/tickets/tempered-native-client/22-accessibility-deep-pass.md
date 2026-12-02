# 22: Accessibility deep pass

**What to build:** A VoiceOver user edits without a mouse: the canvas exposes label, value, and actions per keycap with row and layer rotors and stable focus through auto-advance; every route's core flows complete by keyboard and VoiceOver alone; and Keychron's documented failure catalog — mouse-only controls, truncated-only labels, clipped popovers — is audited against and absent.

**Type:** feature

**Blocked by:** 19, 21

**Seams:** Accessibility reachability rides the XCUITest harness (seam 6); the pass itself is manual VoiceOver verification with scripted support. Runs late so its work does not churn against still-moving UI.

**Tracker:** https://github.com/AdrianBonpin/tempered/issues/25
**Tracker state:** in_progress
**Status:** done

- [x] Every keycap exposes its label, current Binding value, and default plus custom actions to VoiceOver
      — `KeymapAccessibility.swift`: `KeycapAccessibility` (label = identity, value = the binding, hint, and the
      actions that are actually offered) and `KeycapAction`. `KeymapCanvasView`'s keycap publishes
      `.accessibilityLabel` / `.accessibilityValue` / `.accessibilityHint` / `.accessibilityActions`, and — the
      part that is easy to miss — the **default action** as well: a custom-actions block replaces a Button's own
      press action on macOS, so `KeycapView` declares `.accessibilityAction { onSelect() }` and a keycap keeps
      `AXPress`. `KeymapAccessibilityTests` pins the label/value split and the action membership; the tree dump
      below shows the four facts as four attributes.
- [x] Row and layer rotors navigate the canvas; focus stays stable through assign and auto-advance
      — `KeymapRotors` (membership, labels and targets, derived from `KeymapRowOrder.rows` — never re-derived);
      `.accessibilityRotor("Rows")` and `.accessibilityRotor("Layers")` on the canvas, with one
      `accessibilityRotorEntry` per row's first key and one per layer chip. The focus decision is written out in
      `KeymapAdvance` and below. `KeymapAccessibilityTests` pins every row entry, the "first key of the row" rule,
      and both halves of the walk announcement.
- [x] All three routes' core flows complete via keyboard navigation and VoiceOver alone
      — the audit below, item (a); the fixes this ticket made are the footer's "Select a key…" copy, the
      canvas-wide "Click the keys…" copy in Combos, and the keycap's missing default action. Every control on every
      route is a `Button`, a `TextField`, a `Toggle` or a `Picker` (Full Keyboard Access focuses all four); the
      gesture on the canvas and the pinch on the zoom are the only pointer-only *shortcuts*, and each has a named
      control beside it.
- [ ] The anti-catalog audit passes: no mouse-only controls, no label whose only overflow strategy is truncation,
      contrast within the design tokens — **two of the three hold; the contrast clause does not.** The catalog audit
      is clean (one disposition per item below) and the 8 of 11 truncation-only labels are fixed, verified in the
      table. The contrast clause **fails as merged**, in the light appearance: the merger recomputed WCAG 2.1
      relative luminance from `TemperTokens.swift` and reproduced every number below — `accentMuted` #60A5FA is
      **2.44:1 on canvas**, 2.54:1 on surface and 2.31:1 on surfaceRaised against the 4.5:1 AA target for the 10–12 pt
      scale, and `textMuted` #71717A is **4.40:1 on surfaceRaised** (marginal fail; 4.63 / 4.83 elsewhere). The dark
      appearance passes every text pair; its selected-keycap ring is `accent` on `surfaceRaised` at **2.88:1**, under
      the 3:1 WCAG asks of a component boundary. The two minimal in-palette token changes are named in the section
      below and are **not applied**, because a palette change is the owner's appearance decision. This box stays
      open pending that decision — it is not an implementation gap.
- [x] XCUITest accessibility assertions cover the canvas element structure
      — `KeymapCanvasUITests.testTheCanvasDrawsTheDeviceLayoutAndItsLayerStrip` (extended in place, no new method):
      all 36 keycaps publish an identity label and a non-empty binding value; the labels of three keys are asserted
      literally; the canvas element's own label names layout and layer; selection is asserted as a **trait** rather
      than as a colour, and cleared through the picker's Done control. Rotors and custom actions have no XCUITest
      surface, so their membership is pinned by unit test.

## The keycap element, attribute by attribute

The old element put everything in the label — `Key 10, A, MT LGUI, Mod Tap` — which meant every assign *renamed* the
element, and the one thing a VoiceOver user navigates by was the one thing a write changed. The binding moved to the
value, and the row moved into the label:

| attribute | what it carries | key 10, base layer |
| --- | --- | --- |
| label | the key's identity, and where it sits in the layout | `Key 10, row 2 of 4` |
| value | the binding the layer holds, as the device spelled it | `A, MT LGUI, Mod Tap` |
| hint | what activating the key does (macOS publishes this as `AXHelp`, so it is also the tooltip) | `Selects this key and opens the Behaviour Picker for it.` |
| actions | the Actions rotor: `Select`, `Assign a behaviour`, `Previous key`, `Next key`, `Clear selection` | four of the five on key 10; `Previous key` only where a predecessor exists |

`KeycapAction.offered(position:isSelected:rowOrder:)` decides membership, so the rotor never advertises a walk that
cannot be taken and only the *selected* key offers to clear the selection. `Assign a behaviour` selects the key and
puts VoiceOver's focus in the Behaviour Picker's search field (`KeymapModel.beginAssign(at:)`): a gesture that opened
a panel somewhere else would leave the user with nothing to do next.

What the accessibility tree of the Demo Mode canvas actually says (dumped with the AX API against a Debug build,
which is the same tree VoiceOver reads — identifier, description = label, value, help = hint, actions):

```
AXButton id="keymap.key.10"  description="Key 10, row 2 of 4"  value="A, MT LGUI, Mod Tap"
         hint="Selects this key and opens the Behaviour Picker for it."
         actions=[AXPress, Clear selection, Next key, Previous key, Assign a behaviour, Select]
AXButton id="keymap.key.9"   description="Key 9, row 1 of 4"   value="P, MT \, Mod Tap"
         actions=[AXPress, Next key, Previous key, Assign a behaviour, Select]   (no Clear selection: not selected)
AXGroup  id="keymap.canvas.layer.0"  description="Keymap canvas, Default Layout, KEY layer"
         AXCustomRotors=[{AXRotorLabel: Layers}, {AXRotorLabel: Rows}]
```

36 keycaps, every one with `AXPress`, a row in its label and a binding in its value.

Re-dumped independently by the merger against the built Debug app (`--ui-test-demo temper`) with the AX API, which is
what makes the first criterion, not merely the first table: `keymap.key.10` is an `AXButton` whose
`AXValue = "A, MT LGUI, Mod Tap"` and `AXHelp = "Selects this key and opens the Behaviour Picker for it."`, and
`perform action "AXPress"` on it **succeeded** — it opened the Behaviour Picker and set `AXSelected = true`. A press
that works is the proof Finding 1 needed: the `.accessibilityActions` block did not eat the Button's default action.
The label (`Key 10, row 2 of 4`) is asserted by `KeymapCanvasUITests`, which reads the same attribute VoiceOver names
an element by; System Events would not coerce SwiftUI's title attribute to text for this dump.
`keymap.canvas.layer.0` reports `AXCustomRotors = [{AXRotorLabel:"Layers"}, {AXRotorLabel:"Rows"}]`, so both rotors are
in the live tree, not only in a struct.

## The walk, and where focus goes

- **While the walk continues**, VoiceOver's focus **stays** in the Behaviour Picker, on the behaviour row the user
  just chose, and the *selection* moves to the next key in row order. That is deliberate: quick-assign is one gesture
  per key, and pulling focus to the canvas after every write would make it two (assign, then walk back into the
  picker). The step is announced instead — `Key 11 selected, row 2 of 4, and the Behaviour Picker is open for it.` —
  and the picker's own header names the key it now edits.
- **At the end of the row order**, the walk stops (it does not wrap), the selection clears and the picker closes. The
  element the user was on has gone, so this is the one place the canvas takes focus back: it is put on **the key that
  was just written**, with `Key 35 written. That was the last key in row order, so the selection is cleared and the
  Behaviour Picker is closing.` recorded as a VoiceOver announcement. Focus therefore never falls on the window.
- **Explicit navigation follows the selection**: the `Previous key` / `Next key` actions move both, because the user
  asked to move.

`KeymapAdvance.focusKeyPosition` is that rule as a value (`nil` = stay, `from` = the key to take focus), and
`KeymapAccessibilityTests` plus `QuickAssignTests.testEachWalkStepIsPublishedForTheCanvasToAnnounce` pin both halves.

## The anti-catalog audit

Keychron's documented failure catalog, each item against this app. A disposition of **absent** means nothing in the app
does this; **fixed** means this ticket changed it; **accepted** means it is here on purpose, with the reason.

| # | Catalog item | Disposition | Evidence / what changed |
| --- | --- | --- | --- |
| (a)1 | A control whose only affordance is a mouse or tap gesture | **fixed** | The keycaps' VoiceOver default action was missing: a custom-actions block replaces the Button's press action, so `AXCustomActions` were published and `AXPress` was not — a screen reader heard "button" and pressing it did nothing. `KeycapView` now declares `.accessibilityAction { onSelect() }`, and the tree shows `actions=[AXPress, Clear selection, Next key, Previous key, Assign a behaviour, Select]` on the selected key. |
| (a)2 | …the canvas's click-to-clear-selection | **absent** (pointer shortcut) | `.onTapGesture { onSelect(nil) }` clears the selection from the pointer; the keyboard path is the picker's `Done` button (a Tab away, asserted in `KeymapCanvasUITests`) and the VoiceOver path is each keycap's `Clear selection` action. No flow needs the gesture. |
| (a)3 | …the pinch-to-zoom gesture | **absent** (pointer shortcut) | `MagnifyGesture` is one of three ways to zoom: `keymap.zoom.out` / `keymap.zoom.in` / `keymap.zoom.reset` are Buttons beside it. |
| (a)4 | …the transport "?" popovers | **absent** | `TransportHelpButton` is a real `Button` with `accessibilityLabel` ("How USB serial works"), a tooltip, and a popover whose Close button carries `.keyboardShortcut(.cancelAction)` — Esc dismisses it. Asserted by `AppShellUITests.testTheQuestionMarkExplainsEachTransportOnDemand`. |
| (a)5 | …sheets, dialogs and alerts | **absent**, one **accepted** | Layer rename: `.keyboardShortcut(.cancelAction)` on Cancel. Removals, discard and Reset: `.alert` / `.confirmationDialog`, which are Esc-cancellable and Return-defaultable by AppKit. **Accepted:** the lock modal is not dismissable by design (spec: lock-gated editing), so Esc closes nothing there; it has one focusable control in Demo Mode (`lock.unlock.gesture`) and none on hardware, because the way out is a physical key. |
| (a)6 | …the combo position picker | **absent** | `combos.position.N` is 36 plain toggle Buttons (no custom-actions block, so `AXPress` is intact), labelled `Key N`, with `.isSelected` for membership. |
| (b)1 | A label whose only overflow strategy is truncation | **fixed** for 8 of 11 one-line labels | Every `lineLimit(1)` that could hide a sentence now carries the full text a second way: the tooltip (`.help`) for `keymap.selection`, `keymap.selection.phrase`, `picker.phrase`, `combos.row.N.binding`, `unsaved.summary`, `unsaved.detail`, `demo.banner.detail`; the failure sentence in the picker's header now wraps to two lines before it truncates. The three that remain truncate *by design* and carry the whole value on the element's accessibility value: keycap lines (`minimumScaleFactor` 0.4/0.5 + the canvas's zoom), behaviour-row names (label + tooltip), and the layer chips (`minimumScaleFactor` 0.7 + label + tooltip). |
| (b)2 | …the keycap's own two lines | **absent** | Shrink-to-fit (0.4 / 0.5), the canvas's zoom controls, and the binding as the element's value. |
| (c)1 | A popover or sheet clipping its content at the window's minimum size (1160 × 720) | **absent** | The transport help popover is a fixed 360 pt wide with `fixedSize(horizontal: false, vertical: true)`; the rename sheet is 340 pt; the lock modal 460 pt; all inside the 1160 pt minimum. Screenshotted at 1160 × 720 in both appearances. |
| (c)2 | …the Behaviour Picker at the minimum size | **absent** | Fixed 196 pt tall with the behaviour list and the parameter area scrolling inside it; the canvas above keeps its height. |
| (c)3 | …the Combos form and the Behaviours form at the minimum size | **absent** (scroll, not clip) | Both are inside the detail pane's `ScrollView`. The Combos form keeps Save and Cancel in its header so they stay reachable; the Behaviours form puts them at the end of the form, which is reachable by scrolling and by Tab — noted as an inconsistency with the Combos form, not a clipping defect. |
| (c)4 | …the right rail at the minimum size | **absent** | `DocumentRailView` is a `ScrollView`; its content scrolls at 720 pt tall. |
| (c)5 | A control only reachable by hovering | **absent** | `grep -rn "onHover" Sources/` is empty; every tooltip is attached to a control that is also a button or a field. |

## Contrast, in both appearances

WCAG 2.1 relative luminance and ratio, computed from the token table in `TemperTokens.swift`. The tiny type scale is
10 pt (`micro`), 11 pt (`caption`) and 12 pt (`small`), all *normal* text, so the threshold is **4.5:1** (WCAG 1.4.3
AA). The surfaces are the three a text token is ever drawn on.

| appearance | text | on canvas | on surface | on surfaceRaised | verdict |
| --- | --- | --- | --- | --- | --- |
| dark | `text` #FAFAFA | 18.96 | 16.97 | 14.27 | pass |
| dark | `textMuted` #A1A1AA | 7.72 | 6.91 | 5.81 | pass |
| dark | `accentMuted` #60A5FA | 7.78 | 6.97 | 5.86 | pass |
| light | `text` #18181B | 16.97 | 17.72 | 16.12 | pass |
| light | `textMuted` #71717A | 4.63 | 4.83 | **4.40** | **fail on `surfaceRaised`** |
| light | `accentMuted` #60A5FA | **2.44** | **2.54** | **2.31** | **fail on all three** |

Two pairs fail, both in the light appearance, and both are *used*: `accentMuted` is the eyebrow type (`DEMO MODE`,
`SLOTS`, `BINDING`, `BEHAVIOUR PICKER`) and `textMuted` is every explanatory sentence, including the ones on the
`surfaceRaised` demo banner and Unsaved Changes bar. The minimal fix stays inside the palette — no invented colours:

1. light `accentMuted` **#60A5FA → #2563EB**, the palette's own `accent` → 5.17 / 4.95 / 4.70. (The alternative is
   `accentHover` #1D4ED8: 6.70 / 6.42 / 6.10, more headroom, darker than the accent it stands beside.)
2. light `textMuted` **#71717A → #52525B**, the next step of the same zinc ramp gridline draws from → 7.73 / 7.41 /
   7.03.

Both are one line each in `TemperPalette.light`, plus the matching line in `TemperTokensTests` and the table in
`docs/design-tokens.md` — a reviewed decision about the app's appearance, which is why this ticket reports the
numbers and the change rather than making it. Note also, outside the type-only question: in the dark appearance the
selected keycap's ring is `accent` on `surfaceRaised` at **2.88:1**, under the 3:1 WCAG asks of a component boundary;
drawing that ring in `accentMuted` (5.86:1) is the minimal fix if the owner wants it.

## What was touched

- `Sources/Tempered/Keymap/KeymapAccessibility.swift` (new) — `KeycapAccessibility`, `KeycapAction`, `KeymapRotors`,
  `KeymapRotorTarget`, `KeymapAdvance`.
- `Sources/Tempered/Keymap/KeymapModel.swift` — `lastAdvance`, `pickerFocusRequest`, `beginAssign(at:)`.
- `Sources/Tempered/Keymap/BindingLabel.swift`, `KeymapDocument.swift` — `KeycapLabel.spokenBinding`, so the binding
  has a spoken form without the identity in front of it.
- `Sources/Tempered/Picker/KeymapRowOrder.swift` — `position(before:)`, the walk's other direction.
- `Sources/Tempered/UI/KeymapCanvasView.swift` — the per-keycap element, the two rotors, the focus targets, the
  rotor namespace, the walk announcement.
- `Sources/Tempered/UI/BehaviourPickerView.swift` — focus request honouring, the failure line's wrap, tooltips.
- `Sources/Tempered/UI/UnsavedChangesBar.swift`, `DemoBanner.swift`, `CombosView.swift` — truncation fixes and the
  copy that assumed a pointer.
- `Tests/TemperedTests/KeymapAccessibilityTests.swift` (new), `QuickAssignTests.swift` (+2 methods),
  `Tests/TemperedUITests/KeymapCanvasUITests.swift`, `LayerManagementUITests.swift`, `QuickAssignUITests.swift` —
  where the binding moved from `.label` to `.value`, the assertions moved with it.
