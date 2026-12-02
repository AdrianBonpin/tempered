import SwiftUI

/// The app menu's session verb: **Disconnect** — the same control the editor's
/// toolbar carries, with the same words and the same machinery.
///
/// It is a `Commands` value rather than a view's button because a menu is not inside
/// the window's content: it needs the scene's session, which is why `TemperedApp`
/// owns the session and hands it here (`RootView` still renders it).
///
/// ## Why it is disabled rather than absent
///
/// A menu item that comes and goes is harder to find than one that is greyed out, so
/// the item is always in the menu and enabled only while a session is live. That
/// enabled state is read from the session, and the label with it, so connecting —
/// Demo Mode, BLE or the cable — turns the item on and names it with the session's
/// verb (`EditorSession.disconnectTitle`). A menu built once at launch would stay
/// disabled and quietly untruthful; `DisconnectUITests` asserts both states.
///
/// Nothing is decided here: `requestDisconnect()` ends a clean session at once and
/// raises the same Save / Discard / Cancel confirm when the keyboard holds RAM-only
/// edits (`SessionEnding.swift`). The menu is a way in, not a second path.
struct SessionCommands: Commands {
    let session: EditorSession

    var body: some Commands {
        // In the app menu, under About: ending the session is an app-level act, not a
        // document or view operation, and nothing else in the menu bar is this app's
        // own yet. The divider is what keeps About and the exit from reading as one
        // group.
        CommandGroup(after: .appInfo) {
            Divider()
            Button(session.disconnectTitle) {
                session.requestDisconnect()
            }
            .disabled(!session.isConnected)
        }
    }
}
