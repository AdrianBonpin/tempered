import SwiftUI

/// The Settings scene's one pane: **Modifier display**, and nothing else.
///
/// v2 adds exactly one preference (the spec says so twice), so this pane is one
/// question and three answers — the three conventions `ModifierDisplay` defines.
/// There is no Apply, no OK and no Save: a radio group writes the preference the
/// moment it is clicked, and `TemperedSettings` persists it on the same write.
///
/// It looks like a Mac settings pane on purpose: a small window opened by ⌘, from
/// the standard application menu (`TemperedApp` declares the scene, so the platform
/// supplies the item, the shortcut and the window's own chrome — none of which is
/// re-declared here).
///
/// ## Why the choice is a radio group and not a popup
///
/// All three conventions are about to become visible on a canvas behind this
/// window, and a radio group shows what the alternatives *are* while one is
/// chosen. It is also what XCUITest can drive without opening a menu:
/// `SettingsUITests` clicks the rows themselves, which is the same click a person
/// makes.
struct SettingsPane: View {
    let settings: TemperedSettings

    @Environment(\.temperTheme) private var theme

    /// The pane's heading, named once: the group's accessibility label, the
    /// detailed caption's subject, and the UI test's anchor.
    static let title = "Modifier display"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.title)
                .font(theme.font(.interface, size: TemperTypeScale.body, weight: .semibold))
                .foregroundStyle(theme.color(.text))

            // The selection is written straight through to the settings, which
            // persist it and re-render every window: one choice, one place.
            Picker(Self.title, selection: Binding(
                get: { settings.modifierDisplay },
                set: { settings.modifierDisplay = $0 }
            )) {
                ForEach(ModifierDisplay.allCases) { convention in
                    Text(convention.title)
                        .tag(convention)
                        .accessibilityIdentifier("settings.modifierDisplay.\(convention.rawValue)")
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            .accessibilityIdentifier("settings.modifierDisplay")
            .accessibilityLabel(Text(Self.title))

            Text(settings.modifierDisplay.detail)
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("settings.modifierDisplay.detail")

            Text("Modifiers appear this way on keycaps and in the sentences beside them.")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 460, alignment: .leading)
        .background(theme.color(.canvas))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.pane")
        .accessibilityLabel(Text("Tempered settings"))
    }
}

#Preview {
    SettingsPane(settings: TemperedSettings(store: InMemoryPreferenceStore()))
        .temperTheme()
}
