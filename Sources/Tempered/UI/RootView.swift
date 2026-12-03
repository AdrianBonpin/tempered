import SwiftUI

/// The window's root: the design tokens, and one of two places to be.
///
/// Nothing connected — or a start in progress, or a start that failed — is the
/// connect screen. A live session is the editor shell. The switch is the only
/// branch at the top of the app, so "first run shows the connect screen" and
/// "Demo Mode shows the editor" are one comparison, not a scattered flag.
///
/// One thing can skip the first branch: the `--ui-test-demo` launch argument,
/// which asks the app to start Demo Mode on launch so the XCUITest suite does not
/// pay for the connect screen once per test (`UITestLaunch`). It is `nil` for
/// every ordinary launch, so nothing above changes for a person.
///
/// Accessibility identifiers stay on the individual elements: an identifier on a
/// SwiftUI container is inherited by its children and clobbers theirs.
struct RootView: View {
    /// The session, owned by the scene (`TemperedApp`) so the app menu can act on it.
    /// This view renders it and is the one place that registers it with the delegate
    /// and honours the UI-test launch argument.
    let session: EditorSession

    /// The app's preferences. Held by the app (`TemperedApp`) and handed down, so
    /// the Settings scene and this window are one choice rather than two copies:
    /// the read below is observed, which is what re-renders every label when the
    /// pane writes.
    let settings: TemperedSettings

    /// This window's first-run flow. It presents itself only on a launch the store says is
    /// a first run; a UI-test launch suppresses it (`UITestLaunch.suppressesOnboarding`).
    /// Settings builds its own instance of the same state machine when it reopens the flow
    /// from its pane, so only one window ever presents the sheet.
    let onboarding: OnboardingModel
    @State private var route: AppRoute = .keymap

    /// The app's stored Profiles. Created once, at the root, because a Profile outlives a
    /// session: it is the app's data ([ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)),
    /// not the session's state, and a disconnect must not forget the list.
    ///
    /// `ProfileStore.app()` resolves the app's own Application Support folder, or — for a
    /// UI test that asked for one — a directory instead; either way the model starts by
    /// reading it and the section says what it found.
    @State private var profiles = ProfilesModel()

    var body: some View {
        @Bindable var onboarding = onboarding

        RootContent(session: session, route: $route, profiles: profiles)
            .temperTheme()
            // The modifier convention, injected once at the window's root: every
            // surface that names a modifier reads it from here
            // (`EnvironmentValues.modifierDisplay`), so none can hold its own.
            .environment(\.modifierDisplay, settings.modifierDisplay)
            // The first-run flow covers the connect screen from this window, and only
            // from this window: the Settings scene presents the same view from its own
            // pane when the person reopens it there.
            .sheet(isPresented: $onboarding.isPresented, onDismiss: { onboarding.dismissed() }) {
                OnboardingFlowView(model: onboarding, session: session)
            }
            // The UI test affordance, and the only caller of it: `--ui-test-demo
            // <persona-id>` opens Demo Mode on launch (see `UITestLaunch`), which
            // is what lets a test that only cares about the editor skip the
            // connect screen's render, its query and its click.
            //
            // Inert without the argument — `UITestLaunch.demoOption()` is `nil`
            // for every ordinary launch, so the connect screen is the first
            // screen — and not a second connect path: it calls the same
            // `startDemo` the connect screen's button does, handshake and
            // Capability Probe included.
            .task {
                // The quit question is about the session on screen, and this is the
                // view that owns it (`TemperAppDelegate`). Registered before the
                // early return below, so a launch that opens Demo Mode registers it
                // too.
                TemperAppDelegate.session = session
                guard let option = UITestLaunch.demoOption(), !session.isConnected else { return }
                await session.startDemo(option)
            }
    }
}

private struct RootContent: View {
    let session: EditorSession
    @Binding var route: AppRoute
    let profiles: ProfilesModel
    @Environment(\.temperTheme) private var theme

    var body: some View {
        Group {
            if session.isConnected {
                EditorShellView(session: session, route: $route, profiles: profiles)
            } else {
                ConnectView(session: session)
            }
        }
        // The window's size, stated on the content because that is the only
        // place macOS reads it: AppKit sizes a SwiftUI window to its content's
        // fitting size, and `.defaultSize` on the scene is a hint it does not
        // use when the content can say for itself. These are the window's
        // minimums — an editor with a sidebar, a canvas and a banner needs the
        // room — and both screens lay out inside them without clipping.
        //
        // The width accounts for the three columns the editor shell has had since
        // ticket 21: the sidebar's minimum (190), the document rail (272) and a route
        // pane wide enough for the Behaviour editor's 620pt form and its 48pt of
        // padding. It used to be 980 for two columns; a third one inside the same
        // minimum would have squeezed the form until its own Save button fell below
        // the window's bottom edge.
        .frame(minWidth: 1160, minHeight: 720)
        .background(theme.color(.canvas))
        .animation(TemperMotion.curve(), value: session.isConnected)
        .animation(TemperMotion.curve(), value: session.phase)
    }
}

#Preview {
    RootView(
        session: EditorSession(),
        settings: TemperedSettings(store: InMemoryPreferenceStore()),
        onboarding: OnboardingModel(store: InMemoryPreferenceStore())
    )
}
