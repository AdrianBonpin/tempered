import XCTest
@testable import Tempered

/// The **offline** half of Import's validation: what can be said about a document with no
/// keyboard in front of it.
///
/// The device validator (`KeymapArchiveValidator`) asks "does this fit *this* keyboard";
/// this one asks "is this one keymap at all" — duplicate layer ids, layers that disagree on
/// how many key positions a keymap has, a combo whose positions are off the keymap it
/// describes, a behaviour reference no document could resolve. It is the mode an import
/// into the Profiles list runs with no keyboard connected, so it has to refuse the
/// impossible without pretending to have checked the possible: nothing here claims a
/// document will apply — that is what `KeymapArchiveValidator` is for, at apply time.
///
/// Every test is a two-value question (a document, a list of issues), which is why the
/// seam is a pure function and why nothing here needs a session.
final class KeymapArchiveStructureTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The document Export writes for a fixture keyboard — two layers of three keys, one
    /// combo, one runtime behaviour — is structurally sound.
    ///
    /// The pin that matters: everything below is a *deliberate* break of this document, so
    /// a rule that refuses something a keyboard actually exports would fail here first.
    func testADocumentFromAKeyboardHasNoStructuralIssues() {
        XCTAssertEqual(KeymapArchiveStructure.issues(in: KeymapArchiveFixtures.archive()), [])
    }

    // MARK: - Layers

    /// A keymap with no layers describes nothing: there is no key to bind and no layer id
    /// to write, so it is refused against the document itself.
    func testADocumentWithNoLayersIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(layers: [], combos: [])
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .document)
        XCTAssertTrue(issues.first?.message.contains("no layers") ?? false, issues.first?.message ?? "")
    }

    /// Two layers with one id is not a keymap: `set_layer_binding` addresses a layer by id,
    /// so the document would name one layer twice and the second would silently win.
    func testADuplicateLayerIDIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                layers: [
                    KeymapArchiveFixtures.layer(id: 0, name: "KEY"),
                    KeymapArchiveFixtures.layer(id: 0, name: "CTL"),
                ],
                combos: []
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .layer(id: 0, name: "CTL"))
        XCTAssertTrue(issues.first?.message.contains("twice") ?? false, issues.first?.message ?? "")
    }

    /// One binding per key position means every layer of one keymap has the same number of
    /// them. Layers that disagree were written against two different Physical Layouts, and
    /// there is no keyboard they both describe.
    func testLayersThatDisagreeOnKeyCountsAreRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                layers: [
                    KeymapArchiveFixtures.layer(id: 0, name: "KEY", bindingCount: 3),
                    KeymapArchiveFixtures.layer(id: 1, name: "CTL", bindingCount: 4),
                ],
                combos: []
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .layer(id: 1, name: "CTL"))
        let message = issues.first?.message ?? ""
        XCTAssertTrue(message.contains("3"), message)
        XCTAssertTrue(message.contains("4"), message)
        XCTAssertTrue(message.contains("key position"), message)
    }

    /// A layer with no keys is not an empty layer, it is a layer that binds nothing — a
    /// keymap with no key positions on it.
    func testALayerWithNoKeyPositionsIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                layers: [KeymapArchiveFixtures.layer(id: 0, name: "KEY", bindingCount: 0)],
                combos: []
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .layer(id: 0, name: "KEY"))
        XCTAssertTrue(issues.first?.message.contains("no key positions") ?? false, issues.first?.message ?? "")
    }

    // MARK: - Key positions a combo names

    /// A chord is a set of key positions on the keymap the document describes; a position
    /// past the last key is a chord no key can complete.
    func testAComboKeyPositionOutsideTheKeymapIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                combos: [KeymapArchiveFixtures.combo(keyPositions: [0, 9])]
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .combo(index: 0))
        XCTAssertTrue(issues.first?.message.contains("9") ?? false, issues.first?.message ?? "")
    }

    /// The layer mask is a reference to the document's own layers: a set bit for a layer the
    /// document does not hold is a combo that could never fire.
    func testAComboLayerMaskNamingALayerTheDocumentLacksIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                combos: [KeymapArchiveFixtures.combo(layers: ComboBounds.mask(ofLayer: 5))]
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .combo(index: 0))
        XCTAssertTrue(issues.first?.message.contains("5") ?? false, issues.first?.message ?? "")
    }

    /// A combo's slot is its identity, so a slot listed twice is two combos in one slot and
    /// the second write would silently replace the first.
    func testAComboSlotListedTwiceIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                combos: [KeymapArchiveFixtures.combo(index: 0), KeymapArchiveFixtures.combo(index: 0)]
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .combo(index: 0))
        XCTAssertTrue(issues.first?.message.contains("twice") ?? false, issues.first?.message ?? "")
    }

    /// The chord window is a client-owned rail (`ComboBounds`), not a firmware check: a
    /// document carrying a nonsense window is refused before it is stored, for the same
    /// reason the Combos form refuses to save one.
    func testAComboWithANonsenseChordWindowIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(combos: [KeymapArchiveFixtures.combo(timeoutMs: 9000)])
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .combo(index: 0))
        XCTAssertTrue(issues.first?.message.contains("9000") ?? false, issues.first?.message ?? "")
    }

    /// The wire's key-position array is a fixed 16 slots (`ComboBounds.wireKeyPositionCapacity`),
    /// so a wider chord cannot be encoded — the frame would be refused by the RPC layer, not by
    /// the keyboard, and only after the Profile had been stored.
    func testAChordWiderThanTheWireCarriesIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                layers: [
                    KeymapArchiveFixtures.layer(id: 0, name: "KEY", bindingCount: 20),
                    KeymapArchiveFixtures.layer(id: 1, name: "CTL", bindingCount: 20),
                ],
                combos: [KeymapArchiveFixtures.combo(keyPositions: Array(0..<17))]
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .combo(index: 0))
        XCTAssertTrue(issues.first?.message.contains("16") ?? false, issues.first?.message ?? "")
    }

    // MARK: - Behaviour references

    /// A behaviour id is a `uint32` on the wire (`set_layer_binding`), so a document naming
    /// a negative one names a behaviour that cannot exist: the reference is not resolvable by
    /// this document or by any keyboard.
    func testABindingNamingANegativeBehaviourIsRefused() {
        let layer = KeymapArchive.Layer(
            id: 0,
            name: "KEY",
            bindings: [
                KeymapArchive.Binding(behaviorID: -3, param1: 0, param2: 0),
                KeymapArchiveFixtures.none,
                KeymapArchiveFixtures.none,
            ]
        )
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(layers: [layer], combos: [])
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .binding(layerID: 0, layerName: "KEY", position: 0))
        XCTAssertTrue(issues.first?.message.contains("−3") ?? false, issues.first?.message ?? "")
    }

    /// A combo fires a behaviour too, and the same rule applies to its binding.
    func testAComboNamingANegativeBehaviourIsRefused() {
        let combo = KeymapArchive.Combo(
            index: 0,
            keyPositions: [0, 1],
            binding: KeymapArchive.Binding(behaviorID: -1, param1: 0, param2: 0),
            layers: 0,
            timeoutMs: 50,
            requirePriorIdleMs: 0,
            slowRelease: false
        )
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(combos: [combo])
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issues.first?.item, .combo(index: 0))
    }

    /// A runtime behaviour's slot is its identity, so two behaviours in one slot is a pool
    /// that cannot be created — `add_custom_behavior` hands out one occupant per slot.
    func testACustomBehaviourListedTwiceIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                customBehaviours: [
                    KeymapArchiveFixtures.holdTap(id: 15, name: "Home Row"),
                    KeymapArchiveFixtures.holdTap(id: 15, name: "Other Tap"),
                ]
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(
            issues.first?.item,
            .customBehaviour(id: 15, kind: TemperCustomBehaviourKind.holdTap.rawValue, name: "Other Tap")
        )
        XCTAssertTrue(issues.first?.message.contains("twice") ?? false, issues.first?.message ?? "")
    }

    /// The firmware matches a config field by key, so two entries for one key is one write
    /// and one silent drop — the document would not survive its own round trip.
    func testADuplicateConfigKeyIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                customBehaviours: [
                    KeymapArchiveFixtures.holdTap(config: [
                        KeymapArchiveFixtures.field("tapping_term_ms", .integer(200)),
                        KeymapArchiveFixtures.field("tapping_term_ms", .integer(250)),
                    ])
                ]
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues.first?.item.label.contains("hold-tap") ?? false, issues.first?.summary ?? "")
        XCTAssertTrue(issues.first?.message.contains("tapping_term_ms") ?? false, issues.first?.message ?? "")
    }

    /// A config field with no key cannot be matched to anything, so it is not a field.
    func testAConfigFieldWithNoKeyIsRefused() {
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                customBehaviours: [KeymapArchiveFixtures.holdTap(config: [KeymapArchiveFixtures.field("", .integer(1))])]
            )
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues.first?.message.contains("no key") ?? false, issues.first?.message ?? "")
    }

    /// A behaviour kind is what the keyboard's pool partitions on; a behaviour with no kind
    /// belongs to no part of any pool.
    func testACustomBehaviourWithNoKindIsRefused() {
        let behaviour = KeymapArchive.CustomBehaviour(id: 15, kind: "", displayName: "Nameless", config: [])
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(customBehaviours: [behaviour])
        )

        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues.first?.message.contains("kind") ?? false, issues.first?.message ?? "")
    }

    // MARK: - Reading order, and more than one reason

    /// More than one thing wrong is more than one reason: the refusal is the whole list, so a
    /// person fixing a file is not sent round the loop once per problem.
    func testEveryProblemIsReportedInReadingOrder() {
        let layer = KeymapArchive.Layer(
            id: 0,
            name: "KEY",
            bindings: [
                KeymapArchive.Binding(behaviorID: -1, param1: 0, param2: 0),
                KeymapArchiveFixtures.none,
                KeymapArchiveFixtures.none,
            ]
        )
        let issues = KeymapArchiveStructure.issues(
            in: KeymapArchiveFixtures.archive(
                layers: [layer, KeymapArchiveFixtures.layer(id: 1, name: "CTL", bindingCount: 4)],
                combos: [KeymapArchiveFixtures.combo(index: 0), KeymapArchiveFixtures.combo(index: 0)]
            )
        )

        XCTAssertEqual(issues.count, 3, issues.map(\.summary).joined(separator: " | "))
        XCTAssertEqual(issues[0].item, .layer(id: 1, name: "CTL"), "layers first")
        XCTAssertEqual(issues[1].item, .binding(layerID: 0, layerName: "KEY", position: 0), "then bindings")
        XCTAssertEqual(issues[2].item, .combo(index: 0), "then combos")
        for issue in issues {
            XCTAssertFalse(issue.message.isEmpty)
            XCTAssertFalse(issue.summary.isEmpty)
        }
    }
}
