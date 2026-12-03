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
    ///
    /// This is **every** route the section owns; which of them a given session draws is
    /// `drawn(under:)` (through `SidebarRoutes` and `RouteAvailability.draws`), because the
    /// Keyboard Test is absent — not disabled — where it is meaningless.
    var routes: [AppRoute] {
        switch self {
        case .session, .profiles: []
        case .editor: AppRoute.allCases
        }
    }

    /// The rows this section draws in a session with this availability.
    ///
    /// The difference between a row that is *disabled* and a row that is not drawn is the
    /// difference between "your keyboard cannot do this" (Combos on stock ZMK — you can
    /// flash the fork) and "there is nothing here to do" (a Keyboard Test in Demo Mode:
    /// there is no HID device to test, and the banner rule forbids pretending there is).
    /// So the Keyboard Test is filtered out rather than greyed out, and nothing else is.
    ///
    /// The filter itself is **not** written here: `RouteAvailability.draws` decides it, and
    /// this reads that one answer (`rows(in:)` reaches the same place through
    /// `SidebarRoutes`).
    func drawn(under availability: RouteAvailability) -> [AppRoute] {
        routes.filter(availability.draws)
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

    /// The prose this section keeps behind the ⓘ in its heading, or `nil` for a section whose
    /// heading is only a heading.
    ///
    /// The owner's layout note: two paragraphs of explanation sat under **Profiles** and ate the
    /// rows' room, so the section's prose moved beside the section's name — verbatim, behind a
    /// button, never into a tooltip. The words are `ProfileSectionCopy`'s own (this type only says
    /// *where* they are drawn), which is what keeps the copy and the surface from drifting apart:
    /// `ProfileSectionCopyTests` reads the strings, `EditorShellTests` reads this value and holds
    /// it to them verbatim, and the lint stage refuses a copy of either drawn back into the list.
    var info: SidebarSectionInfo? {
        switch self {
        case .session, .editor:
            // Session is facts and Editor is four rows with their own badges and tooltips: a
            // paragraph about either would be a paragraph about nothing.
            return nil

        case .profiles:
            return SidebarSectionInfo(
                title: "About Profiles",
                paragraphs: [
                    SidebarSectionInfo.Paragraph(
                        id: "sidebar.profiles.empty.detail",
                        text: ProfileSectionCopy.emptyDetail
                    ),
                    SidebarSectionInfo.Paragraph(
                        id: "sidebar.profiles.import.note",
                        text: ProfileSectionCopy.importNote
                    ),
                ]
            )
        }
    }
}

/// A sidebar section's explanatory prose: the words that used to sit in the list, and what the ⓘ
/// that now holds them is called.
///
/// A value rather than four view parameters, so the section's copy can be read — and held to the
/// copy it moved from — by a test with no window (`EditorShellTests`).
struct SidebarSectionInfo: Equatable, Sendable {
    /// One paragraph of the popover, with the element identifier it carried where it was drawn
    /// before, so a test that asserts the sentence can still find it.
    struct Paragraph: Equatable, Sendable, Identifiable {
        let id: String
        let text: String
    }

    /// The popover's title, and what the ⓘ is announced as the subject of.
    let title: String

    /// The paragraphs, in order, verbatim.
    let paragraphs: [Paragraph]
}

/// What the sidebar draws for one session, and where a selection may land — one value,
/// because the two questions must be answered the same way.
///
/// Two gates decide a row, and they are different gates:
///
/// | gate | question | answer |
/// | --- | --- | --- |
/// | `RouteAvailability` | can this keyboard do it? | a row, disabled, with the reason |
/// | `KeyboardTestOffer` | does it exist in this session? | no row at all |
///
/// Keeping both here rather than in the view is what stops the three ways they can drift:
/// a route drawn but not selectable, a selection that survives into a session that no
/// longer offers it, and a disabled row whose explanation goes unread. `selected(_:)` is
/// the same answer applied to a click, so a stale selection (a route `@State` that outlived
/// a reconnect) lands somewhere legal instead of on a pane that cannot work.
struct SidebarRoutes: Equatable, Sendable {
    /// Both gates, in one value: the probed capabilities and the session's Keyboard Test
    /// offer travel together, because the sidebar has to ask both about every row.
    let availability: RouteAvailability

    /// Whether the route has a row in this session.
    ///
    /// Which routes a session draws is `RouteAvailability.draws` and nothing else: this reads
    /// it here, `EditorSidebarSection.drawn` reads it for the row list, `isEnabled` reads it
    /// for the click, and `RouteDetailView` reads it for the pane — one answer, so they cannot
    /// disagree.
    func draws(_ route: AppRoute) -> Bool {
        availability.draws(route)
    }

    /// The rows one section draws, in order.
    func rows(in section: EditorSidebarSection) -> [AppRoute] {
        section.drawn(under: availability)
    }

    /// Whether the row draws **and** may be opened.
    func isSelectable(_ route: AppRoute) -> Bool {
        draws(route) && availability.isEnabled(route)
    }

    /// Where a requested selection lands: the route itself when it is selectable, and the
    /// Keymap — the one route every keyboard has and every session draws — otherwise.
    func selected(_ requested: AppRoute) -> AppRoute {
        isSelectable(requested) ? requested : .keymap
    }
}
