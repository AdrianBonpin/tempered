import XCTest
@testable import Tempered

/// The **offline** half of a document's validation: what a document can be refused for
/// without a keyboard to compare it against.
///
/// Two paths ask this one question, and the rules are pinned once, here, without a device:
///
/// - **Apply** (ticket 13) runs it before the whole-document check against the connected
///   keyboard. The order is the point: a document that is not self-consistent is not worth a
///   read, and a refusal here costs no frame at all.
/// - **Import** (ticket 14) runs it alone, because the file it reads is checked against
///   itself and nothing else ([ADR 0003](../../docs/adr/0003-profiles-stored-app-side.md)):
///   the keyboard's own answers are not asked for on that path, whatever else is connected.
///
/// Every test is a two-value question (a document, a list of issues), which is why the seam
/// is a pure function and why nothing here needs a session.
///
/// ## What is here is the union of both paths' rules
///
/// The two tickets wrote this seam independently and the merge kept one implementation: the
/// version, the layers (distinct, non-empty, one key count), the bindings (no negative
/// behaviour id), the combos (slots, chords, the client's two millisecond rails, layer
/// masks) and the runtime behaviours (slots, kind, config keys). Everything is checked
/// against the document's own parts and nothing else. That is a hard boundary: a binding's
/// `behavior_id` is a *device* fact, so whether a binding names a behaviour this keyboard has
/// cannot be answered here — `KeymapArchiveValidator` answers it at apply time, against the
/// keyboard's own list.
final class KeymapArchiveStructureTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    /// Two layers of three keys, no combos, no runtime behaviours: the smallest document
    /// that is a whole keymap.
    private func wellFormed() -> KeymapArchive {
        KeymapArchiveFixtures.archive()
    }

    /// The document with exactly one part replaced.
    private func archive(
        layers: [KeymapArchive.Layer]? = nil,
        combos: [KeymapArchive.Combo]? = nil,
        customBehaviours: [KeymapArchive.CustomBehaviour]? = nil
    ) -> KeymapArchive {
        KeymapArchiveFixtures.archive(
            layers: layers,
            combos: combos,
            customBehaviours: customBehaviours
        )
    }

    // MARK: - A self-consistent document is not refused offline

    /// The two layers agree on their key count, nothing is listed twice and no chord names
    /// a key position the document does not have — so the offline check licenses it, and
    /// only the keyboard can say anything more.
    func testASelfConsistentDocumentHasNoStructuralIssues() {
        XCTAssertEqual(KeymapArchiveStructure.issues(in: wellFormed()), [])
    }

    /// The document Export writes for a fixture keyboard — two layers of three keys — is
    /// structurally sound, whichever path asks.
    ///
    /// The pin that matters: everything below is a *deliberate* break of this document, so a
    /// rule that refuses something a keyboard actually exports would fail here first.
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

    /// The same layer listed twice, from the apply side's spelling of the rule.
    func testALayerListedTwiceIsRefused() {
        let layer = KeymapArchiveFixtures.layer(id: 0, name: "KEY")
        let document = archive(layers: [layer, layer])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(issues.map(\.item), [.layer(id: 0, name: "KEY")])
        XCTAssertTrue(
            issues[0].message.contains("twice"),
            "the refusal says what is wrong: \(issues[0].message)"
        )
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

    /// The same rule, with the count the other way round, and named as the number that
    /// disagreed.
    func testLayersThatDisagreeOnTheirKeyCountAreRefused() {
        let document = archive(layers: [
            KeymapArchiveFixtures.layer(id: 0, name: "KEY", bindingCount: 3),
            KeymapArchiveFixtures.layer(id: 1, name: "CTL", bindingCount: 2),
        ])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(issues.count, 1, issues.map(\.summary).joined(separator: "\n"))
        XCTAssertEqual(issues.first?.item, .layer(id: 1, name: "CTL"))
        XCTAssertTrue(
            issues.first?.message.contains("2") == true,
            "the refusal names the number that disagreed: \(issues.first?.message ?? "nil")"
        )
        XCTAssertTrue(issues.first?.message.contains("3") == true)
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

    // MARK: - The version, first

    /// A document at a version this build does not read is refused whole, naming the
    /// version it found — the same rule the decoder makes, restated where a document that
    /// did not come from bytes (a stored payload) is checked.
    func testADocumentAtAnotherVersionIsRefusedNamingIt() {
        let current = wellFormed()
        let future = KeymapArchive(
            schemaVersion: KeymapArchive.schemaVersion + 1,
            device: current.device,
            physicalLayout: current.physicalLayout,
            layers: current.layers,
            combos: current.combos,
            customBehaviours: current.customBehaviours
        )

        let issues = KeymapArchiveStructure.issues(in: future)

        XCTAssertEqual(issues.map(\.item), [.document])
        XCTAssertTrue(
            issues[0].message.contains("\(KeymapArchive.schemaVersion + 1)"),
            "the refusal names the version it found: \(issues[0].message)"
        )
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

    /// The same rule from the apply side's spelling: a position the document's layers do not
    /// have is a chord on a keyboard this document is not.
    func testAComboNamingAKeyPositionTheDocumentDoesNotHaveIsRefused() {
        let document = archive(combos: [KeymapArchiveFixtures.combo(index: 0, keyPositions: [0, 9])])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 0)])
        XCTAssertTrue(
            issues[0].message.contains("9"),
            "the refusal names the position: \(issues[0].message)"
        )
    }

    /// A combo that names no positions at all is not a chord: nothing would make it fire.
    ///
    /// It is refused here, offline, and the Combos form's own rule refuses it at apply time
    /// too (`ComboValidation.chordIssues`) — one refusal, stated where a file can be
    /// read without a keyboard, so a document carrying a chord that can never fire is not
    /// stored in the first place.
    func testAComboWithNoPositionsIsRefused() {
        let document = archive(combos: [KeymapArchiveFixtures.combo(index: 0, keyPositions: [])])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 0)])
        XCTAssertTrue(
            issues[0].message.contains("no key positions"),
            "the refusal says the chord is empty: \(issues[0].message)"
        )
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

    /// The same rule at a slot that is not the first, so the pin is the slot's identity
    /// rather than the list's order.
    func testAComboSlotListedTwiceIsRefusedNamingTheSlot() {
        let combo = KeymapArchiveFixtures.combo(index: 3)
        let document = archive(combos: [combo, combo])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 3)])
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

    /// A binding's behaviour id is a device fact, and this check never speaks about one —
    /// otherwise a stored Profile taken from the Temper would be refused offline for naming
    /// a behaviour no document describes (every built-in is one).
    func testBehaviourIDsOfBindingsAreNotThisChecksBusiness() {
        let layer = KeymapArchive.Layer(
            id: 0,
            name: "KEY",
            bindings: [
                KeymapArchive.Binding(behaviorID: 9999, param1: 0, param2: 0),
                KeymapArchiveFixtures.none,
                KeymapArchiveFixtures.none,
            ]
        )
        let document = archive(layers: [
            layer,
            KeymapArchiveFixtures.layer(id: 1, name: "CTL"),
        ])

        XCTAssertEqual(
            KeymapArchiveStructure.issues(in: document),
            [],
            "a behaviour id is the keyboard's to confirm, at apply time"
        )
    }

    // MARK: - Runtime behaviours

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

    /// The same rule from the apply side's spelling.
    func testARuntimeBehaviourListedTwiceIsRefused() {
        let behaviour = KeymapArchiveFixtures.holdTap()
        let document = archive(customBehaviours: [behaviour, behaviour])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(
            issues.map(\.item),
            [.customBehaviour(id: behaviour.id, kind: behaviour.kind, name: behaviour.displayName)]
        )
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
