import XCTest
@testable import Tempered

/// The apply planner: which writes, in what order, and what is already true.
///
/// A plan is the whole of "applying a document uses the same writes the editor uses, in a
/// deterministic order" — so these tests read the order and the references without a device
/// or a wire, which is what makes the order a decision rather than an accident of iteration.
final class KeymapArchivePlanTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Order

    /// Behaviours first, because a binding or a combo may fire one and a created behaviour's
    /// id is not known until the keyboard has claimed it; then bindings; then combos.
    func testThePlanWritesBehavioursThenBindingsThenCombos() {
        let device = KeymapArchiveFixtures.device()
        var document = KeymapArchiveFixtures.archive(
            combos: [KeymapArchiveFixtures.combo()],
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )
        document = document.replacingBinding(
            at: 1,
            with: KeymapArchive.Binding(behaviorID: Int32(TemperBehaviour.keyPress.localID), param1: 0x05, param2: 0)
        )

        let plan = KeymapArchivePlanner.plan(document, against: device)

        XCTAssertEqual(plan.steps.count, 3, "one behaviour, one binding, one combo")
        guard case .createCustomBehaviour(let behaviour, let config) = plan.steps[0] else {
            return XCTFail("the behaviour is created first, got \(plan.steps[0])")
        }
        XCTAssertEqual(behaviour.kind, "hold-tap")
        XCTAssertEqual(config.count, 7, "every writable config field travels with the create")

        guard case .writeBinding(let layerID, _, let position, let binding, let source) = plan.steps[1] else {
            return XCTFail("the binding comes second, got \(plan.steps[1])")
        }
        XCTAssertEqual(layerID, 0)
        XCTAssertEqual(position, 1)
        XCTAssertEqual(binding.param1, 0x05)
        XCTAssertEqual(source, .device(Int32(TemperBehaviour.keyPress.localID)))

        guard case .writeCombo(let combo) = plan.steps[2] else {
            return XCTFail("the combo comes last, got \(plan.steps[2])")
        }
        XCTAssertEqual(combo.index, 0)
    }

    /// The document's items are visited in the document's order: layers, then key positions,
    /// then slots. Two runs of the same plan are the same plan.
    func testTwoPlansOfTheSameDocumentAreIdentical() {
        let device = KeymapArchiveFixtures.device()
        var document = KeymapArchiveFixtures.archive(
            combos: [KeymapArchiveFixtures.combo(index: 1), KeymapArchiveFixtures.combo(index: 5)],
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )
        document = document.replacingBinding(
            at: 2,
            with: KeymapArchive.Binding(behaviorID: Int32(TemperBehaviour.none.localID), param1: 0, param2: 0)
        )

        XCTAssertEqual(
            KeymapArchivePlanner.plan(document, against: device),
            KeymapArchivePlanner.plan(document, against: device)
        )
    }

    // MARK: - Already true

    /// Importing a document onto the keyboard it came from must cost nothing — the
    /// idempotence a person expects, and the reason a `git`-tracked document is not churn.
    func testADocumentThatMatchesItsKeyboardPlansNoWrites() {
        let device = KeymapArchiveFixtures.device(
            combos: ComboPool(
                slots: [ComboSlot(index: 0, combo: KeymapArchiveFixtures.combo().comboValue)],
                capacity: 64,
                maxKeysPerCombo: 4
            ),
            claimedBehaviours: [KeymapArchiveFixtures.holdTap()],
            behaviourForms: ["hold-tap": KeymapArchiveFixtures.holdTapForm]
        )
        let document = KeymapArchiveFixtures.archive(
            device: device,
            combos: [KeymapArchiveFixtures.combo()],
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )

        let plan = KeymapArchivePlanner.plan(document, against: device)

        XCTAssertTrue(plan.steps.isEmpty, "nothing to write: \(plan.steps)")
        XCTAssertEqual(plan.unchanged.count, 8, "two layers of three bindings, the combo and the behaviour")
        XCTAssertTrue(plan.isEmpty)
    }

    func testABindingTheKeyboardAlreadyHoldsIsUnchanged() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(device: device)
            .replacingBinding(at: 0, with: KeymapArchiveFixtures.none)

        let plan = KeymapArchivePlanner.plan(document, against: device)

        XCTAssertEqual(plan.steps.count, 1)
        XCTAssertEqual(plan.unchanged.count, 5)
    }

    // MARK: - Runtime-behaviour references

    /// A binding that fires a runtime behaviour carries a **reference**, not the document's
    /// id: the target keyboard hands out pool ids, so the id is only known after the claim.
    func testABindingThatFiresADocumentBehaviourCarriesAReference() {
        let device = KeymapArchiveFixtures.device()
        var document = KeymapArchiveFixtures.archive(
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )
        document = document.replacingBinding(
            at: 1,
            with: KeymapArchive.Binding(
                behaviorID: Int32(KeymapArchiveFixtures.firstPoolID),
                param1: 0x04,
                param2: 0
            )
        )

        let plan = KeymapArchivePlanner.plan(document, against: device)

        guard case .writeBinding(_, _, _, _, let source) = plan.steps[1] else {
            return XCTFail("expected the binding write, got \(plan.steps[1])")
        }
        XCTAssertEqual(source, .documentCustomBehaviour(KeymapArchiveFixtures.firstPoolID))
        XCTAssertEqual(source.documentID, KeymapArchiveFixtures.firstPoolID)
    }

    /// A binding that fires a built-in keeps the device's own id, because that id is the
    /// firmware's table and the same everywhere.
    func testABindingThatFiresABuiltInKeepsTheDevicesId() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(device: device)
            .replacingBinding(
                at: 0,
                with: KeymapArchive.Binding(behaviorID: Int32(TemperBehaviour.modTap.localID), param1: 0xE1, param2: 0x04)
            )

        let plan = KeymapArchivePlanner.plan(document, against: device)

        guard case .writeBinding(_, _, _, _, let source) = plan.steps[0] else {
            return XCTFail("expected the binding write, got \(plan.steps[0])")
        }
        XCTAssertEqual(source, .device(Int32(TemperBehaviour.modTap.localID)))
    }

    // MARK: - What the keyboard holds beyond the document

    /// Import never removes anything, so what the keyboard holds beyond the document is
    /// reported rather than dropped: a person told "3 items were left alone" has the truth.
    func testExtrasOnTheKeyboardAreReportedLeftAlone() {
        let device = KeymapArchiveFixtures.device(
            layers: [
                KeymapArchiveFixtures.deviceLayer(id: 0, name: "KEY"),
                KeymapArchiveFixtures.deviceLayer(id: 1, name: "CTL"),
                KeymapArchiveFixtures.deviceLayer(id: 2, name: "NAV"),
            ],
            combos: ComboPool(
                slots: [
                    ComboSlot(index: 0, combo: KeymapArchiveFixtures.combo(index: 0).comboValue),
                    ComboSlot(index: 7, combo: KeymapArchiveFixtures.combo(index: 7).comboValue),
                ],
                capacity: 64,
                maxKeysPerCombo: 4
            ),
            claimedBehaviours: [
                KeymapArchiveFixtures.holdTap(),
                KeymapArchiveFixtures.stickyKey(),
            ]
        )
        let document = KeymapArchiveFixtures.archive(
            device: device,
            layers: [KeymapArchiveFixtures.layer(id: 0, name: "KEY")],
            combos: [KeymapArchiveFixtures.combo(index: 0)],
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )

        let plan = KeymapArchivePlanner.plan(document, against: device)

        XCTAssertEqual(
            plan.leftAlone.map(\.label),
            ["layer 1 (CTL)", "layer 2 (NAV)", "combo slot 7", "sticky-key \"Sticky Shift\""]
        )
        XCTAssertTrue(plan.leftAlone.allSatisfy { $0.detail.contains("leaves it as it is") })
    }

    // MARK: - Notes

    func testADifferentDeviceNameIsANoteNotARefusal() {
        let device = KeymapArchiveFixtures.device(deviceName: "Another Temper")
        let document = KeymapArchiveFixtures.archive()

        let plan = KeymapArchivePlanner.plan(document, against: device)

        XCTAssertTrue(plan.steps.isEmpty)
        XCTAssertEqual(plan.notes.count, 1)
        XCTAssertTrue(plan.notes[0].contains("RanTemper"), plan.notes[0])
        XCTAssertTrue(plan.notes[0].contains("Another Temper"), plan.notes[0])
    }

    /// A HID usage and a behaviour reference are never written — the picker shows them
    /// read-only because no schema bounds them — so a plan leaves them out and says so once.
    func testAnUnwritableConfigFieldIsLeftOutWithANote() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            customBehaviours: [
                KeymapArchiveFixtures.holdTap(config: [
                    KeymapArchiveFixtures.field("tapping_term_ms", .integer(200)),
                    KeymapArchiveFixtures.field("held_key", .hidUsage(0x70014)),
                ]),
            ]
        )

        let plan = KeymapArchivePlanner.plan(document, against: device)

        guard case .createCustomBehaviour(_, let config) = plan.steps[0] else {
            return XCTFail("expected the create, got \(plan.steps[0])")
        }
        XCTAssertEqual(config.map(\.key), ["tapping_term_ms"])
        XCTAssertEqual(plan.notes.count, 1)
        XCTAssertTrue(plan.notes[0].contains("held_key"), plan.notes[0])
    }
}
