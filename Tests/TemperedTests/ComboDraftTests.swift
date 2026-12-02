import XCTest
@testable import Tempered

/// The combo draft: how a chord is toggled, what "every layer" means when a chip is
/// clicked, and how an existing combo is opened without inventing anything.
///
/// The draft is where the form's behaviour actually lives, so these are the tests
/// that let the view stay thin: it sends clicks and paints published state, and
/// every rule below is a plain value's rule.
final class ComboDraftTests: XCTestCase {
    /// The bounds a Temper reports, narrowed to a three-layer keyboard with three
    /// key positions so the arithmetic is visible in the test.
    private let bounds = ComboBounds(keyPositionCount: 3, layerIDs: [0, 1, 2], maxKeysPerCombo: 2)

    private let keyPress = BehaviourMetadataFixtures.metadata(
        id: 0,
        name: "Key Press",
        param1: [BehaviourMetadataFixtures.usage()]
    )

    // MARK: - A new draft

    func testANewDraftStartsEmptyAtTheFirmwaresDefaults() {
        let draft = ComboDraft()

        XCTAssertEqual(draft.keyPositions, [])
        XCTAssertNil(draft.binding, "no behaviour is chosen yet, which the wire cannot express")
        XCTAssertNil(draft.value, "so there is nothing to write")
        XCTAssertEqual(draft.positionSummary, "none yet")
        XCTAssertEqual(draft.timeoutMs, 50)
        XCTAssertEqual(draft.requirePriorIdleMs, 0)
        XCTAssertTrue(draft.usesAllLayers, "a new combo is active on every layer")
        XCTAssertFalse(draft.slowRelease)
    }

    func testADraftWithNoBindingIsRefusedWithAnExplanation() {
        var draft = ComboDraft()
        _ = draft.toggle(0, within: bounds)

        XCTAssertEqual(draft.issues(in: bounds).map(\.field), [.binding])
        XCTAssertFalse(draft.isValid(in: bounds))
        XCTAssertTrue(draft.issues(in: bounds)[0].message.contains("Choose what the combo does"))
    }

    // MARK: - The chord

    func testPositionsToggleInAndOutAndStayAscending() {
        var draft = ComboDraft()

        XCTAssertEqual(draft.toggle(2, within: bounds), .added)
        XCTAssertEqual(draft.toggle(0, within: bounds), .added)
        XCTAssertEqual(draft.keyPositions, [0, 2], "ascending, so the summary does not reorder itself")
        XCTAssertEqual(draft.positionSummary, "0, 2")

        XCTAssertEqual(draft.toggle(2, within: bounds), .removed)
        XCTAssertEqual(draft.keyPositions, [0])
        XCTAssertEqual(draft.positionSummary, "0")
    }

    func testAChordStopsAtTheKeyboardsOwnLimitAndSaysSo() {
        var draft = ComboDraft()
        XCTAssertEqual(draft.toggle(0, within: bounds), .added)
        XCTAssertEqual(draft.toggle(1, within: bounds), .added)

        // The keyboard reports two keys per combo, so a third is a click the draft
        // refuses rather than a write the keyboard answers INVALID_PARAMETERS for.
        XCTAssertEqual(draft.toggle(2, within: bounds), .atCapacity)
        XCTAssertEqual(draft.keyPositions, [0, 1], "nothing changed")
        XCTAssertEqual(draft.remainingKeyCapacity(in: bounds), 0)
    }

    func testAPositionOffTheLayoutIsRefused() {
        var draft = ComboDraft()
        XCTAssertEqual(draft.toggle(3, within: bounds), .outsideLayout, "the layout has positions 0…2")
        XCTAssertEqual(draft.toggle(-1, within: bounds), .outsideLayout)
        XCTAssertTrue(draft.keyPositions.isEmpty)
    }

    func testRemovingAPositionWorksFromTheFormsRemoveAffordance() {
        var draft = ComboDraft()
        _ = draft.toggle(0, within: bounds)
        _ = draft.toggle(1, within: bounds)

        draft.remove(0)
        XCTAssertEqual(draft.keyPositions, [1])
    }

    // MARK: - The layer mask

    func testChoosingALayerWhileOnEveryLayerRestrictsToIt() {
        var draft = ComboDraft()
        XCTAssertTrue(draft.usesAllLayers)

        draft.toggleLayer(1)

        XCTAssertFalse(draft.usesAllLayers, "zero can only be left one way: by naming a layer")
        XCTAssertEqual(draft.layers, 0b10)
        XCTAssertTrue(draft.restrictsTo(1))
        XCTAssertFalse(draft.restrictsTo(0))
    }

    func testChoosingASecondLayerAddsItAndUnchoosingBothReturnsToEveryLayer() {
        var draft = ComboDraft()
        draft.toggleLayer(0)
        draft.toggleLayer(2)

        XCTAssertEqual(draft.layers, 0b101, "two layers, in the mask")
        XCTAssertTrue(draft.restrictsTo(0))
        XCTAssertTrue(draft.restrictsTo(2))
        XCTAssertFalse(draft.restrictsTo(1))

        draft.toggleLayer(0)
        draft.toggleLayer(2)

        XCTAssertEqual(
            draft.layers, 0,
            "the protocol has no empty mask: clearing the last layer means every layer again"
        )
        XCTAssertTrue(draft.usesAllLayers)
    }

