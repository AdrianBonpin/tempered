import Foundation

/// The curated icon a **Profile** may wear.
///
/// A Profile's icon is *data*, not a view's choice: the stored value is the case's raw
/// name (`"keyboard"`), so a profile saved by one build draws the same glyph in the next,
/// and an icon this build does not know is refused rather than guessed at
/// (`Profile.init(decoding:)`).
///
/// Curated on purpose (spec open question 4): a short, fixed set of native SF Symbols —
/// no custom asset and no free-form image picker — so the row can be drawn at 12 pt
/// beside a title and read at a glance. Tickets 12 and 13 offer this set in the inline
/// manage popover; nothing else in the app invents an icon.
enum ProfileIcon: String, CaseIterable, Identifiable, Codable, Sendable {
    case keyboard
    case command
    case bolt
    case star
    case leaf
    case moon
    case flame
    case heart

    /// What a Profile created without a choice wears. A keyboard is what a profile is of,
    /// and it is the one glyph every profile shares with the app's own Keymap route.
    static let `default` = ProfileIcon.keyboard

    var id: String { rawValue }

    /// The SF Symbol the row draws.
    var symbolName: String {
        switch self {
        case .keyboard: "keyboard"
        case .command: "command"
        case .bolt: "bolt.fill"
        case .star: "star.fill"
        case .leaf: "leaf.fill"
        case .moon: "moon.fill"
        case .flame: "flame.fill"
        case .heart: "heart.fill"
        }
    }

    /// The icon's spoken name — for the row's accessibility label and the picker's
    /// tooltip. Accessibility is part of correctness, not polish.
    var title: String {
        switch self {
        case .keyboard: "Keyboard"
        case .command: "Command"
        case .bolt: "Bolt"
        case .star: "Star"
        case .leaf: "Leaf"
        case .moon: "Moon"
        case .flame: "Flame"
        case .heart: "Heart"
        }
    }
}

/// The curated colour a **Profile** may wear.
///
/// These are gridline's own curated accent presets
/// (`gridline/desktop/src/components/ui/AccentPicker.tsx`, `ACCENT_PRESETS`) — the design
/// language already ships this exact set, so nothing is invented here. `blue` is
/// `#2563EB`, the same value as Tempered's `accent` token, which is why it is the
/// default: a profile saved without a choice is drawn in the app's own colour.
///
/// A value is stored as the case's raw name and as nothing else — no `TemperRGB`, no
/// appearance-resolved token. A profile's colour must read the same in both appearances,
/// and a stored `Color` would drift with the theme.
enum ProfileColor: String, CaseIterable, Identifiable, Codable, Sendable {
    case blue
    case sky
    case cyan
    case green
    case amber
    case red
    case pink
    case fuchsia
    case violet
    case slate

    /// What a Profile created without a choice wears: the app's accent.
    static let `default` = ProfileColor.blue

    var id: String { rawValue }

    /// `0xRRGGBB`, the form the palette is written in.
    var hex: UInt32 {
        switch self {
        case .blue: 0x2563EB
        case .sky: 0x3B82F6
        case .cyan: 0x06B6D4
        case .green: 0x22C55E
        case .amber: 0xF59E0B
        case .red: 0xEF4444
        case .pink: 0xEC4899
        case .fuchsia: 0xD946EF
        case .violet: 0x8B5CF6
        case .slate: 0x64748B
        }
    }

    /// The colour as the palette's own value type, so the swatch is drawn through
    /// `TemperRGB`/`TemperTheme` like every other colour in the app.
    var rgb: TemperRGB { TemperRGB(hex: hex) }

    /// The colour's spoken name, for the row's accessibility label.
    var title: String {
        switch self {
        case .blue: "Blue"
        case .sky: "Sky"
        case .cyan: "Cyan"
        case .green: "Green"
        case .amber: "Amber"
        case .red: "Red"
        case .pink: "Pink"
        case .fuchsia: "Fuchsia"
        case .violet: "Violet"
        case .slate: "Slate"
        }
    }
}
