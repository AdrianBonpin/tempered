import Foundation

/// What the canvas says to a screen reader, as values.
///
/// The canvas's VoiceOver surface is decided here rather than in the view, for the
/// reason the rest of the app splits decisions from painting: a keycap's label, its
/// binding, the action names VoiceOver's Actions rotor offers, which keys a row
/// rotor can reach and which layer the layer rotor calls current are all facts a
/// unit test can pin without a window, an accessibility session or a VoiceOver
/// user in the loop.
///
/// The three parts are deliberately **separate** (ticket 22, criterion 1). A
/// screen reader announces an element's label, then its value, then its hint, and
/// a canvas that put "Key 10, A, MT LGUI, Mod Tap" into the label made VoiceOver
/// recite the key's whole state as its name — so every assign changed the element's
/// *name*, which is the one thing a VoiceOver user navigates by. Here:
///
/// | part | what it carries | example |
/// | --- | --- | --- |
/// | label | the key's identity: its position, and the row it sits in | `Key 10, row 2 of 4` |
/// | value | the binding the layer holds for it, as the device spelled it | `A, MT LGUI, Mod Tap` |
/// | hint | what activating the key does | `Selects this key and opens the Behaviour Picker.` |
/// | actions | the Actions rotor: select, assign, walk, clear | `Assign a behaviour` |
///
/// The row in the label is why a VoiceOver user can tell where in the keyboard
/// they are without counting: it is read from `KeymapRowOrder`, the same derived
/// order quick-assign walks, so the two cannot disagree about which keys are one
/// row.
struct KeycapAccessibility: Equatable, Sendable {
    /// The key's identity, and where it sits: `Key 10, row 2 of 4`.
    ///
    /// A position the layout does not have a row for — an empty `KeymapRowOrder`,
    /// which is what a keyboard that reported no geometry produces — is named by
    /// its position alone rather than by an invented row.
    let label: String

    /// The binding, in the device's own spelling: `A, MT LGUI, Mod Tap`.
    ///
    /// A layer key's value also carries the mark the canvas draws —
    /// `ESC, LT CTL, Layer Tap, holds CTL open while held` — because the mark is a
    /// fact about the binding (a rebind takes the behaviour, and the mark with it), and
    /// this attribute is where the binding lives. A VoiceOver user hears the same
    /// warning a sighted one sees.
    let value: String

    /// What activating the key does, in one sentence.
    let hint: String

    /// The custom actions this key offers, in the order VoiceOver lists them.
    ///
    /// Membership is a fact, not a menu of dead entries: a key with no predecessor
    /// in row order does not offer "Previous key", and only a selected key offers
    /// "Clear selection". It never depends on `marker`: a marked key offers exactly
    /// the actions an unmarked one does, which is what "the marker warns, it never
    /// blocks" means in code.
    let actions: [KeycapAction]

    /// The layer-switch mark this key carries, or `nil` when its binding does not
    /// switch layers. Readable, not only spoken: a view draws the badge from it, and
    /// the value above is derived from it.
    let marker: LayerSwitchMarker?

    /// The hint every keycap carries.
    static let hintText = "Selects this key and opens the Behaviour Picker for it."

    init(
        position: Int,
        binding: String,
        isSelected: Bool,
        rowOrder: KeymapRowOrder,
        marker: LayerSwitchMarker? = nil
    ) {
        let row = rowOrder.row(containing: position)
        let rowCount = rowOrder.rows.count
        if let row, rowCount > 0 {
            label = "Key \(position), row \(row + 1) of \(rowCount)"
        } else {
            label = "Key \(position)"
        }
        if let marker {
            value = binding.isEmpty ? marker.spokenNote : "\(binding), \(marker.spokenNote)"
        } else {
            value = binding
        }
        hint = Self.hintText
        self.marker = marker
        actions = KeycapAction.offered(
            position: position,
            isSelected: isSelected,
            rowOrder: rowOrder
        )
    }
}