    func testUseAllLayersClearsTheMask() {
        var draft = ComboDraft()
        draft.toggleLayer(0)
        draft.toggleLayer(1)
        XCTAssertEqual(draft.layers, 0b11)

        draft.useAllLayers()

        XCTAssertEqual(draft.layers, 0)
        XCTAssertEqual(draft.layersSummary(layerNames: [0: "KEY", 1: "NAV"]), "every layer")
    }

    func testTheLayerSummaryNamesTheLayersTheKeyboardReports() {
        var draft = ComboDraft()
        draft.toggleLayer(1)
        draft.toggleLayer(2)

        XCTAssertEqual(draft.layersSummary(layerNames: [1: "CTL", 2: "NAV"]), "CTL, NAV")
        XCTAssertEqual(draft.layersSummary(layerNames: [:]), "Layer 1, Layer 2", "an unnamed layer is still its id")
    }

    // MARK: - The binding

    func testChoosingABehaviourFillsItsParametersFromTheMetadata() {
        var draft = ComboDraft()
        draft.choose(keyPress, layerIDs: [0, 1, 2])

        XCTAssertEqual(draft.binding?.metadata.id, 0)
        XCTAssertEqual(
            draft.binding?.binding.param1,
            HIDUsageName.firstKeyboardUsage,
            "a usage starts at the domain's floor, not at a favourite key"
        )
        XCTAssertEqual(draft.value?.binding.behaviorID, 0)
        XCTAssertTrue(draft.issues(in: bounds).contains { $0.field == .keyPositions })
        // Only the chord is missing now, not the binding.
        XCTAssertFalse(draft.issues(in: bounds).contains { $0.field == .binding })
    }

    func testReChoosingTheSameBehaviourKeepsTheTunedParameters() {
        var draft = ComboDraft()
        draft.choose(keyPress, layerIDs: [0])
        draft.setParameter(at: 0, to: Keycode.space.rawValue)
        XCTAssertEqual(draft.binding?.binding.param1, Keycode.space.rawValue)

        draft.choose(keyPress, layerIDs: [0])

        XCTAssertEqual(
            draft.binding?.binding.param1,
            Keycode.space.rawValue,
            "a second click on the same row must not reset what was tuned"
        )
    }

    // MARK: - Opening an existing combo

    func testAnExistingComboOpensPrefilledParameterForParameter() throws {
        let combo = ComboValue(
            keyPositions: [4, 5],
            binding: TemperBinding.kp(.escape).proto.asValue,
            layers: 0b10,
            timeoutMs: 275,
            requirePriorIdleMs: -1,
            slowRelease: true
        )

        let draft = ComboDraft(
            combo: combo,
            metadata: [TemperBehaviour.keyPress.localID: keyPress],
            layerIDs: [0, 1]
        )

        XCTAssertEqual(draft.keyPositions, [4, 5])
        XCTAssertEqual(draft.timeoutMs, 275)
        XCTAssertEqual(draft.requirePriorIdleMs, -1, "−1 comes back as −1")
        XCTAssertEqual(draft.layers, 0b10)
        XCTAssertTrue(draft.slowRelease)
        XCTAssertEqual(draft.binding?.binding, combo.binding, "the binding is the one the combo carried")
        XCTAssertEqual(draft.value, combo, "so re-saving without touching anything writes what was there")
    }

    func testAComboWhoseBehaviourTheKeyboardNoLongerDescribesOpensAskingForOne() {
        let combo = ComboValue(
            keyPositions: [0, 1],
            binding: BindingValue(behaviorID: 999, param1: 4, param2: 0),
            layers: 0,
            timeoutMs: 50,
            requirePriorIdleMs: 0,
            slowRelease: false
        )

        let draft = ComboDraft(combo: combo, metadata: [:], layerIDs: [0])

        XCTAssertNil(draft.binding, "nothing describes behaviour 999, so the draft invents no binding")
        XCTAssertTrue(draft.issues(in: bounds).contains { $0.field == .binding })
    }

    // MARK: - The settings

    func testOutOfRangeSettingsAreKeptSoTheRefusalCanNameThem() {
        var draft = ComboDraft()
        _ = draft.toggle(0, within: bounds)
        draft.choose(keyPress, layerIDs: [0])

        draft.setTimeoutMs(9_000)
        draft.setRequirePriorIdleMs(-500)

        XCTAssertEqual(draft.timeoutMs, 9_000, "a clamp would hide what was typed")
        XCTAssertEqual(draft.requirePriorIdleMs, -500)
        XCTAssertEqual(draft.issues(in: bounds).map(\.field), [.timeoutMs, .requirePriorIdleMs])
        XCTAssertFalse(draft.isValid(in: bounds))
    }

    func testACompleteDraftIsValidAndCarriesEveryField() throws {
        var draft = ComboDraft()
        _ = draft.toggle(0, within: bounds)
        draft.choose(keyPress, layerIDs: [0, 1])
        draft.setParameter(at: 0, to: Keycode.escape.rawValue)
        draft.setTimeoutMs(120)
        draft.setRequirePriorIdleMs(30)
        draft.toggleLayer(1)
        draft.setSlowRelease(true)

        XCTAssertTrue(draft.issues(in: bounds).isEmpty)
        let value = try XCTUnwrap(draft.value)
        XCTAssertEqual(value.keyPositions, [0])
        XCTAssertEqual(value.binding.param1, Keycode.escape.rawValue)
        XCTAssertEqual(value.timeoutMs, 120)
        XCTAssertEqual(value.requirePriorIdleMs, 30)
        XCTAssertEqual(value.layers, 0b10)
        XCTAssertTrue(value.slowRelease)
    }
}
