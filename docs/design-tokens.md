# Design tokens

Tempered inherits **gridline's design language** and nothing else from it: the raw
values, never its Tailwind class strings, its WebView, or its Tauri
entitlements. This document is the table the code is written from, with the
gridline source for every value, the font decision, and how the app icon is
produced from the committed masters.

- Values: [`Sources/Tempered/Design/TemperTokens.swift`](../Sources/Tempered/Design/TemperTokens.swift)
  (Foundation only — no window, no colour scheme, no font, so a unit test pins them).
- SwiftUI mapping: [`Sources/Tempered/Design/TemperTheme.swift`](../Sources/Tempered/Design/TemperTheme.swift).
- Pinned by `TemperTokensTests`, `TemperFontResolutionTests` and `AppIconTests`.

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
| `textMuted` | `#A1A1AA` | `#71717A` | `--color-text-muted` |
| `accent` | `#2563EB` | `#2563EB` | `--color-accent` |
| `accentHover` | `#1D4ED8` | `#1D4ED8` | `--color-accent-hover` (accent 88% + black) |
| `accentMuted` | `#60A5FA` | `#60A5FA` | `--color-accent-muted` (accent 70% + white) |

Resolution: `TemperPalette.forAppearance(.dark | .light)`. The theme is injected
once at the window root from the system `colorScheme` (`.temperTheme()`), and no
view uses `Color.primary`/`.secondary`/adaptive AppKit colours for its own
text — mixing two palettes is how a light appearance ends up half right.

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
