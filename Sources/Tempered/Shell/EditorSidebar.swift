import Foundation

/// The editor's sidebar, as data: the sections in the one order they appear, and
/// which routes each one lists.
///
/// It is a type rather than a view's row order because the sidebar is where four
/// other surfaces land — Disconnect (ticket 06), battery in Session (15), Profiles
/// (11) and Keyboard Test (16) — and each one needs to say *which section* it
/// belongs to instead of guessing at a view's layout. The v2 spec fixes the order:
/// **Session** (the keyboard in front of you), **Editor** (what you change on it),
/// **Profiles** (what you kept from it). v1 had Session last, under the routes.
enum EditorSidebarSection: String, CaseIterable, Identifiable, Sendable {
    /// What this session is connected to: the device, its kind, its lock, and — over
    /// Bluetooth — its battery (`BatterySessionView`, ticket 15).
    case session

    /// What can be edited: every `AppRoute`. "Routes" is retired from user-facing
    /// copy (GLOSSARY.md) — the section is **Editor**.
    case editor

    /// Stored snapshots of a keyboard's editable state, and the action that takes one.
    /// Ticket 11 gave it rows and its empty state; tickets 12–14 add the manage popover,
    /// apply, and file import/export to the same section.
    case profiles

    var id: String { rawValue }

    /// The section's heading — the one place the sidebar's vocabulary is spelled.
    var title: String {
        switch self {
        case .session: "Session"
        case .editor: "Editor"
        case .profiles: "Profiles"
        }
    }

    /// The routes this section lists, in sidebar order.
    ///
    /// Session is the session's own facts and Profiles is a stored list, so
    /// neither lists routes. The Editor section lists `AppRoute.allCases`, which
    /// is what makes ticket 16's Keyboard Test a route case rather than a fourth
    /// section.
    var routes: [AppRoute] {
        switch self {
        case .session, .profiles: []
        case .editor: AppRoute.allCases
        }
    }

    /// Whether the sidebar draws this section yet.
    ///
    /// A heading over nothing is a promise the app has not kept, so a section is declared
    /// in the order before it is drawn. Ticket 11 was the last one: Profiles now draws its
    /// rows, and — when it has none — an empty state that explains itself and points at
    /// "Save current state as Profile…", so every section has something to say on the
    /// first run.
    var isPopulated: Bool {
        switch self {
        case .session, .editor, .profiles: true
        }
    }
}
