# Design tokens

Tempered inherits **gridline's design language** and nothing else from it: the raw
values, never its Tailwind class strings, its WebView, or its Tauri
entitlements. This document is the table the code is written from, with the
gridline source for every value, the font decision, and how the app icon is
produced from the committed masters.

- Values: [`Sources/Tempered/Design/TemperTokens.swift`](../Sources/Tempered/Design/TemperTokens.swift)
  (Foundation only — no window, no colour scheme, no font, so a unit test pins them).
- SwiftUI mapping: [`Sources/Tempered/Design/TemperTheme.swift`](../Sources/Tempered/Design/TemperTheme.swift).
- Pinned by `TemperTokensTests` (which also recomputes and asserts every WCAG
  contrast pair in the table below), `TemperFontResolutionTests` and
  `AppIconTests`.

The source of every colour, radius, type size and motion value below is
`gridline/desktop/src/index.css` (`@theme`, `:root`, `:root.light`,
`@utility glass`) plus the Tailwind 4 defaults its class names resolve to.
gridline's *usage* (`grep -o 'text-…' desktop/src`) is what fixes the type scale:
`text-[10px]`, `text-[11px]`, `text-xs` (12), `text-sm` (14), `text-base` (16) and
`text-lg` (18), and nothing larger.

## Colour

Dark is the app's own set; light is a complete override, exactly as gridline
does it (`:root` then `:root.light`). The accent is one blue in both.

| Token | Dark | Light | gridline source |
| --- | --- | --- | --- |
| `canvas` | `#0A0A0B` | `#FAFAFA` | `--color-canvas` |
| `surface` | `#18181B` | `#FFFFFF` | `--color-surface` |
| `surfaceRaised` | `#27272A` | `#F4F4F5` | `--color-surface-raised` |
| `border` | `#27272A` | `#E4E4E7` | `--color-border` |
| `borderHover` | `#3F3F46` | `#D4D4D8` | `--color-border-hover` |
| `text` | `#FAFAFA` | `#18181B` | `--color-text` |
| `textMuted` | `#A1A1AA` | `#52525B` ⚠ | `--color-text-muted` — **light diverges**, see Contrast |
| `accent` | `#2563EB` | `#2563EB` | `--color-accent` |
| `accentHover` | `#1D4ED8` | `#1D4ED8` | `--color-accent-hover` (accent 88% + black) |
| `accentMuted` | `#60A5FA` | `#2563EB` ⚠ | `--color-accent-muted` (accent 70% + white) — **light diverges**, see Contrast |
| `onAccent` | `#FAFAFA` | `#FAFAFA` | *none* — Tempered's own token, see Contrast |

Resolution: `TemperPalette.forAppearance(.dark | .light)`. The theme is injected
once at the window root from the system `colorScheme` (`.temperTheme()`), and no
view uses `Color.primary`/`.secondary`/adaptive AppKit colours for its own
text — mixing two palettes is how a light appearance ends up half right.

## Contrast

WCAG 2.1 relative luminance and ratio, computed from the token table above (and
recomputed by `TemperTokensTests`, which fails if any pair drops below its
threshold). The tiny type scale is 10 pt (`micro`), 11 pt (`caption`) and 12 pt
(`small`) — **all normal text**, so WCAG 1.4.3 AA asks for **4.5:1**; nothing in
the app is large text. The three surfaces are the three a text token is drawn on.

| appearance | token | on `canvas` | on `surface` | on `surfaceRaised` | |
| --- | --- | --- | --- | --- | --- |
| dark | `text` `#FAFAFA` | 18.96 | 16.97 | 14.27 | pass |
| dark | `textMuted` `#A1A1AA` | 7.72 | 6.91 | 5.81 | pass |
| dark | `accentMuted` `#60A5FA` | 7.78 | 6.97 | 5.86 | pass |
| light | `text` `#18181B` | 16.97 | 17.72 | 16.12 | pass |
| light | `textMuted` `#52525B` | 7.41 | 7.73 | 7.03 | pass |
| light | `accentMuted` `#2563EB` | 4.95 | 5.17 | 4.70 | pass |

Component boundaries, which WCAG 1.4.11 puts at **3:1**:

