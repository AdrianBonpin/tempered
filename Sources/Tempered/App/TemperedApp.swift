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
/// Paste items and one of them disabled. Two items are this app's own:
/// `CommandGroup(replacing: .appInfo)` points About at the standard panel with
/// Tempered's name, version and bundle icon (`AboutPanel`), which the platform's
/// default About item would not populate the same way, and `SessionCommands` adds
/// the **Disconnect** item under it (ticket 06).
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

    var body: some Scene {
        WindowGroup(AppInfo.displayName) {
            RootView(session: session)
        }

        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(AppInfo.displayName)") {
                    AboutPanel.show()
                }
            }
            SessionCommands(session: session)
        }
    }
}
