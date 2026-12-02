import Foundation

/// Tempered's design tokens: gridline's raw values, restated as data.
///
/// Only values transfer. gridline is a Tailwind app, so its class strings
/// (`rounded-xl`, `text-sm`, `bg-surface`) are deliberately *not* imported here;
/// each token below names the raw value it came from, and
/// [docs/design-tokens.md](../../../docs/design-tokens.md) carries the table with
/// the source file for each. Anything this app needs that gridline does not have
/// is marked as such rather than silently invented.
///
/// This file imports nothing: it holds values, so it is testable without a
/// window server, a colour scheme, or a font. The SwiftUI mapping lives in
/// `TemperTheme.swift`.
///
/// ## Why the palette is two structs instead of dynamic colours
///
/// Dark-first means dark is the app's own value set and light is a full
/// override, exactly as gridline does it (`:root` then `:root.light`). Resolving
/// on the reader's side keeps the choice a pure function of the appearance
/// (`TemperPalette.forAppearance(_:)`), which is what lets a unit test pin both
/// appearances to their raw values.
enum TemperColorRole: String, CaseIterable, Sendable {
    /// The window behind everything.
    case canvas

    /// Cards, the sidebar, inputs.
    case surface

    /// Panels and controls sitting on a surface.
    case surfaceRaised

    /// The only separation device in the app: a 1px border.
    case border

    /// A border under the pointer, or a focus ring.
    case borderHover

    /// Primary text.
    case text

    /// Secondary text, captions, explanatory copy.
    case textMuted

    /// The single accent: primary actions, selection, the demo banner's mark.
    case accent

    /// The accent under the pointer.
    case accentHover

    /// The accent as text or iconography, bright enough to be read at the
    /// 10–12 pt scale on the surface it sits on.
    case accentMuted

    /// Text and iconography drawn *on* an `accent` fill — the primary button's
    /// label, and nothing else.
    ///
    /// Not one of gridline's tokens: its set has no accent-foreground value, so
    /// this one is Tempered's own and is marked as such rather than smuggled in.
    /// No new colour is invented — the value is `#FAFAFA`, the palette's own
    /// lightest step, which is what dark already drew its primary label in. See
    /// [docs/design-tokens.md](../../../docs/design-tokens.md#contrast) for the
    /// pair that forced it.
    case onAccent
}

/// One colour token's raw value.
///
/// sRGB components in `0...1`, plus the `#RRGGBB` spelling so a failure message
/// and the documentation speak the same language as gridline's CSS.
struct TemperRGB: Sendable, Equatable {
    let red: Double
    let green: Double
    let blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `0xRRGGBB`, the form the tokens are written in.
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// `#RRGGBB`, for tests and documentation.
    var hex: String {
        let components = [red, green, blue].map { component in
            let byte = Int((component * 255).rounded())
            return String(format: "%02X", byte)
        }
        return "#" + components.joined()
    }
}

/// The full colour token set for one appearance.
struct TemperPalette: Sendable, Equatable {
    let canvas: TemperRGB
    let surface: TemperRGB
    let surfaceRaised: TemperRGB
    let border: TemperRGB
    let borderHover: TemperRGB
    let text: TemperRGB
    let textMuted: TemperRGB
    let accent: TemperRGB
    let accentHover: TemperRGB
    let accentMuted: TemperRGB
    let onAccent: TemperRGB

    /// Look-up by role, so a view can take a role rather than a member name.
    func rgb(_ role: TemperColorRole) -> TemperRGB {
        switch role {
        case .canvas: canvas
        case .surface: surface
        case .surfaceRaised: surfaceRaised
        case .border: border
        case .borderHover: borderHover
        case .text: text
        case .textMuted: textMuted
        case .accent: accent
        case .accentHover: accentHover
        case .accentMuted: accentMuted
        case .onAccent: onAccent
        }
    }

    /// gridline's `:root` tokens — the app's own, dark-first set.
    ///
    /// Source: `gridline/desktop/src/index.css` (`@theme` + `:root`).
    static let dark = TemperPalette(
        canvas: TemperRGB(hex: 0x0A0A0B),
        surface: TemperRGB(hex: 0x18181B),
        surfaceRaised: TemperRGB(hex: 0x27272A),
        border: TemperRGB(hex: 0x27272A),
        borderHover: TemperRGB(hex: 0x3F3F46),
        text: TemperRGB(hex: 0xFAFAFA),
        textMuted: TemperRGB(hex: 0xA1A1AA),
        accent: TemperRGB(hex: 0x2563EB),
        accentHover: TemperRGB(hex: 0x1D4ED8),
        accentMuted: TemperRGB(hex: 0x60A5FA),
        onAccent: TemperRGB(hex: 0xFAFAFA)
    )

