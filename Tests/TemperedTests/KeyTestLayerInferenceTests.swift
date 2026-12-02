import XCTest
@testable import Tempered

/// The inferred layer: which layer the test *believes* is on, from what was pressed.
///
/// The wire protocol carries no active-layer notification (ADR 0004), so the layer a
/// press landed on has to be inferred. The one honest source is the press itself: a
/// usage that only one layer binds could not have been produced by any other layer.
/// Every expectation below is written against a keymap spelled in the test:
///
/// | layer | key 0 | key 1 |
/// | --- | --- | --- |
/// | KEY | `&kp A` | `&lt 2 TAB` |
/// | NAV | `&kp B` | `&trans` |
/// | NUM | `&kp C` | `&none` |
final class KeyTestLayerInferenceTests: XCTestCase {
    private static let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
        1: BehaviourDescriptor(id: 1, displayName: "None", parameterKinds: []),
        2: BehaviourDescriptor(id: 2, displayName: "Transparent", parameterKinds: []),
        3: BehaviourDescriptor(id: 3, displayName: "Momentary Layer", parameterKinds: [.layer]),
        6: BehaviourDescriptor(id: 6, displayName: "Layer Tap", parameterKinds: [.layer, .usage]),
    ]

    private func usage(_ page: UInt32, _ id: UInt32) -> UInt32 {
        HIDUsage.usage(page: page, id: id)
    }

    private func keyPress(_ usage: UInt32) -> BindingValue {
        BindingValue(behaviorID: 0, param1: usage, param2: 0)
    }

    private var transparent: BindingValue { BindingValue(behaviorID: 2, param1: 0, param2: 0) }
    private var none: BindingValue { BindingValue(behaviorID: 1, param1: 0, param2: 0) }

    /// `&lt 2 TAB` — the Temper's own layer-tap shape.
    private var layerTapNAV: BindingValue {
        BindingValue(behaviorID: 6, param1: 2, param2: usage(HIDUsage.keyboardPage, 0x2B))
    }

    private func index() -> KeyTestBindingIndex {
        KeymapDocument(
            layers: [
                KeymapLayer(id: 0, name: "KEY", bindings: [keyPress(usage(HIDUsage.keyboardPage, 0x04)), layerTapNAV]),
                KeymapLayer(id: 2, name: "NAV", bindings: [keyPress(usage(HIDUsage.keyboardPage, 0x05)), transparent]),
                KeymapLayer(id: 4, name: "NUM", bindings: [keyPress(usage(HIDUsage.keyboardPage, 0x06)), none]),
            ],
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Test Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: Self.behaviours,
            modifierDisplay: .appDefault
        ).keyTestBindings
    }

    private func a() -> KeyTestUsage { KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04) }
    private func b() -> KeyTestUsage { KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x05) }
    private func c() -> KeyTestUsage { KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x06) }

    // MARK: - Nothing pressed

    /// With nothing pressed the canvas shows the layer the person pinned — nothing is
    /// inferred, and the surface does not claim otherwise.
    func testWithNothingPressedThePinnedLayerIsShownAndNothingIsInferred() {
        let choice = KeyTestLayerChoice.resolve(pressed: [], index: index(), pinned: 2)

        XCTAssertEqual(choice.view.layerID, 2)
        XCTAssertEqual(choice.view.layerName, "NAV")
        XCTAssertFalse(choice.view.isInferred)
        XCTAssertNil(choice.view.reason)
        XCTAssertNil(choice.ambiguityNote)
        XCTAssertTrue(choice.view.holders.isEmpty)
    }

    /// A key pressed whose binding is on the layer already on screen needs no
    /// inference at all: the glow lands where the person is looking.
    func testAPressOnThePinnedLayerInfersNothing() {
        let choice = KeyTestLayerChoice.resolve(pressed: [b()], index: index(), pinned: 2)

        XCTAssertEqual(choice.view.layerID, 2)
        XCTAssertFalse(choice.view.isInferred)
        XCTAssertNil(choice.ambiguityNote)
    }

    // MARK: - Criterion 4: the layer switches, labelled as inferred

    /// A usage only NAV binds cannot have come from KEY, so NAV is on — and the
    /// surface says the layer it is showing is inferred.
    func testAPressOnlyOneLayerBindsSwitchesToThatLayerAsInferred() {
        let choice = KeyTestLayerChoice.resolve(pressed: [c()], index: index(), pinned: 0)

        XCTAssertEqual(choice.view.layerID, 4)
        XCTAssertEqual(choice.view.layerName, "NUM")
        XCTAssertTrue(choice.view.isInferred)
        let reason = choice.view.reason ?? ""
        XCTAssertTrue(reason.contains("NUM"), reason)
        XCTAssertTrue(reason.lowercased().contains("inferred"), reason)
    }

    /// The label is a label, not a hint: anything that draws the layer says it is
    /// inferred, in one word that a test can pin.
    func testTheInferredLayerLabelSaysItIsInferred() {
        let choice = KeyTestLayerChoice.resolve(pressed: [c()], index: index(), pinned: 0)
        XCTAssertEqual(choice.view.label, "NUM — inferred")
    }

    /// The reason names the key that holds the layer open, reusing ticket 07's
    /// derivation: `&lt 2 TAB` on KEY is the key that makes NAV possible, so the
    /// sentence says so instead of leaving "inferred" unexplained.
    func testTheInferredLayerNamesTheLayerKeyThatHoldsItOpen() {
        let choice = KeyTestLayerChoice.resolve(pressed: [b()], index: index(), pinned: 0)

        XCTAssertEqual(choice.view.layerID, 2)
        XCTAssertTrue(choice.view.isInferred)
        XCTAssertEqual(choice.view.holders.map(\.position), [1], "KEY's key 1 is `&lt 2`, which holds NAV open")
        let reason = choice.view.reason ?? ""
        XCTAssertTrue(reason.contains("Key 1"), reason)
        XCTAssertTrue(reason.contains("NAV"), reason)
    }

    // MARK: - Honest ambiguity

    /// Two layers could have produced the press and the pinned one produces neither:
    /// the surface stays where it is and names both rather than choosing.
    func testAPressTwoOtherLayersBindIsReportedAsAmbiguousRatherThanChosen() {
        var document = KeymapDocument(
            layers: [
                KeymapLayer(id: 0, name: "KEY", bindings: [keyPress(usage(HIDUsage.keyboardPage, 0x07))]),
                KeymapLayer(id: 2, name: "NAV", bindings: [keyPress(usage(HIDUsage.keyboardPage, 0x05))]),
                KeymapLayer(id: 4, name: "NUM", bindings: [keyPress(usage(HIDUsage.keyboardPage, 0x05))]),
            ],
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Test Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: Self.behaviours,
            modifierDisplay: .appDefault
        )
        document = document.replacingBehaviours(Self.behaviours)

        let choice = KeyTestLayerChoice.resolve(pressed: [b()], index: document.keyTestBindings, pinned: 0)

        XCTAssertEqual(choice.view.layerID, 0, "the pinned layer stays: choosing would be a guess")
        XCTAssertFalse(choice.view.isInferred)
        let note = choice.ambiguityNote ?? ""
        XCTAssertTrue(note.contains("NAV"), note)
        XCTAssertTrue(note.contains("NUM"), note)
    }

    /// A press on an already-inferred layer keeps it: `A` cannot be pressed on NUM, so
    /// holding a new layer does not make the surface forget what it saw.
    func testTwoPressesResolvingOnTheSameLayerKeepItInferred() {
        let choice = KeyTestLayerChoice.resolve(pressed: [b(), c()], index: index(), pinned: 0)
        XCTAssertEqual(choice.view.layerID, 2, "the first layer that explains a press wins, in press order")
        XCTAssertTrue(choice.view.isInferred)
    }
}
