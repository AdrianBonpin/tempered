import Foundation

/// One Physical Layout as a profile compares it: the name the keyboard gave it and
/// the geometry the canvas would paint.
///
/// Geometry rather than the protobuf message, because geometry is what the canvas
/// draws and what a test can compare: two layouts with the same name and the same
/// keys are the same layout on screen, whatever else the wire carried. Keeping the
/// comparison in these terms is also what lets the profile layer stay
/// Foundation-only (no SwiftProtobuf import, no wire types).
struct PhysicalLayoutShape: Equatable, Sendable {
    /// The layout's `display-name`, as the keyboard reports it.
    let name: String

    /// The layout, in key units, as the canvas paints it.
    let geometry: KeymapGeometry

    /// The shape of a layout the wire described.
    init(name: String, keys: [KeyPhysicalAttributes]) {
        self.name = name
        self.geometry = KeymapGeometry(keys: keys)
    }

    /// The shape of a layout already in the canvas's own terms.
    init(name: String, geometry: KeymapGeometry) {
        self.name = name
        self.geometry = geometry
    }
}

/// Which Physical Layout the canvas draws, and who decided it.
///
/// This is the one geometry decision a device profile makes, so the tie-break is
/// written down here rather than left to whichever call site reads the layouts
/// first.
///
/// **Where the keyboard's own answer and the profile's bundled copy agree, the
/// profile's copy is used.** Equality means the keyboard reported the layout
/// Tempered ships, so both are the same layout on screen; preferring the copy is
/// what makes the drawn geometry a value this app generated from the firmware's
/// devicetree and checks for staleness (`TemperLayout`), rather than bytes that
/// merely arrived over a link. It also settles a case that used to be guessed at:
/// an `active_layout_index` outside the reported list now falls back to the
/// bundled copy instead of to "whichever layout is first".
///
/// **Where they disagree, the keyboard wins.** A keyboard reporting a layout
/// Tempered does not recognise is telling us about itself — a different board, a
/// revision, a second layout it also declares — and it is the only authority on its
/// own geometry. Drawing the bundled keys over a board with different ones would
/// misdraw the keyboard the user is looking at, which is the one failure this layer
/// exists to prevent. So a disagreement is never corrected, and a *valid*
/// `active_layout_index` is never overruled, even when the profile's layout is also
/// in the list.
///
/// **Where the keyboard reports no layout at all, a recognised keyboard's profile
/// is the known-good fallback.** The alternative is an empty canvas on a keyboard
/// whose geometry Tempered knows exactly; an unrecognised keyboard still gets
/// `.none`, which the canvas already says out loud.
enum PhysicalLayoutChoice: Equatable, Sendable {
    /// The keyboard's own answer: the layout at `index` in the list it reported.
    case reported(index: Int)

    /// The profile's bundled layout. `reportedIndex` is the index at which the
    /// keyboard offers the same layout, or `nil` when it reported none.
    case bundled(reportedIndex: Int?)

    /// Nothing to draw: the keyboard reported no layout and no profile applies.
    case none

    /// Whether the profile chose the layout (`true`) or the keyboard did (`false`),
    /// which is what a diagnostic or a test asks rather than comparing cases.
    var isProfileChoice: Bool {
        if case .bundled = self { return true }
        return false
    }
}

extension PhysicalLayoutChoice {
    /// The choice for one keyboard, given what it reported and which profile (if
    /// any) the session recognised.
    ///
    /// `bundled` is `nil` for a keyboard Tempered does not know, and then this is
    /// exactly the rule the canvas had before profiles existed: the keyboard's own
    /// active index, its first layout when that index is out of range, and nothing
    /// when it reported none.
    static func choose(
        activeIndex: UInt32,
        reported: [PhysicalLayoutShape],
        bundled: PhysicalLayoutShape?
    ) -> PhysicalLayoutChoice {
        // The keyboard's own answer, and the fallback it has always had.
        let active = Int(activeIndex)
        let keyboardChoice = PhysicalLayoutChoice.reported(
            index: reported.indices.contains(active) ? active : 0
        )

        guard let bundled else {
            return reported.isEmpty ? .none : keyboardChoice
        }
        guard !reported.isEmpty else {
            return .bundled(reportedIndex: nil)
        }

        if reported.indices.contains(active) {
            // A valid index is never overruled; it is only *confirmed* when the
            // layout it names is the bundled one.
            return reported[active] == bundled ? .bundled(reportedIndex: active) : keyboardChoice
        }
        if let index = reported.firstIndex(of: bundled) {
            return .bundled(reportedIndex: index)
        }
        return keyboardChoice
    }
}
