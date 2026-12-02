import Foundation

/// The editor's sidebar, as data: the sections in the one order they appear, and
/// which routes each one lists.
///
/// It is a type rather than a view's row order because the sidebar is where three
/// other surfaces land — battery in Session (15), Profiles (11) and Keyboard Test
/// (16) — and each one needs to say *which section* it belongs to instead of
/// guessing at a view's layout. (Disconnect, ticket 06, is the session's exit and
/// lives in the toolbar and the app menu, so it names no section.) The v2 spec fixes
/// the order: **Session** (the keyboard in front of you), **Editor** (what you change
/// on it), **Profiles** (what you kept from it). v1 had Session last, under the routes.
enum EditorSidebarSection: String, CaseIterable, Identifiable, Sendable {
    /// What this session is connected to: the device, its kind, and its lock.
    /// Ticket 15 adds the battery here.
    case session

    /// What can be edited: every `AppRoute`. "Routes" is retired from user-facing
    /// copy (GLOSSARY.md) — the section is **Editor**.
    case editor

    /// Stored snapshots of a keyboard's editable state. Ticket 11 fills it; until
    /// it does, the section exists in the order without being drawn
    /// (`isPopulated`).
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
    /// A heading over nothing is a promise the app has not kept, so Profiles is
    /// declared in the order — the spec fixes it — and left out of the drawing
    /// until ticket 11 has a row to put under it.
    var isPopulated: Bool {
        switch self {
        case .session, .editor: true
        case .profiles: false
        }
    }
}
