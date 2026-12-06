import AppKit
import SwiftUI

/// The Help menu's one item of ours: **Support Tempered…**, which opens the project's
/// Ko-fi page in the person's own browser.
///
/// It is a `Commands` value for the same reason `SessionCommands` is — a menu is not
/// inside a window, so a view cannot declare the item — but it differs from that one in
/// what it reads: nothing. The link is the same whether a keyboard is connected or not,
/// so the item is always enabled, and it decides nothing about the session.
///
/// ## Why Help, and why nothing more than a link
///
/// Support is an aside, not a step: it belongs where a Mac app keeps its asides, which is
/// under Help, next to nothing else this app owns. There is no panel, no reminder, no
/// "rate us" nag and no state written when it is used — the item hands
/// `AppInfo.supportURL` to the default browser and the app learns nothing about the
/// answer. The app must never ask (AGENTS.md: no telemetry, no accounts), and a donation
/// page is exactly the kind of thing that becomes an ask if it is allowed to.
struct SupportCommand: Commands {
    var body: some Commands {
        CommandGroup(after: .help) {
            Button("Support \(AppInfo.displayName)…") {
                if let url = AppInfo.supportURL {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }
}
