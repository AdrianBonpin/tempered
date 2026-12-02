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
/// ⌘X/⌘C/⌘V, select all ⌘A) and the View menu (toggle sidebar), all bound to the
/// responder chain — re-declaring them by hand is how an app ends up with two
/// Paste items and one of them disabled. The one replacement here is About:
/// `CommandGroup(replacing: .appInfo)` points it at the standard panel with
/// Tempered's name, version and bundle icon (`AboutPanel`), which the platform's
/// default About item would not populate the same way.
@main
struct TemperedApp: App {
    /// The AppKit delegate, for the one thing SwiftUI cannot do: hold a quit until
    /// the user has decided what happens to their unsaved changes
    /// (`TemperAppDelegate`). It is inert for every launch that is not asked to
    /// quit.
    @NSApplicationDelegateAdaptor(TemperAppDelegate.self) private var appDelegate

    /// The app's preferences, held once: the window and the Settings scene both
    /// read this object, which is what makes the pane's choice the labels'.
    ///
    /// `forLaunch` picks the store: the bundle's own preferences for an ordinary
    /// launch, a cleared test domain for a UI-test launch (`TemperedSettings`).
    @State private var settings = TemperedSettings.forLaunch()

    var body: some Scene {
        WindowGroup(AppInfo.displayName) {
            RootView(settings: settings)
        }
        
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(AppInfo.displayName)") {
                    AboutPanel.show()
                }
            }
        }

        // The standard macOS Settings scene: the App menu supplies "Settings…"
        // (⌘,), and this declares what it opens. One pane, one preference —
        // modifier display — because v2 adds exactly one (`SettingsPane`).
        Settings {
            SettingsPane(settings: settings)
                .temperTheme()
        }
    }
}