| pair | ratio | |
| --- | --- | --- |
| dark, selected keycap ring `accentMuted` `#60A5FA` on `surfaceRaised` | 5.86 | pass (was `accent`: **2.88**) |
| light, selected keycap ring `accentMuted` `#2563EB` on `surfaceRaised` | 4.70 | pass, unchanged — light's `accentMuted` is its `accent` |
| both, primary button label `onAccent` `#FAFAFA` on `accent` | 4.95 idle / 6.42 pressed | pass (light was `text` `#18181B`: **3.43** / **2.64**) |

### The two light divergences, and why

**These two light values are not gridline's, on purpose.** gridline's
`:root.light` keeps `--color-text-muted` at `#71717A` and
`--color-accent-muted` at `#60A5FA`. Both are used at 10–12 pt in this app, and
measured against the light surfaces they fail AA:

| token | gridline's light value | canvas | surface | surfaceRaised | AA |
| --- | --- | --- | --- | --- | --- |
| `textMuted` | `#71717A` | 4.63 | 4.83 | **4.40** | 4.5 — fails on the raised banner / Unsaved Changes bar |
| `accentMuted` | `#60A5FA` | **2.44** | **2.54** | **2.31** | 4.5 — fails everywhere; it is the eyebrow type (`DEMO MODE`, `SLOTS`, `BINDING`) |

The replacements stay inside the palette and on the ramps gridline already
draws from:

- `textMuted` **`#71717A` → `#52525B`** — the next step of the same zinc ramp
  (zinc-500 → zinc-600), 7.03:1 at its worst.
- `accentMuted` **`#60A5FA` → `#2563EB`** — the palette's own `accent`, which
  keeps the design language's "one blue, both appearances" and reads 4.70:1 at
  its worst. (`accentHover` `#1D4ED8` would give 6.10:1 but is a second, darker
  blue; the accent is the smaller change.)

The dark appearance is untouched: it passed every pair as inherited.

`onAccent` is the one token gridline has no equivalent for: a primary button's
label is drawn on the **accent fill**, not on a surface, and the surface table
above says nothing about it. In dark the fill already carried `#FAFAFA` text
(4.95:1); in light it carried `#18181B` — 3.43:1 idle, 2.64:1 pressed — which is
the same AA failure in the same appearance. The label is `#FAFAFA` in both, so
**dark does not change** and light goes from near-black to white on blue. It is
marked as Tempered's own rather than presented as a gridline value.

Measured but deliberately not changed, because they are not text pairs and
changing them would change a component's look without a decision:
`border`/`borderHover` as a 1 px boundary are 1.19–1.70:1 (a hairline is used for
*separation*, never as the sole carrier of a state), and the layer strip's
active chip ring is `accent` on `surfaceRaised` — the same 2.88:1 dark pair the
keycap ring had. The chip also carries its state in the fill, the label weight,
`.isSelected` and the accessibility value, so it does not rest on the ring
alone; if selection should read one way across the app, ring the chip in
`accentMuted` too.

## Shape by role

A control's radius follows from what it is, not from a size guess. Values are
Tailwind 4's defaults, which is what gridline's class names resolve to at the
default 16px root.

| Role | Radius | gridline class |
| --- | --- | --- |
| Pill button | `rounded-full` (Capsule) | `rounded-full` |
| Input | 8 pt | `rounded-lg` |
| Panel | 12 pt | `rounded-xl` |
| Glass dialog | 16 pt | `rounded-2xl` |

`@utility glass` is gridline's dialog recipe: 90% `surface` over a 12px backdrop
blur with a 1px border. Tempered renders it with the window server's material
behind a `surface` tint (98% — legibility over a busy canvas wins over
translucency); the radius and the 1px border are the token's.

## Borders

**1 px is the only separation device.** There are no shadows, no elevation
ramps, no gradient dividers: panels, the sidebar, the banner, table rules and
dialogs are separated by a hairline in `border` (`TemperBorder.width == 1`,
`TemperRule`).

## Type scale

| Token | Size | gridline class | Used for |
| --- | --- | --- | --- |
| `micro` | 10 pt | `text-[10px]` | eyebrow labels, badges, the demo banner mark, sidebars' section headers |
| `caption` | 11 pt | `text-[11px]` | dense metadata |
| `small` | 12 pt | `text-xs` | sidebar rows, explanatory copy, button labels |
| `body` | 14 pt | `text-sm` | body text, panel headlines |
| `emphasis` | 16 pt | `text-base` | icons that carry meaning |
| `title` | 18 pt | `text-lg` | screen titles — the largest type in the app |