/// One action a keycap offers through VoiceOver's Actions rotor.
///
/// An enum rather than four closures: the view switches on the case it was given,
/// so an action cannot be advertised and then silently do nothing, and the names a
/// test pins are the names VoiceOver reads.
///
/// The set answers criterion 1's "default plus custom actions": activation is the
/// key's default action (it selects), and these are the gestures VoiceOver's rotor
/// adds — including the assign that a mouse user gets by clicking a behaviour in
/// the picker below.
enum KeycapAction: String, CaseIterable, Equatable, Sendable {
    /// The same thing activation does, named — a screen-reader user hears "Select"
    /// in the rotor rather than having to know that "activate" means select here.
    case select = "Select"

    /// Selects the key **and** puts VoiceOver's focus in the Behaviour Picker's
    /// search field, which is where a behaviour is chosen. The assign itself is the
    /// picker's own rows — each one is a button that writes — so this action is the
    /// one gesture that starts an assign without a pointer.
    case assignBehaviour = "Assign a behaviour"

    /// The key before this one in row order, if there is one.
    case previousKey = "Previous key"

    /// The key after this one in row order, if there is one.
    case nextKey = "Next key"

    /// Drops the selection, which closes the Behaviour Picker. Offered only while
    /// this key is the selected one.
    case clearSelection = "Clear selection"

    /// Which actions `position` offers, in rotor order.
    ///
    /// `rowOrder` decides the walk actions, so a single-row layout offers a
    /// neighbour only where one exists, and the last key of the layout offers no
    /// "Next key" at all — the rotor is the same order quick-assign walks, not a
    /// second guess at it.
    static func offered(
        position: Int,
        isSelected: Bool,
        rowOrder: KeymapRowOrder
    ) -> [KeycapAction] {
        var actions: [KeycapAction] = [.select, .assignBehaviour]
        if rowOrder.position(before: position) != nil {
            actions.append(.previousKey)
        }
        if rowOrder.position(after: position) != nil {
            actions.append(.nextKey)
        }
        if isSelected {
            actions.append(.clearSelection)
        }
        return actions
    }
}

/// The canvas's two accessibility rotors: one entry per row, one per layer.
///
/// A rotor is how VoiceOver jumps by structure instead of by Tab: "Rows" walks the
/// keyboard a row at a time, and "Layers" walks the layer strip without hunting for
/// it in the tab order. Both are values here — the entries, their labels, and what
/// each one moves the cursor *to* — so the membership that a rotor turns on is
/// unit-tested rather than being whatever SwiftUI happened to build.
///
/// Rows are `KeymapRowOrder.rows` and nothing else: re-deriving a row in the view
/// is how the rotor and the auto-advance walk would come to disagree about the
/// keyboard's shape.
struct KeymapRotors: Equatable, Sendable {
    /// The rotor's name, as VoiceOver lists it in its rotor chooser.
    static let rowsRotorName = "Rows"

    /// The second rotor's name.
    static let layersRotorName = "Layers"

    /// One row of the canvas: its entry jumps to the row's first key.
    struct RowEntry: Equatable, Identifiable, Sendable {
        /// The row's position in `KeymapRowOrder.rows`, zero-based.
        let row: Int

        /// The key the rotor moves to: the row's leftmost key.
        let firstPosition: Int

        /// What VoiceOver reads in the rotor: `Row 2 of 4, keys 10 to 19`.
        let label: String

        var id: KeymapRotorTarget { .row(row) }
    }

    /// One layer of the layer strip: its entry jumps to that layer's chip.
    struct LayerEntry: Equatable, Identifiable, Sendable {
        /// The layer's `layer_id` on the wire, which is what the strip's chip is
        /// named by.
        let layerID: UInt32

        /// What VoiceOver reads in the rotor: `NAV layer`, or
        /// `KEY layer, current`.
        let label: String

        var id: KeymapRotorTarget { .layer(layerID) }
    }

    let rows: [RowEntry]
    let layers: [LayerEntry]

