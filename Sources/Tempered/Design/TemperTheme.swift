import AppKit
import SwiftUI

/// The SwiftUI side of the design tokens: colours, shapes, type and motion.
///
/// `TemperTokens.swift` holds the values; this file turns them into views. The
/// split exists so the values are testable without a window, and so there is
/// exactly one place where a raw value becomes a `Color` or a `Font`.
///
/// ## Appearance
///
/// The theme is injected once, at the root, from the system `colorScheme`
/// (`TemperThemeModifier`). Dark is the set the app is designed in; light is a
/// complete override. No view reaches for `Color.primary`, `.secondary` or an
/// adaptive system colour for its own text: those are AppKit's palette, not
/// Tempered's, and mixing the two is how a light appearance ends up half right.
struct TemperTheme: Sendable, Equatable {
    let appearance: TemperAppearance
    let palette: TemperPalette
    let fonts: TemperFontCatalog

    init(
        appearance: TemperAppearance,
        palette: TemperPalette? = nil,
        fonts: TemperFontCatalog = TemperFontCatalog(interface: .system, technical: .systemMonospaced)
    ) {
        self.appearance = appearance
        self.palette = palette ?? TemperPalette.forAppearance(appearance)
        self.fonts = fonts
    }

    /// A colour token.
    func color(_ role: TemperColorRole) -> Color {
        palette.rgb(role).color
    }

    /// A type token: role (which family) plus size and weight.
    func font(
        _ role: TemperFontRole,
        size: Double,
        weight: Font.Weight = .regular
    ) -> Font {
        switch fonts.choice(for: role) {
        case .outfit:
            .custom(TemperFontResolution.outfitFamily, size: size).weight(weight)
        case .system:
            .system(size: size, weight: weight, design: .default)
        case .spaceMono:
            .custom(TemperFontResolution.spaceMonoFamily, size: size).weight(weight)
        case .systemMonospaced:
            .system(size: size, weight: weight, design: .monospaced)
        }
    }

    /// A resolved corner radius for a shape role.
    func radius(_ role: TemperShapeRole) -> Double {
        role.radius
    }
}

/// Which family each role resolved to on the machine the app is running on.
struct TemperFontCatalog: Sendable, Equatable {
    let interface: TemperFontChoice
    let technical: TemperFontChoice

    init(interface: TemperFontChoice, technical: TemperFontChoice) {
        self.interface = interface
        self.technical = technical
    }

    func choice(for role: TemperFontRole) -> TemperFontChoice {
        switch role {
        case .interface: interface
        case .technical: technical
        }
    }

    /// Resolves both roles against the family names that are actually installed.
    static func resolved(installedFamilies: Set<String>) -> TemperFontCatalog {
        TemperFontCatalog(
            interface: TemperFontResolution.choice(for: .interface, installedFamilies: installedFamilies),
            technical: TemperFontResolution.choice(for: .technical, installedFamilies: installedFamilies)
        )
    }

    /// The catalog for the running Mac.
    ///
    /// Read once — the font manager's answer does not change while the app is
    /// running — and only ever from the main actor (views), which is where
    /// AppKit requires it.
    @MainActor static let onThisMachine = resolved(
        installedFamilies: Set(NSFontManager.shared.availableFontFamilies)
    )