    /// gridline's `:root.light` overrides, plus two measured divergences.
    ///
    /// Source: the same file, `:root.light` — except `textMuted` and
    /// `accentMuted`, which are **not** gridline's light values. gridline's light
    /// `text-muted` `#71717A` and `accent-muted` `#60A5FA` are drawn on light
    /// surfaces at 10–12 pt, where they measure 4.40:1 and 2.31:1 against the
    /// 4.5:1 WCAG AA asks of normal text. Both are replaced with the next value
    /// of the ramp they already sit on (`#52525B`, zinc-600; and `#2563EB`, the
    /// palette's own accent), and the reason is written out in
    /// [docs/design-tokens.md](../../../docs/design-tokens.md#contrast). This is a
    /// deliberate divergence, not a transcription of gridline: do not "restore"
    /// the light values without re-measuring.
    static let light = TemperPalette(
        canvas: TemperRGB(hex: 0xFAFAFA),
        surface: TemperRGB(hex: 0xFFFFFF),
        surfaceRaised: TemperRGB(hex: 0xF4F4F5),
        border: TemperRGB(hex: 0xE4E4E7),
        borderHover: TemperRGB(hex: 0xD4D4D8),
        text: TemperRGB(hex: 0x18181B),
        // gridline's light override is #71717A; zinc-600 is the AA step.
        textMuted: TemperRGB(hex: 0x52525B),
        accent: TemperRGB(hex: 0x2563EB),
        accentHover: TemperRGB(hex: 0x1D4ED8),
        // gridline keeps accent-muted at #60A5FA in light; on light surfaces that
        // is 2.31:1. One blue, both appearances: the accent itself reads at 4.70:1.
        accentMuted: TemperRGB(hex: 0x2563EB),
        onAccent: TemperRGB(hex: 0xFAFAFA)
    )

    /// The token set for an appearance. Dark is the default the app is built
    /// for; light is a complete override, never a partial tint.
    static func forAppearance(_ appearance: TemperAppearance) -> TemperPalette {
        switch appearance {
        case .dark: dark
        case .light: light
        }
    }

    /// The role → raw value table, in role order, for documentation and tests.
    var table: [(role: TemperColorRole, value: TemperRGB)] {
        TemperColorRole.allCases.map { ($0, rgb($0)) }
    }
}

/// Which appearance the tokens resolve against.
///
/// A two-case type rather than SwiftUI's `ColorScheme`, so the palette can be
/// tested without importing SwiftUI and so a third case cannot appear by
/// accident. `TemperTheme.swift` maps `ColorScheme` onto it.
enum TemperAppearance: String, CaseIterable, Sendable {
    /// Dark-first: the app's own values.
    case dark

    /// The light override set.
    case light
}

/// Shape by role, not by size guesswork: a control's radius follows from what it
/// is. Values are Tailwind's default radii, which is what gridline's class names
/// resolve to (`rounded-lg` = 8, `rounded-xl` = 12, `rounded-2xl` = 16,
/// `rounded-full` = a pill).
enum TemperShapeRole: String, CaseIterable, Sendable {
    /// `rounded-full` — primary buttons.
    case pillButton

    /// `rounded-lg` — text fields and inputs.
    case input

    /// `rounded-xl` — cards and panels.
    case panel

    /// `rounded-2xl` — the `.glass` dialog (`gridline/desktop/src/index.css`,
    /// `@utility glass`: 90% surface, 12px blur, 1px border).
    case glassDialog

    /// The corner radius in points.
    var radius: Double {
        switch self {
        case .pillButton: TemperRadius.pill
        case .input: TemperRadius.lg
        case .panel: TemperRadius.xl
        case .glassDialog: TemperRadius.xxl
        }
    }
}

/// gridline's radii, as numbers. Tailwind 4 defaults; `lg`/`xl`/`2xl` are the
/// `.75rem`/`1rem` steps at the default 16px root.
enum TemperRadius {
    /// `rounded-none` — the occasional square edge (a banner strip).
    static let none: Double = 0

    /// `rounded-md` (6pt).
    static let md: Double = 6

    /// `rounded-lg` (8pt) — inputs.
    static let lg: Double = 8

