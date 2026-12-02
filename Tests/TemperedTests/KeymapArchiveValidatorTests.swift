import XCTest
@testable import Tempered

/// The whole-document check Import runs before it writes anything: every refusal names
/// the item it is about, and a document that demands surface the connected keyboard does
/// not have is refused whole.
///
/// The devices here are `KeymapArchiveDevice` values, built by hand — that is the point
/// of the seam: "is this document applyable to this keyboard" is a question about two
/// values, so a test can ask it about a keyboard no demo persona offers (a pool with no
/// sticky-key slots, a keymap with 4 keys per layer) without inventing a transport.
final class KeymapArchiveValidatorTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - The licence to write

    func testADocumentThatFitsItsOwnKeyboardHasNoIssues() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            combos: [KeymapArchiveFixtures.combo()],
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )

        XCTAssertEqual(KeymapArchiveValidator.issues(in: document, against: device), [])
    }

    // MARK: - Capabilities: a fork-only surface on a stock keyboard

    func testAStockKeyboardRefusesADocumentWithCombos() {
        let device = KeymapArchiveFixtures.device(supportsCombos: false)
        let document = KeymapArchiveFixtures.archive(
            device: device,
            combos: [KeymapArchiveFixtures.combo(index: 4)]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 4)], "the refusal names the slot it is about")
        XCTAssertTrue(issues[0].message.contains("RPC_NOT_FOUND"), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("does not implement combos"), issues[0].message)
    }

    func testAStockKeyboardRefusesADocumentWithRuntimeBehaviours() {
        let device = KeymapArchiveFixtures.device(supportsCustomBehaviours: false)
        let document = KeymapArchiveFixtures.archive(
            device: device,
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [
            .customBehaviour(id: KeymapArchiveFixtures.firstPoolID, kind: "hold-tap", name: "Home Row"),
        ])
        XCTAssertTrue(issues[0].message.contains("RPC_NOT_FOUND"), issues[0].message)
    }

    /// A keyboard with no combos or behaviours to describe is fine as long as the document
    /// asks it for nothing: the refusals are about what the document demands, not about what
    /// the keyboard lacks.
    func testAStockKeyboardAcceptsADocumentWithOnlyABinding() {
        let device = KeymapArchiveFixtures.device(
            supportsCombos: false,
            supportsCustomBehaviours: false,
            behaviourPoolTotal: 0,
            behaviourIDs: TemperBehaviour.allCases.map(\.localID)
        )
        let document = KeymapArchiveFixtures.archive(device: device)
            .replacingFirstBinding(with: KeymapArchiveFixtures.none)

        XCTAssertEqual(KeymapArchiveValidator.issues(in: document, against: device), [])
    }

    // MARK: - Limits: the combo pool

    func testAComboBeyondThePoolIsRefused() {
        let device = KeymapArchiveFixtures.device(
            combos: ComboPool(slots: [], capacity: 8, maxKeysPerCombo: 4)
        )
        let document = KeymapArchiveFixtures.archive(
            device: device,
            combos: [KeymapArchiveFixtures.combo(index: 9)]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 9)])
        XCTAssertTrue(issues[0].message.contains("8 slots"), issues[0].message)
    }

    func testAChordWiderThanTheKeyboardTakesIsRefused() {
        let device = KeymapArchiveFixtures.device(
            combos: ComboPool(slots: [], capacity: 64, maxKeysPerCombo: 2)
        )
        let document = KeymapArchiveFixtures.archive(
            device: device,
            combos: [KeymapArchiveFixtures.combo(keyPositions: [0, 1, 2])]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 0)])
        XCTAssertTrue(issues[0].message.contains("at most 2 keys"), issues[0].message)
    }

    func testAComboNamingALayerTheKeymapDoesNotHaveIsRefused() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            combos: [KeymapArchiveFixtures.combo(layers: 0b1000)]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 0)])
        XCTAssertTrue(issues[0].message.contains("layers this keyboard does not have"), issues[0].message)
    }

    func testAComboWindowOutsideTheClientRailsIsRefused() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            combos: [KeymapArchiveFixtures.combo(timeoutMs: 90_000)]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 0)])
        XCTAssertTrue(issues[0].message.contains("chord window"), issues[0].message)
    }

    func testASlotTheDocumentListsTwiceIsRefused() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            combos: [KeymapArchiveFixtures.combo(index: 2), KeymapArchiveFixtures.combo(index: 2)]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 2)])
        XCTAssertTrue(issues[0].message.contains("twice"), issues[0].message)
    }

    // MARK: - Limits: the keymap

    func testALayerTheKeyboardDoesNotHaveIsRefusedNamingItsLayers() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            layers: [KeymapArchiveFixtures.layer(id: 5, name: "EXT")]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.layer(id: 5, name: "EXT")])
        XCTAssertTrue(issues[0].message.contains("no layer 5"), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("layer 0 (KEY), layer 1 (CTL)"), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("does not create layers"), issues[0].message)
    }

    func testALayerWithADifferentKeyCountIsRefused() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            layers: [KeymapArchiveFixtures.layer(id: 0, name: "KEY", bindingCount: 4)]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.layer(id: 0, name: "KEY")])
        XCTAssertTrue(issues[0].message.contains("3 key positions"), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("4"), issues[0].message)
    }

    func testALayerCalledSomethingElseIsRefused() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            layers: [KeymapArchiveFixtures.layer(id: 0, name: "BASE")]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.layer(id: 0, name: "BASE")])
        XCTAssertTrue(issues[0].message.contains("\"BASE\""), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("\"KEY\""), issues[0].message)
    }

    func testABindingNamingABehaviourTheKeyboardDoesNotReportIsRefused() {
        let device = KeymapArchiveFixtures.device()
        var document = KeymapArchiveFixtures.archive(device: device)
        document = document.replacingBinding(
            at: 1,
            with: KeymapArchive.Binding(behaviorID: 9_999, param1: 0, param2: 0)
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [.binding(layerID: 0, layerName: "KEY", position: 1)])
        XCTAssertTrue(issues[0].message.contains("9999"), issues[0].message)
    }

    /// A binding that fires a runtime behaviour the **document** creates is legal: the
    /// behaviour is about to exist, and its id is the pool slot the document names.
    func testABindingNamingADocumentRuntimeBehaviourIsAccepted() {
        let device = KeymapArchiveFixtures.device()
        var document = KeymapArchiveFixtures.archive(
            device: device,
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

        XCTAssertEqual(KeymapArchiveValidator.issues(in: document, against: device), [])
    }

    // MARK: - Limits: the runtime-behaviour pool

    func testABehaviourKindThePoolDoesNotHoldIsRefused() {
        let device = KeymapArchiveFixtures.device()
        let macro = KeymapArchive.CustomBehaviour(
            id: KeymapArchiveFixtures.firstPoolID,
            kind: "macro",
            displayName: "Typing",
            config: []
        )
        let document = KeymapArchiveFixtures.archive(device: device, customBehaviours: [macro])

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [
            .customBehaviour(id: KeymapArchiveFixtures.firstPoolID, kind: "macro", name: "Typing"),
        ])
        XCTAssertTrue(issues[0].message.contains("holds no macro slots"), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("hold-tap"), issues[0].message)
    }

    func testMoreBehavioursThanTheKindHoldsIsRefused() {
        let device = KeymapArchiveFixtures.device()
        // Four sticky-key slots exist; the document creates five.
        let document = KeymapArchiveFixtures.archive(
            device: device,
            customBehaviours: (0..<5).map { index in
                KeymapArchiveFixtures.stickyKey(
                    id: KeymapArchiveFixtures.firstPoolID + 8 + UInt32(index),
                    name: "Sticky \(index)"
                )
            }
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues[0].message.contains("creates 5 sticky-key"), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("4 sticky-key slot(s) free"), issues[0].message)
    }

    func testABehaviourIdThatHoldsAnotherKindIsRefused() {
        let device = KeymapArchiveFixtures.device(
            claimedBehaviours: [KeymapArchiveFixtures.stickyKey(id: KeymapArchiveFixtures.firstPoolID)]
        )
        let document = KeymapArchiveFixtures.archive(
            device: device,
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [
            .customBehaviour(id: KeymapArchiveFixtures.firstPoolID, kind: "hold-tap", name: "Home Row"),
        ])
        XCTAssertTrue(issues[0].message.contains("holds a sticky-key"), issues[0].message)
    }

    func testAConfigValueOutsideTheKeyboardsSchemaIsRefusedWithTheFormsOwnSentence() {
        let device = KeymapArchiveFixtures.device(
            behaviourForms: ["hold-tap": KeymapArchiveFixtures.holdTapForm]
        )
        let document = KeymapArchiveFixtures.archive(
            device: device,
            customBehaviours: [
                KeymapArchiveFixtures.holdTap(config: [
                    KeymapArchiveFixtures.field("tapping_term_ms", .integer(9_000)),
                ]),
            ]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.map(\.item), [
            .customBehaviour(id: KeymapArchiveFixtures.firstPoolID, kind: "hold-tap", name: "Home Row"),
        ])
        XCTAssertEqual(issues[0].message, "Tapping term (ms) must be at most 5000.")
    }

    func testAConfigFieldTheKeyboardsSchemaDoesNotHaveIsRefused() {
        let device = KeymapArchiveFixtures.device(
            behaviourForms: ["hold-tap": KeymapArchiveFixtures.holdTapForm]
        )
        let document = KeymapArchiveFixtures.archive(
            device: device,
            customBehaviours: [
                KeymapArchiveFixtures.holdTap(config: [
                    KeymapArchiveFixtures.field("warp_speed", .integer(1)),
                ]),
            ]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues[0].message.contains("warp_speed"), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("tapping_term_ms"), issues[0].message)
    }

    /// With no claimed instance of the kind the keyboard reports no schema, so only a value's
    /// shape can be judged — and the one capacity the wire itself imposes is still judged.
    func testWithNoReportedSchemaAValueIsStillCheckedForShape() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            customBehaviours: [
                KeymapArchiveFixtures.holdTap(config: [
                    KeymapArchiveFixtures.field(
                        "hold_trigger_key_positions",
                        .keyPositions((0..<33).map(UInt32.init))
                    ),
                ]),
            ]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues[0].message.contains("33 key positions"), issues[0].message)
        XCTAssertTrue(issues[0].message.contains("at most 32"), issues[0].message)
    }

    func testTheSameConfigKeyTwiceIsRefused() {
        let device = KeymapArchiveFixtures.device()
        let document = KeymapArchiveFixtures.archive(
            device: device,
            customBehaviours: [
                KeymapArchiveFixtures.holdTap(config: [
                    KeymapArchiveFixtures.field("tapping_term_ms", .integer(200)),
                    KeymapArchiveFixtures.field("tapping_term_ms", .integer(300)),
                ]),
            ]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues[0].message.contains("twice"), issues[0].message)
    }

    /// The whole document, not the first problem: a person holding a file needs the list, not
    /// one item per attempt.
    func testEveryRefusalIsReportedNotJustTheFirst() {
        let device = KeymapArchiveFixtures.device(
            combos: ComboPool(slots: [], capacity: 8, maxKeysPerCombo: 4)
        )
        let document = KeymapArchiveFixtures.archive(
            device: device,
            layers: [KeymapArchiveFixtures.layer(id: 7, name: "GONE")],
            combos: [KeymapArchiveFixtures.combo(index: 60), KeymapArchiveFixtures.combo(index: 61)],
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )

        let issues = KeymapArchiveValidator.issues(in: document, against: device)

        XCTAssertEqual(issues.count, 3, "the layer, and one per out-of-range slot")
        XCTAssertEqual(issues[0].item, .layer(id: 7, name: "GONE"))
        XCTAssertEqual(issues[1].item, .combo(index: 60))
        XCTAssertEqual(issues[2].item, .combo(index: 61))
    }
}

// MARK: - Small document edits, spelled out

extension KeymapArchive {
    /// The same document with one layer's binding replaced, for a test that wants to break
    /// exactly one thing.
    func replacingBinding(at position: Int, with binding: Binding) -> KeymapArchive {
        KeymapArchive(
            device: device,
            physicalLayout: physicalLayout,
            layers: layers.enumerated().map { index, layer in
                guard index == 0, layer.bindings.indices.contains(position) else { return layer }
                var bindings = layer.bindings
                bindings[position] = binding
                return Layer(id: layer.id, name: layer.name, bindings: bindings)
            },
            combos: combos,
            customBehaviours: customBehaviours
        )
    }

    /// The same document with its first binding replaced.
    func replacingFirstBinding(with binding: Binding) -> KeymapArchive {
        replacingBinding(at: 0, with: binding)
    }
}
