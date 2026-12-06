import SwiftUI

/// The app: one native window, a native menu bar, no WebView.
///
/// The window's size lives on the content (`RootView`), not here: AppKit sizes
/// a SwiftUI window to its content's fitting size, so `.defaultSize` would be a
/// hint next to the real answer. The window still resizes like any Mac window —
/// the content states a minimum, not a fixed size.
///
/// The menu bar is mostly the platform's. macOS already gives a SwiftUI app the
/// App menu (with Quit, ⌘Q), the Edit menu (undo/redo ⌘Z/⇧⌘Z, cut/copy/paste
/// ⌘X/⌘C/⌘V, select all ⌘A) and the View menu (toggle sidebar), all bound to
/// the responder chain — re-declaring them by hand is how an app ends up with two
/// Paste items and one of them disabled. Three items are this app's own:
/// `CommandGroup(replacing: .appInfo)` points About at the standard panel with
/// Tempered's name, version and bundle icon (`AboutPanel`), which the platform's
/// default About item would not populate the same way; `SessionCommands` adds
/// the **Disconnect** item under it (ticket 06); and `SupportCommand` adds
/// **Support Tempered…** to the Help menu, which opens the project's Ko-fi page
/// and nothing else — a link, never a purchase, and never an ask.
@main
struct TemperedApp: App {
    /// The AppKit delegate, for the one thing SwiftUI cannot do: hold a quit until
    /// the user has decided what happens to their unsaved changes
    /// (`TemperAppDelegate`). It is inert for every launch that is not asked to
    /// quit.
    @NSApplicationDelegateAdaptor(TemperAppDelegate.self) private var appDelegate

    /// The app's one session, owned by the **scene** rather than by `RootView`.
    ///
    /// It moved up here for the app menu (ticket 06): a `Commands` value is built from
    /// the scene, not from the window's content, and an item that cannot see the session
    /// cannot know whether there is anything to disconnect — nor what to call it. Nothing
    /// else moves with it: `RootView` still renders it, registers it with the delegate
    /// and starts Demo Mode against it exactly as before. The consequence worth naming is
    /// that every window of the `WindowGroup` shares one session, which is the truthful
    /// model for a keyboard link — two windows cannot hold two different keyboards.
    @State private var session = EditorSession()

    /// The app's preferences, held once: the window and the Settings scene both
    /// read this object, which is what makes the pane's choice the labels'.
    ///
    /// Owned by the scene for the same reason the session is — the `Settings` scene
    /// below is not inside the window, so a store held by `RootView` would be a second
    /// copy of one preference and the pane would write to something no keycap reads.
    ///
    /// `forLaunch` picks the store: the bundle's own preferences for an ordinary
    /// launch, a cleared test domain for a UI-test launch (`TemperedSettings`).
    @State private var settings = TemperedSettings.forLaunch()

    /// The first-run flow's state machine, held by the scene for the same reason the
    /// session and the settings are: `RootView` presents it over the connect screen on a
    /// first run, and the Settings scene's Permissions section reopens the same machine.
    ///
    /// `forLaunch` decides whether this launch is a first run, and gives a UI test either
    /// a cleared store (`--ui-test-onboarding`) or a suppressed flow. Inert without its
    /// arguments, so a person's launch reads only their own recorded completion.
    @State private var onboarding = OnboardingModel.forLaunch()

    var body: some Scene {
        WindowGroup(AppInfo.displayName) {
            RootView(session: session, settings: settings, onboarding: onboarding)
        }

        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(AppInfo.displayName)") {
                    AboutPanel.show()
                }
            }
            SessionCommands(session: session)
            SupportCommand()
        }

        // The standard macOS Settings scene: the App menu supplies "Settings…"
        // (⌘,), and this declares what it opens. One pane, one preference —
        // modifier display — because v2 adds exactly one (`SettingsPane`).
        Settings {
            SettingsPane(settings: settings, session: session)
                .temperTheme()
        }
    }
}