    /// One honest sentence for the About panel: which of gridline's faces are
    /// in use, and what stands in for the ones that are not.
    var substitutionNote: String? {
        var notes: [String] = []
        if interface != .outfit {
            notes.append("Outfit is not installed; interface text uses the system face (SF Pro).")
        }
        if technical != .spaceMono {
            notes.append("Space Mono is not installed; keycap labels and usage codes use the system monospaced face.")
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }
}

extension TemperRGB {
    /// The token as a SwiftUI colour, at full opacity.
    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    /// The token at a reduced opacity — gridline's `color-mix(…, transparent)`
    /// steps, used for backdrops rather than for text.
    func color(opacity: Double) -> Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

// MARK: - Environment

private struct TemperThemeKey: EnvironmentKey {
    // Dark is the app's own appearance, and the value a preview without a
    // modifier starts from.
    static let defaultValue = TemperTheme(appearance: .dark, fonts: TemperFontCatalog(interface: .system, technical: .systemMonospaced))
}

extension EnvironmentValues {
    /// The current design tokens. Injected by `RootView`; never constructed in a
    /// view body, because the font resolution must not re-run per redraw.
    var temperTheme: TemperTheme {
        get { self[TemperThemeKey.self] }
        set { self[TemperThemeKey.self] = newValue }
    }
}

/// Resolves the palette for the system appearance and injects it. Applied once,
/// at the window's root.
struct TemperThemeModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.environment(
            \.temperTheme,
            TemperTheme(
                appearance: colorScheme == .light ? .light : .dark,
                fonts: TemperFontCatalog.onThisMachine
            )
        )
    }
}

extension View {
    /// Applies Tempered's tokens for the current appearance.
    func temperTheme() -> some View {
        modifier(TemperThemeModifier())
    }
}

// MARK: - Surfaces

/// A panel: `surface`, a 1px border, `rounded-xl`. The app's only elevation.
struct TemperPanelModifier: ViewModifier {
    @Environment(\.temperTheme) private var theme
    var role: TemperShapeRole
    var fill: TemperColorRole

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: theme.radius(role), style: .continuous)
                    .fill(theme.color(fill))
            }
            .overlay {
                RoundedRectangle(cornerRadius: theme.radius(role), style: .continuous)
                    .strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
            }
    }
}

/// A glass dialog: gridline's `.glass` — 90% surface over a 12px backdrop
/// blur, `rounded-2xl`, one 1px border. The blur is the window server's
/// (SwiftUI's material), which is the same recipe without a WebView.
struct TemperGlassModifier: ViewModifier {
    @Environment(\.temperTheme) private var theme
    var role: TemperShapeRole

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius(role), style: .continuous)
        content
            .background {
                shape
                    .fill(theme.color(.surface).opacity(0.98))
                    .background(.regularMaterial, in: shape)
            }
            .overlay {
                shape.strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
            }
    }
}

extension View {
    /// A card or panel.
    func temperPanel(
        _ role: TemperShapeRole = .panel,
        fill: TemperColorRole = .surface
    ) -> some View {
        modifier(TemperPanelModifier(role: role, fill: fill))
    }

    /// A glass dialog.
    func temperGlass(_ role: TemperShapeRole = .glassDialog) -> some View {
        modifier(TemperGlassModifier(role: role))
    }

    /// A hairline rule — the only separator in the app.
    func temperRule(_ axis: Axis = .horizontal) -> some View {
        overlay(alignment: axis == .horizontal ? .bottom : .trailing) {
            TemperRule(axis: axis)
        }
    }
}

/// One 1px border line in the border colour.
struct TemperRule: View {
    @Environment(\.temperTheme) private var theme
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(theme.color(.border))
            .frame(
                width: axis == .vertical ? TemperBorder.width : nil,
                height: axis == .horizontal ? TemperBorder.width : nil
            )
            .accessibilityHidden(true)
    }
}

// MARK: - Buttons

/// The primary action: a pill, the one blue accent, 12pt medium label.
///
/// The label is `onAccent`, not `text`: the pair that matters is the label against
/// the *fill*, and a label in `text` is 4.95:1 in dark but 3.43:1 in light (2.64:1
/// pressed), under the 4.5:1 AA asks of 12 pt type. `#FAFAFA` on the accent is
/// 4.95:1 idle and 6.42:1 pressed, in both appearances — see
/// [docs/design-tokens.md](../../../docs/design-tokens.md#contrast).
struct TemperPrimaryButtonStyle: ButtonStyle {
    @Environment(\.temperTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(theme.font(.interface, size: TemperTypeScale.small, weight: .medium))
            .foregroundStyle(theme.color(.onAccent))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background {
                Capsule().fill(
                    !isEnabled
                        ? theme.color(.surfaceRaised)
                        : (configuration.isPressed ? theme.color(.accentHover) : theme.color(.accent))
                )
            }
            // Disabled is exempt from the contrast minimum (WCAG 1.4.3), and a
            // muted label on `surfaceRaised` is what says "not available".
            .foregroundStyle(isEnabled ? theme.color(.onAccent) : theme.color(.textMuted))
            .animation(TemperMotion.curve(), value: configuration.isPressed)
            .animation(TemperMotion.curve(), value: isEnabled)
    }
}