    /// `rounded-xl` (12pt) — panels, and the `.glass` utility's radius.
    static let xl: Double = 12

    /// `rounded-2xl` (16pt) — glass dialogs.
    static let xxl: Double = 16

    /// `rounded-full` — pills. A Capsule is used for these so the shape stays
    /// correct at any height; this value is the documented fallback.
    static let pill: Double = 9999
}

/// The type scale: deliberately tiny, and only these steps.
///
/// Tailwind's `text-[10px]`, `text-[11px]`, `text-xs` (12), `text-sm` (14),
/// `text-base` (16) and `text-lg` (18) are the sizes gridline actually uses
/// (`grep -o 'text-…' desktop/src`). Nothing larger appears in its app UI, so
/// nothing larger appears here.
enum TemperTypeScale {
    /// `text-[10px]` — the smallest caption; badges, the demo banner's mark.
    static let micro: Double = 10

    /// `text-[11px]` — dense metadata.
    static let caption: Double = 11

    /// `text-xs` (12pt) — labels, sidebar rows, explanatory copy.
    static let small: Double = 12

    /// `text-sm` (14pt) — body text.
    static let body: Double = 14

    /// `text-base` (16pt).
    static let emphasis: Double = 16

    /// `text-lg` (18pt) — the largest size in the app: screen titles.
    static let title: Double = 18
}

/// Which family a piece of text takes.
///
/// Outfit for the interface; Space Mono reserved for keycap labels, HID usage
/// codes and layer indices — the three places a monospaced face carries meaning
/// rather than style. Both are gridline's fonts; see
/// [docs/design-tokens.md](../../../docs/design-tokens.md) for what Tempered
/// does when they are not installed.
enum TemperFontRole: String, CaseIterable, Sendable {
    /// Interface text: labels, body copy, titles. Outfit.
    case interface

    /// Keycap labels, HID usage codes, layer indices. Space Mono.
    case technical
}

/// What a role resolves to on this machine.
enum TemperFontChoice: String, Sendable, Equatable {
    /// Outfit is installed.
    case outfit

    /// Outfit is not installed: the system UI face (SF Pro) stands in, and the
    /// substitution is reported rather than silent.
    case system

    /// Space Mono is installed.
    case spaceMono

    /// Space Mono is not installed: the system monospaced face (SF Mono) stands
    /// in, and the substitution is reported rather than silent.
    case systemMonospaced
}

/// Resolving a role against the fonts that actually exist.
///
/// A pure function of (role, installed families) so the decision can be pinned
/// by a unit test. `TemperTheme.swift` is the only caller that consults the
/// system, and the app shows the substitution in its About panel's credits,
/// which is what keeps "we render in SF Pro here" from being invisible.
enum TemperFontResolution {
    /// Outfit's family name, as gridline's `@fontsource/outfit` registers it.
    static let outfitFamily = "Outfit"

    /// Space Mono's family name, as `@fontsource/space-mono` registers it.
    static let spaceMonoFamily = "Space Mono"

    /// The choice for `role` given the installed family names.
    ///
    /// Family matching ignores case and surrounding whitespace: font managers
    /// disagree about it (CoreText reports `Outfit`, CSS registers `Outfit`), and
    /// a near-match is the same face.
    static func choice(for role: TemperFontRole, installedFamilies: Set<String>) -> TemperFontChoice {
        let installed = Set(installedFamilies.map(normalized))
        switch role {
        case .interface:
            return installed.contains(normalized(outfitFamily)) ? .outfit : .system
        case .technical:
            return installed.contains(normalized(spaceMonoFamily)) ? .spaceMono : .systemMonospaced
        }
    }

    private static func normalized(_ family: String) -> String {
        family.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// The app's one motion curve: 150 ms, ease-out.
///
/// gridline leans on Tailwind's `transition-colors` (150 ms) and its own
/// `duration-150`; the spec fixes 150 ms as the motion value Tempered inherits.
/// State changes animate on this curve or not at all, so nothing in the app has
/// a house style of its own.
enum TemperMotion {
    /// The duration in seconds, which is what SwiftUI's `Animation` takes.
    static let duration: Double = 0.15

    /// The duration in milliseconds, the form the design language states it in.
    static let milliseconds: Int = 150
}

/// The only separation device in the app.
///
/// gridline uses a 1px border everywhere and shadows nowhere, so panels, the
/// sidebar and dialogs are separated by a hairline rather than by elevation.
enum TemperBorder {
    /// Border width in points. One point, never two, never a gradient.
    static let width: Double = 1
}
