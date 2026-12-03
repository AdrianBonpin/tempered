import SwiftUI

/// The Settings scene's one pane: **Modifier display** and a **Permissions** section.
///
/// v2 adds exactly one *preference* (the spec says so twice), so the pane's one question
/// is still the modifier convention, with three answers — the three conventions
/// `ModifierDisplay` defines. There is no Apply, no OK and no Save: a radio group writes
/// the preference the moment it is clicked, and `TemperedSettings` persists it on the same
/// write.
///
/// The **Permissions** section is not a preference and does not become one: it shows the
/// live state of **both** consents — Input Monitoring and Accessibility — says what each one
/// is used by, and offers the way back into the first-run flow. Nothing in it is stored, and
/// the pane still holds exactly one preference (`testTheSettingsTypeHoldsExactlyOnePreference`).
///
/// It looks like a Mac settings pane on purpose: a window opened by ⌘, from the standard
/// application menu (`TemperedApp` declares the scene, so the platform supplies the item,
/// the shortcut and the window's own chrome — none of which is re-declared here).
///
/// ## Its size
///
/// A 460 pt column sized to its own text read as a dialogue, not a pane: two short sections
/// stacked in a cramped rectangle. The window is now **600 pt wide** — inside the 560–620
/// range a Mac settings window sits in — and states a **minimum** height rather than a fixed
/// one, so the two sections have room to breathe and taller content (a longer permission
/// sentence, a second row's worth) grows the window instead of scrolling inside it. The two
/// sections are drawn as panels on the canvas, which is what makes a wide window with little
/// content read as deliberate rather than empty.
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

    /// The app's one session, for the reopened flow's last step: **Try Demo Mode** starts
    /// the same Synthetic Temper the connect screen's card starts.
    let session: EditorSession

    @Environment(\.temperTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase

    /// The pane's heading, named once: the group's accessibility label, the
    /// detailed caption's subject, and the UI test's anchor.
    static let title = "Modifier display"

    /// The Permissions section's heading.
    static let permissionsTitle = "Permissions"

    /// The pane's width, in points. Comfortable for a Mac settings window without turning
    /// a two-section pane into a form.
    static let width: Double = 600

    /// The height the window opens at, as a floor rather than a fixed size: the content
    /// decides where it grows from here.
    static let minimumHeight: Double = 460

    /// The first-run flow, reopened from this pane. It starts at Welcome and presents
    /// nothing until the section's button asks, so opening Settings is never the same as
    /// starting onboarding.
    @State private var permissions = OnboardingModel.reopened()

    var body: some View {
        @Bindable var permissions = permissions

        VStack(alignment: .leading, spacing: 18) {
            modifierSection

            TemperRule()

            permissionsSection
        }
        .padding(24)
        .frame(width: Self.width, alignment: .leading)
        .frame(minHeight: Self.minimumHeight, alignment: .top)
        .background(theme.color(.canvas))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.pane")
        .accessibilityLabel(Text("Tempered settings"))
        // The live state, read as the pane opens and again when the person comes back
        // from System Settings. Nothing is polled here: Settings is not the flow's
        // permission step, and a one-shot read plus the activation re-check is enough.
        .task {
            permissions.refreshAccess()
            permissions.refreshAccessibility()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                permissions.refreshAccess()
                permissions.refreshAccessibility()
            }
        }
        .sheet(isPresented: $permissions.isPresented, onDismiss: { permissions.dismissed() }) {
            OnboardingFlowView(model: permissions, session: session)
        }
    }

    // MARK: - Modifier display

    /// The one preference, in a panel: the three conventions, the sentence naming the
    /// current one, and one line saying where the choice shows up.
    private var modifierSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading(Self.title)

            VStack(alignment: .leading, spacing: 10) {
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
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .temperPanel()
        }
    }

    // MARK: - Permissions

    /// Status and action, never a setting: the state is read from macOS, and the button
    /// reopens the same flow the first run showed.
    ///
    /// Both consents are here, each with what it powers and what happens without it, because
    /// they gate different things and one is not the other (ADR 0007): Input Monitoring lights
    /// the canvas, Accessibility holds keys back from the app behind it. They share one panel
    /// and one row shape — the sentences stay in the two consent types, so Settings and the
    /// Keyboard Test cannot say one state two things.
    private var permissionsSection: some View {
        let monitoring = permissions.consent
        let accessibility = permissions.accessibilityConsent

        return VStack(alignment: .leading, spacing: 10) {
            sectionHeading(Self.permissionsTitle)
                .accessibilityIdentifier("settings.permissions.header")

            VStack(alignment: .leading, spacing: 14) {
                permissionRow(
                    monitoring,
                    statusIdentifier: "settings.permissions.status",
                    actionIdentifier: "settings.permissions.open",
                    help: "Reopen the first-run setup and its Input Monitoring step"
                )

                TemperRule()

                permissionRow(
                    accessibility,
                    statusIdentifier: "settings.permissions.accessibility.status",
                    actionIdentifier: "settings.permissions.accessibility.open",
                    help: "Reopen the first-run setup and its Accessibility step"
                )
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .temperPanel()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings.permissions")
        }
    }

    /// One permission's row: what it is, what it powers, what happens without it, the live
    /// status and the way back into the flow. Drawn for either consent, so the second
    /// permission is a row rather than a second section that drifts from the first.
    private func permissionRow(
        _ consent: some PermissionConsentCopy,
        statusIdentifier: String,
        actionIdentifier: String,
        help: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(consent.cardTitle)
                        .temperBody()
                        .foregroundStyle(theme.color(.text))

                    Text(consent.powers)
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                statusPill(consent, identifier: statusIdentifier)

                Button("Open Setup") {
                    permissions.present()
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .accessibilityIdentifier(actionIdentifier)
                .help(help)
            }

            Text(consent.withoutIt)
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.permissions.\(consent.cardTitle.lowercased())")
    }

    /// The live state, drawn as a pill and spoken as a value: a colour is never the only
    /// carrier of it.
    private func statusPill(_ consent: some PermissionConsentCopy, identifier: String) -> some View {
        Text(consent.statusLabel)
            .temperMicro()
            .foregroundStyle(consent.isGranted ? theme.color(.onAccent) : theme.color(.textMuted))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background {
                Capsule().fill(consent.isGranted ? theme.color(.accent) : theme.color(.surfaceRaised))
            }
            .overlay {
                Capsule().strokeBorder(
                    consent.isGranted ? theme.color(.accent) : theme.color(.border),
                    lineWidth: TemperBorder.width
                )
            }
            .accessibilityLabel(Text("\(consent.cardTitle) status"))
            .accessibilityValue(Text(consent.statusLabel))
            .accessibilityIdentifier(identifier)
    }

    /// A section's heading: the same weight and size for both, a header for VoiceOver, and
    /// no uppercase styling that would make the two sections look like different kinds of
    /// thing.
    private func sectionHeading(_ text: String) -> some View {
        Text(text)
            .font(theme.font(.interface, size: TemperTypeScale.body, weight: .semibold))
            .foregroundStyle(theme.color(.text))
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview {
    SettingsPane(
        settings: TemperedSettings(store: InMemoryPreferenceStore()),
        session: EditorSession()
    )
    .temperTheme()
}