## Motion

**150 ms, ease-out**, for every state change that animates at all
(`TemperMotion.duration == 0.15`, `TemperMotion.curve()`). gridline reaches for
Tailwind's `transition-colors` (150 ms) and `duration-150`; the spec fixes 150 ms
as the value Tempered inherits.

## Fonts

| Role | Face | Where it is used | If it is not installed |
| --- | --- | --- | --- |
| Interface | **Outfit** | all UI text: labels, body copy, titles | SF Pro (the system UI face) |
| Technical | **Space Mono** | keycap labels, HID usage codes, layer indices — and protocol identifiers such as `keymaps.get_keymap` | SF Mono (the system monospaced face) |

The decision: **do not vendor font binaries; resolve against the machine and say
what happened.**

- Outfit and Space Mono come from gridline through `@fontsource` packages in a
  JavaScript project. Committing their binaries here would add an OFL-licensed
  font blob per weight to a client repository that gains nothing from it, and
  the app already has to work on a Mac that has neither.
- `TemperFontResolution.choice(for:installedFamilies:)` is a pure function of
  the role and `NSFontManager.shared.availableFontFamilies`. Family matching
  ignores case and surrounding whitespace.
- A substitution is **never silent**: `TemperFontCatalog.substitutionNote` names
  each missing face, and the About panel carries that sentence in its credits.
  `TemperFontResolutionTests` pins both the resolution and the note.
- On the machine this ticket was built on, Outfit is installed and Space Mono is
  not — so technical text renders in SF Mono and About says so.

This is a documented choice, and a reversible one: bundling the two TTFs and
adding them to `UIAppFonts`-style registration would change `TemperFontChoice`,
not the call sites.

## App icon

The masters are committed and are the only source of the picture:
`assets/icon/tempered.svg` (vector), `assets/icon/tempered.icon` (Icon Composer
project) and `assets/icon/tempered-1024.png` (1024px raster).

An `AppIcon` asset catalog is a set of raster slots, not a design source, so it
is **generated and committed**: `Sources/Tempered/Resources/Assets.xcassets/AppIcon.appiconset`
comes from `assets/icon/tempered-1024.png` via

```sh
./scripts/icon-codegen.sh           # write the 10 macOS slots
./scripts/icon-codegen.sh --check   # the gate: every slot present, at the right pixel size
```

The halving chain (1024 → 512 → 256 → 128 → 64 → 32 → 16) keeps the small icons'
edges. `--check` asserts presence and dimensions rather than byte equality,
because PNG encoding is not byte-stable across macOS versions; a byte check
would fail on a newer ImageIO and get switched off. It runs in
`scripts/check.sh` and in CI as its own step.

`project.yml` sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`, so `actool`
compiles the catalog into `Contents/Resources/AppIcon.icns` and `Assets.car` and
writes the Info.plist keys (`CFBundleIconName`, `CFBundleIconFile`). The Dock,
the Finder and the About panel all read the bundle's icon, and the connect
screen draws `NSApp.applicationIconImage` — one picture, not three.

Verify a built product:

```sh
/usr/libexec/PlistBuddy -c "Print :CFBundleIconName" \
  "$BUILT_PRODUCTS_DIR/Tempered.app/Contents/Info.plist"
xcrun assetutil --info "$BUILT_PRODUCTS_DIR/Tempered.app/Contents/Resources/Assets.car" \
  | grep -c '"AppIcon"'      # 10 renditions, 16…1024
```

`AppIconTests` asserts the plist wiring, the compiled resources and that About
is handed the same icon, from inside the built app (the unit-test host is
`Tempered.app`).

## What was deliberately not taken from gridline

- Tailwind class strings, utility names and `color-mix` expressions: only the
  resulting values are above.
- Its WebView/Tauri shell, CSP, and WKWebView entitlements: Tempered is native
  SwiftUI/AppKit (spec constraint), and its entitlement set is empty and
  documented in `Signing/Tempered.entitlements`.
- Its fonts as binary assets, per the font decision above.