/// The secondary action: a pill on `surfaceRaised`, separated by its 1px border
/// rather than by a shadow.
struct TemperSecondaryButtonStyle: ButtonStyle {
    @Environment(\.temperTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(theme.font(.interface, size: TemperTypeScale.small, weight: .medium))
            .foregroundStyle(isEnabled ? theme.color(.text) : theme.color(.textMuted))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background {
                Capsule().fill(
                    configuration.isPressed ? theme.color(.surfaceRaised) : theme.color(.surface)
                )
            }
            .overlay {
                Capsule().strokeBorder(
                    configuration.isPressed ? theme.color(.borderHover) : theme.color(.border),
                    lineWidth: TemperBorder.width
                )
            }
            .animation(TemperMotion.curve(), value: configuration.isPressed)
    }
}

/// The motion curve as one constant: 150 ms, ease-out. Nothing animates on a
/// different curve.
extension TemperMotion {
    /// The curve, for `.animation(_:value:)`.
    ///
    /// A function, not a stored constant: `Animation` is not `Sendable`, so a
    /// shared static value would be unsafe under strict concurrency, and building
    /// the curve from the one duration is how the token stays single-sourced.
    static func curve() -> Animation {
        .easeOut(duration: duration)
    }

    /// The onboarding flow's one *introduction* curve: a small spring, for the header tile
    /// settling and the Ready step's seal. The app's state changes stay on `curve()`; this
    /// exists because a flow introducing itself is not a state change, and a spring is what
    /// makes a tile settle rather than snap. Restraint still binds it: one beat, once per
    /// step, and nothing at all when Reduce Motion is on.
    static func settle() -> Animation {
        .spring(response: duration * 2, dampingFraction: 0.72)
    }

    /// The gap between one row's entrance and the next: 40 ms.
    static let stagger: Double = 0.04
}

// MARK: - Type helpers

extension View {
    /// A screen title: 18pt, Outfit, semibold.
    func temperTitle() -> some View {
        modifier(TemperTextModifier(role: .interface, size: TemperTypeScale.title, weight: .semibold, color: .text))
    }

    /// Body copy: 14pt.
    func temperBody() -> some View {
        modifier(TemperTextModifier(role: .interface, size: TemperTypeScale.body, weight: .regular, color: .text))
    }

    /// Secondary copy: 12pt, muted — the explanatory voice.
    func temperCaption() -> some View {
        modifier(TemperTextModifier(role: .interface, size: TemperTypeScale.small, weight: .regular, color: .textMuted))
    }

    /// The smallest caption: 10pt, muted.
    func temperMicro() -> some View {
        modifier(TemperTextModifier(role: .interface, size: TemperTypeScale.micro, weight: .medium, color: .textMuted))
    }

    /// A keycap label, HID usage code or layer index: Space Mono, and the only
    /// place a monospaced face is used.
    func temperTechnical(size: Double = TemperTypeScale.caption, weight: Font.Weight = .regular) -> some View {
        modifier(TemperTextModifier(role: .technical, size: size, weight: weight, color: .text))
    }
}

struct TemperTextModifier: ViewModifier {
    @Environment(\.temperTheme) private var theme
    let role: TemperFontRole
    let size: Double
    let weight: Font.Weight
    let color: TemperColorRole

    func body(content: Content) -> some View {
        content
            .font(theme.font(role, size: size, weight: weight))
            .foregroundStyle(theme.color(color))
    }
}
