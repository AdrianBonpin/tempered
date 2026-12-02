import XCTest
@testable import Tempered

/// The **offline** half of the document's validation: what a document can be refused for
/// without a keyboard to compare it against.
///
/// Applying a Profile runs two checks in order — this one, then `KeymapArchiveValidator`
/// against the connected keyboard — and the order is the point: a document that is not
/// self-consistent is not worth a read, and a refusal here costs no frame at all. The same
/// check is what an offline import (ticket 14) has to rely on when there is no keyboard to
/// ask, so its rules are pinned here, without a device.
///
/// Everything is checked against the document's own parts and nothing else. That is a hard
/// boundary: a binding's `behavior_id` is a *device* fact, so whether a binding names a
/// behaviour this keyboard has cannot be answered here — `KeymapArchiveValidator` answers
/// it at apply time, against the keyboard's own list.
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

    // MARK: - Criterion 1: a self-consistent document is not refused offline

    /// The two layers agree on their key count, nothing is listed twice and no chord names
    /// a key position the document does not have — so the offline check licenses it, and
    /// only the keyboard can say anything more.
    func testASelfConsistentDocumentHasNoStructuralIssues() {
        XCTAssertEqual(KeymapArchiveStructure.issues(in: wellFormed()), [])
    }

    /// A document whose layers carry different key counts is the shape a wrong Physical
    /// Layout makes, and nothing on a keyboard can fix it.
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

    // MARK: - Criterion 2: nothing may be listed twice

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

    func testAComboSlotListedTwiceIsRefused() {
        let combo = KeymapArchiveFixtures.combo(index: 3)
        let document = archive(combos: [combo, combo])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 3)])
    }

    func testARuntimeBehaviourListedTwiceIsRefused() {
        let behaviour = KeymapArchiveFixtures.holdTap()
        let document = archive(customBehaviours: [behaviour, behaviour])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(
            issues.map(\.item),
            [.customBehaviour(id: behaviour.id, kind: behaviour.kind, name: behaviour.displayName)]
        )
    }

    // MARK: - Criterion 3: a chord names key positions the document has

    /// A chord is a list of key positions, and a position the document's layers do not have
    /// is a chord on a keyboard this document is not. Checked here because the document's
    /// own key count is all it takes.
    func testAComboNamingAKeyPositionTheDocumentDoesNotHaveIsRefused() {
        let document = archive(combos: [KeymapArchiveFixtures.combo(index: 0, keyPositions: [0, 9])])

        let issues = KeymapArchiveStructure.issues(in: document)

        XCTAssertEqual(issues.map(\.item), [.combo(index: 0)])
        XCTAssertTrue(
            issues[0].message.contains("9"),
            "the refusal names the position: \(issues[0].message)"
        )
    }

    /// A combo that names no positions at all is the Combos route's own refusal
    /// (`ComboValidation`), not this one: the shape is legal here, and the form's rules run
    /// when the two halves are compared.
    func testAComboWithNoPositionsIsLeftToTheFormsRules() {
        let document = archive(combos: [KeymapArchiveFixtures.combo(index: 0, keyPositions: [])])

        XCTAssertEqual(KeymapArchiveStructure.issues(in: document), [])
    }

    // MARK: - Criterion 4: the version, first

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

    // MARK: - The boundary: what it deliberately cannot answer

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
}
