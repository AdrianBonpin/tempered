import XCTest
@testable import Tempered

/// The canvas's VoiceOver surface, as values: what a keycap says, which actions it
/// offers, and which keys the two rotors can reach.
///
/// These are the facts ticket 22 turns on and the ones a UI test cannot see. XCUITest
/// can read a label and a value; it cannot read a custom accessibility action, an
/// `accessibilityRotor`'s membership or where VoiceOver's cursor went — so the
/// decisions behind them are decided in `KeymapAccessibility` and pinned here, and
/// `KeymapCanvasUITests` asserts the part that is visible in the tree (label, value,
/// the canvas's own element and its layer).
final class KeymapAccessibilityTests: XCTestCase {
    /// The Temper's own layout: 10 columns × 4 rows, the last row the thumb fan.
    private func temperRowOrder() -> KeymapRowOrder {
        KeymapRowOrder(KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init)))
    }

    private func layer(_ id: UInt32, _ name: String) -> KeymapLayer {
        KeymapLayer(id: id, name: name, bindings: [])
    }

    // MARK: - The row rotor

    func testTheRowRotorHasOneEntryPerRowOfTheDerivedOrder() {
        let rotors = KeymapRotors(
            rowOrder: temperRowOrder(),
            layers: [layer(0, "KEY")],
            activeLayerID: 0
        )

        XCTAssertEqual(rotors.rows.count, 4, "the Temper's four rows, as KeymapRowOrder derived them")
        XCTAssertEqual(
            rotors.rowTargetPositions,
            [0, 10, 20, 30],
            "each entry moves to the row's first key, not to its last or its middle"
        )
        XCTAssertEqual(
            rotors.rows.map(\.label),
            [
                "Row 1 of 4, keys 0 to 9",
                "Row 2 of 4, keys 10 to 19",
                "Row 3 of 4, keys 20 to 29",
                "Row 4 of 4, keys 30 to 35",
            ],
            "a rotor entry says where in the keyboard it is and which keys it holds"
        )
    }

    func testOnlyTheFirstKeyOfARowCarriesTheRowsRotorTarget() {
        let rotors = KeymapRotors(rowOrder: temperRowOrder(), layers: [], activeLayerID: nil)

        XCTAssertEqual(rotors.rowTarget(containing: 10)?.row, 1)
        XCTAssertNil(
            rotors.rowTarget(containing: 11),
            "the rest of row 2 must not advertise the same rotor target as its first key: "
                + "one row is one entry, so the rotor cannot be ambiguous"
        )
        XCTAssertNil(rotors.rowTarget(containing: 99), "a position the layout does not have is not a row")
    }

    /// The rotor must not re-derive rows: whatever `KeymapRowOrder` says is what the
    /// rotor holds, even when that is a hand-made order no geometry would produce.
    func testTheRowRotorTakesItsRowsFromTheRowOrderItIsGiven() {
        let rotors = KeymapRotors(
            rowOrder: KeymapRowOrder(rows: [[5, 9], [2]]),
            layers: [],
            activeLayerID: nil
        )

        XCTAssertEqual(rotors.rowTargetPositions, [5, 2])
        XCTAssertEqual(rotors.rows.map(\.label), ["Row 1 of 2, keys 5 to 9", "Row 2 of 2, key 2"])
    }

    func testAnEmptyRowOrderHasNoRowEntriesAtAll() {
        let rotors = KeymapRotors(rowOrder: .empty, layers: [], activeLayerID: nil)

        XCTAssertTrue(rotors.rows.isEmpty, "a keyboard that reported no geometry has no rows to rotate through")
    }

    // MARK: - The layer rotor

    func testTheLayerRotorListsEveryLayerAndNamesTheCurrentOne() {
        let layers = [layer(0, "KEY"), layer(4, "NAV"), layer(9, "")]
        let rotors = KeymapRotors(rowOrder: .empty, layers: layers, activeLayerID: 4)

        XCTAssertEqual(rotors.layers.map(\.layerID), [0, 4, 9], "in the order the keyboard reported")
        XCTAssertEqual(
            rotors.layers.map(\.label),
            ["KEY layer", "NAV layer, current", "Layer 9 layer"],
            "the current layer says so; an unnamed layer is still named as a layer"
        )
    }

    func testTheTwoRotorsCannotCollideInTheNamespacesIDTable() {
        XCTAssertNotEqual(
            KeymapRotorTarget.row(0),
            KeymapRotorTarget.layer(0),
            "row 0's key and layer 0's chip are different elements"
        )
    }

    // MARK: - One keycap's voice

    func testAKeycapSpeaksItsIdentityAsALabelAndItsBindingAsItsValue() {
        let accessibility = KeycapAccessibility(
            position: 10,
            binding: "A, MT LGUI, Mod Tap",
            isSelected: false,
            rowOrder: temperRowOrder()
        )

        XCTAssertEqual(accessibility.label, "Key 10, row 2 of 4")
        XCTAssertEqual(accessibility.value, "A, MT LGUI, Mod Tap")
        XCTAssertEqual(accessibility.hint, KeycapAccessibility.hintText)
        XCTAssertFalse(
            accessibility.label.contains("Mod Tap"),
            "the binding is the key's value, not its name: a label that carried it would "
                + "rename the element every time an assign landed"
        )
    }

    /// A layer key says so: the mark the canvas draws is in the accessibility
    /// representation too, because a warning a VoiceOver user cannot hear is a warning
    /// only half the users get.
    ///
    /// It rides in the **value**, not the label: the mark is a fact about the binding
    /// (a rebind that removes the behaviour removes the mark), and ticket 22's rule is
    /// that a binding lives in the value so a write never renames the element.
    func testALayerKeySaysWhatHoldingItDoes() {
        let marker = LayerSwitchMarker(
            layerID: 0,
            position: 30,
            behaviourID: 6,
            behaviourName: "Layer Tap",
            kind: .layerTap,
            opensLayerID: 1,
            opensLayerName: "CTL"
        )
        let accessibility = KeycapAccessibility(
            position: 30,
            binding: "ESC, LT CTL, Layer Tap",
            isSelected: false,
            rowOrder: temperRowOrder(),
            marker: marker
        )

        XCTAssertEqual(
            accessibility.value,
            "ESC, LT CTL, Layer Tap, holds CTL open while held",
            "the value carries the marker, in the same breath as the binding it belongs to"
        )
        XCTAssertEqual(
            accessibility.label,
            "Key 30, row 4 of 4",
            "the mark is not part of the key's name"
        )
        XCTAssertEqual(accessibility.marker, marker, "and the marker is readable, not only spoken")
    }

    /// Criterion 4, at the level the decision lives: a marked key offers exactly the
    /// same actions as an unmarked one. The mark is paint, so nothing may gate an edit
    /// on it.
    func testAMarkedKeyOffersTheSameActionsAsAnyOther() {
        let marker = LayerSwitchMarker(
            layerID: 0,
            position: 30,
            behaviourID: 6,
            behaviourName: "Layer Tap",
            kind: .layerTap,
            opensLayerID: 1,
            opensLayerName: "CTL"
        )
        let marked = KeycapAccessibility(
            position: 10,
            binding: "A, MT LGUI, Mod Tap",
            isSelected: false,
            rowOrder: temperRowOrder(),
            marker: marker
        )
        let unmarked = KeycapAccessibility(
            position: 10,
            binding: "A, MT LGUI, Mod Tap",
            isSelected: false,
            rowOrder: temperRowOrder()
        )

        XCTAssertEqual(marked.actions, unmarked.actions)
        XCTAssertTrue(
            marked.actions.contains(.assignBehaviour),
            "a marked key is still assignable: the marker warns, it never blocks"
        )
        XCTAssertEqual(marked.hint, KeycapAccessibility.hintText)
    }

    func testAKeycapOnAKeyboardWithNoRowsIsNamedByItsPositionAlone() {
        let accessibility = KeycapAccessibility(
            position: 4,
            binding: "no binding on this layer",
            isSelected: false,
            rowOrder: .empty
        )

        XCTAssertEqual(accessibility.label, "Key 4")
    }

    // MARK: - The actions rotor

    func testAKeyOffersSelectAndAssignAndWalksOnlyWhereANeighbourExists() {
        let order = KeymapRowOrder(rows: [[0, 1, 2]])

        XCTAssertEqual(
            KeycapAction.offered(position: 1, isSelected: false, rowOrder: order),
            [.select, .assignBehaviour, .previousKey, .nextKey],
            "a key in the middle of a row can be walked either way"
        )
        XCTAssertEqual(
            KeycapAction.offered(position: 0, isSelected: false, rowOrder: order),
            [.select, .assignBehaviour, .nextKey],
            "the first key of the layout has no predecessor"
        )
        XCTAssertEqual(
            KeycapAction.offered(position: 2, isSelected: false, rowOrder: order),
            [.select, .assignBehaviour, .previousKey],
            "the last key of the layout has no successor, which is the same rule quick-assign "
                + "stops by rather than wrapping"
        )
        XCTAssertEqual(
            KeycapAction.offered(position: 1, isSelected: true, rowOrder: order),
            [.select, .assignBehaviour, .previousKey, .nextKey, .clearSelection],
            "only the selected key offers to clear the selection"
        )
        XCTAssertEqual(
            KeycapAction.offered(position: 7, isSelected: false, rowOrder: order),
            [.select, .assignBehaviour],
            "a key the order does not contain offers neither walk"
        )
    }

    func testTheActionNamesAreTheWordsVoiceOverReads() {
        XCTAssertEqual(KeycapAction.select.rawValue, "Select")
        XCTAssertEqual(KeycapAction.assignBehaviour.rawValue, "Assign a behaviour")
        XCTAssertEqual(KeycapAction.previousKey.rawValue, "Previous key")
        XCTAssertEqual(KeycapAction.nextKey.rawValue, "Next key")
        XCTAssertEqual(KeycapAction.clearSelection.rawValue, "Clear selection")
    }

    // MARK: - What a walk step says, and where focus goes

    func testAWalkStepAnnouncesTheKeyItMovedTo() {
        let step = KeymapAdvance(from: 9, to: 10, token: 1)

        XCTAssertEqual(
            step.announcement(rowOrder: temperRowOrder()),
            "Key 10 selected, row 2 of 4, and the Behaviour Picker is open for it."
        )
        XCTAssertNil(
            step.focusKeyPosition,
            "focus stays in the picker while the walk continues: moving it to the canvas "
                + "would cost a VoiceOver user two gestures per key instead of one"
        )
    }

    func testTheEndOfTheWalkAnnouncesItselfAndPutsFocusBackOnTheCanvas() {
        let step = KeymapAdvance(from: 35, to: nil, token: 36)

        XCTAssertEqual(
            step.announcement(rowOrder: temperRowOrder()),
            "Key 35 written. That was the last key in row order, so the selection is cleared "
                + "and the Behaviour Picker is closing."
        )
        XCTAssertEqual(
            step.focusKeyPosition,
            35,
            "the picker closes underneath the user, so focus is put on the key that was just "
                + "written instead of being left on a view that has gone"
        )
    }

    func testAStepOnAKeyboardWithNoRowsStillSaysWhereItWent() {
        let step = KeymapAdvance(from: 0, to: 3, token: 1)

        XCTAssertEqual(
            step.announcement(rowOrder: .empty),
            "Key 3 selected, and the Behaviour Picker is open for it."
        )
    }
}