    /// The rotors for one document's layers, read through one row order.
    ///
    /// `activeLayerID` only decides a label ("current"); it never decides
    /// membership, because every layer the keyboard reported is a layer the rotor
    /// should be able to reach.
    init(rowOrder: KeymapRowOrder, layers reportedLayers: [KeymapLayer], activeLayerID: UInt32?) {
        let rowCount = rowOrder.rows.count
        rows = rowOrder.rows.enumerated().compactMap { index, positions in
            guard let first = positions.first, let last = positions.last else { return nil }
            let extent = first == last ? "key \(first)" : "keys \(first) to \(last)"
            return RowEntry(
                row: index,
                firstPosition: first,
                label: "Row \(index + 1) of \(rowCount), \(extent)"
            )
        }

        layers = reportedLayers.map { layer in
            LayerEntry(
                layerID: layer.id,
                label: layer.id == activeLayerID
                    ? "\(layer.displayName) layer, current"
                    : "\(layer.displayName) layer"
            )
        }
    }

    /// The row whose rotor entry is `position`, or `nil` when `position` is not a
    /// row's first key.
    ///
    /// What the canvas needs to attach a rotor target to the key an entry names —
    /// and what a test asserts is *one* key per row, rather than every key of a row
    /// carrying the same target.
    func rowTarget(containing position: Int) -> RowEntry? {
        rows.first { $0.firstPosition == position }
    }

    /// Every key position a row entry can reach, in rotor order. Used by the tests
    /// (and by nothing else yet) to say that the rotors together cover the layout.
    var rowTargetPositions: [Int] { rows.map(\.firstPosition) }
}

/// What a rotor entry moves VoiceOver's cursor to.
///
/// An enum rather than a bare number because the two rotors share one namespace's ID
/// table: row 0 of a key and layer 0 of the strip are different elements, and a
/// rotor that confused them would jump to the wrong one.
enum KeymapRotorTarget: Hashable, Sendable {
    /// A row's first key, by row index.
    case row(Int)

    /// A layer's chip in the strip, by the layer's `layer_id`.
    case layer(UInt32)
}

/// One step of quick-assign, as the canvas's VoiceOver pass needs it.
///
/// Quick-assign advances the selection after every accepted write, and a VoiceOver
/// user is not looking at the canvas while that happens: their focus is in the
/// Behaviour Picker, on the behaviour they just chose. So the step is announced, and
/// when there is no next key the walk's end is announced *and* the focus is put back
/// on the key that was written — see `KeymapCanvasView`, and the "stable focus"
/// section of ticket 22 for why focus stays in the picker while the walk continues
/// and comes back to the canvas only when the picker closes.
struct KeymapAdvance: Equatable, Sendable {
    /// The key the accepted write landed on.
    let from: Int

    /// The key the walk moved to, or `nil` when there was no next key and the
    /// selection was cleared.
    let to: Int?

    /// Changes on every step, so a view can act once per step rather than once per
    /// redraw of the same value.
    let token: Int

    /// The sentence VoiceOver reads for this step.
    ///
    /// Written out here rather than in the view so a test can say what a screen
    /// reader hears, including the end-of-walk case that used to close the picker
    /// and drop focus on the window.
    func announcement(rowOrder: KeymapRowOrder) -> String {
        guard let to else {
            return "Key \(from) written. That was the last key in row order, so the selection is cleared and the Behaviour Picker is closing."
        }
        guard let row = rowOrder.row(containing: to), !rowOrder.rows.isEmpty else {
            return "Key \(to) selected, and the Behaviour Picker is open for it."
        }
        return "Key \(to) selected, row \(row + 1) of \(rowOrder.rows.count), and the Behaviour Picker is open for it."
    }

    /// Where VoiceOver's focus belongs after this step.
    ///
    /// `nil` means "leave it where the user is", which is the picker while the walk
    /// continues: pulling focus out of the picker on every write is exactly the
    /// trap that makes a screen-reader user do two gestures per key. A non-`nil`
    /// value is the keycap that must take focus because the element the user was on
    /// is going away — the last step of the walk, where the picker closes.
    var focusKeyPosition: Int? {
        to == nil ? from : nil
    }
}
