import AppKit

/// The app delegate: the one place Tempered is asked whether it may quit, and the
/// one place it answers.
///
/// ## Why this exists at all
///
/// The spec's requirement is that quitting with unsaved changes warns first — "a
/// real interruption, not a printed warning". A SwiftUI app has no `onTerminate`
/// hook that can *hold* the termination, so the interception has to be AppKit's:
/// `applicationShouldTerminate` returns `.terminateLater`, the app shows its
/// warning, and `NSApplication.reply(toApplicationShouldTerminate:)` is called with
/// the answer once the user has chosen. That is the only mechanism on macOS by
/// which an app can refuse to vanish while the user decides.
///
/// The **decision** is not made here. Whether work would be lost is a fact about the
/// session — what the keyboard announced as unsaved — so this asks the session
/// (`EditorSession.requestQuit`) and only translates its answer into AppKit's
/// vocabulary. A delegate that decided for itself would be a second source of truth
/// about the user's work.
///
/// ## The session
///
/// The session lives in `RootView` (`@State`), and the delegate is created by
/// `@NSApplicationDelegateAdaptor` before any view exists. So the root view
/// registers itself here, and a quit asked before that (a launch that is
/// immediately killed) finds no session and simply allows termination — there is
/// nothing to lose yet, and blocking on a question no view can render would be
/// worse than a clean quit.
@MainActor
final class TemperAppDelegate: NSObject, NSApplicationDelegate {
    /// The session a quit question is about — the one on screen.
    ///
    /// Weak: the session belongs to the root view, and a delegate outliving the
    /// view must not keep a dead session alive to answer questions about it.
    static weak var session: EditorSession?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let session = Self.session else { return .terminateNow }

        let mayQuit = session.requestQuit { allowed in
            // `.terminateLater` is what put AppKit in this state; this is the only
            // call that ends it.
            NSApplication.shared.reply(toApplicationShouldTerminate: allowed)
        }
        return mayQuit ? .terminateNow : .terminateLater
    }
}
