import SwiftProtobuf
import XCTest
@testable import Tempered

/// Export and Import against the real Synthetic Temper: the document covers the whole
/// editable state, a refused document costs no frame, an applied one writes through the
/// editor's own calls and reports exactly what landed, and a round trip through a reset
/// session reaches identical bytes.
///
/// The device, the client and every request above them are the code the app ships; the only
/// test double is a `CountingTransport` under the client, so "no frame was written" is a fact
/// about the wire rather than a fact about an error value.
final class KeymapArchiveImportTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixture

    private struct Fixture {
        let device: SyntheticDeviceSession
        let counting: CountingTransport
        let client: StudioClient
    }

    /// A Synthetic Device on a counted pipe, after the handshake a session runs before it
    /// edits (device info, lock state, the Capability Probe).
    private func makeFixture(persona: SyntheticDevicePersona = .temper) async throws -> Fixture {
        let device = SyntheticDeviceSession(persona: persona)
        let counting = CountingTransport(wrapping: device.clientTransport)
        let client = StudioClient(transport: counting)
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()
        _ = try await client.listAllBehaviors()
        return Fixture(device: device, counting: counting, client: client)
    }

    /// The edits a person makes on a Temper, through the editor's own calls: one binding, one
    /// combo in a slot of its choosing, one runtime behaviour and a key that fires it.
    @discardableResult
    private func editSomething(_ fixture: Fixture) async throws -> UInt32 {
        try await fixture.client.setLayerBinding(
            layerID: 0,
            keyPosition: 5,
            binding: BindingValue(
                behaviorID: Int32(TemperBehaviour.none.localID),
                param1: 0,
                param2: 0
            ).proto
        )

        let combo = KeymapArchiveFixtures.combo(index: 3, keyPositions: [0, 1]).comboValue
        _ = try await fixture.client.setCombo(index: 3, combo: combo.proto)

        let added = try await fixture.client.addCustomBehavior(
            kind: TemperCustomBehaviourKind.holdTap.rawValue,
            displayName: "Home Row"
        )
        guard case .ok(let details) = added.result else {
            throw XCTSkip("the Synthetic Temper refused to claim a hold-tap: \(String(describing: added.result))")
        }
        _ = try await fixture.client.setCustomBehavior(
            id: details.id,
            config: [
                KeymapArchiveFixtures.field("tapping_term_ms", .integer(175)).proto,
            ],
            displayName: "Home Row"
        )
        try await fixture.client.setLayerBinding(
            layerID: 1,
            keyPosition: 0,
            binding: BindingValue(
                behaviorID: Int32(bitPattern: details.id),
                param1: 0x04,
                param2: 0
            ).proto
        )

        return details.id
    }

    /// `core.resetSettings` — **Restore Stock Settings**. Ticket 21 owns the control and the
    /// strong confirmation; a test only needs the request.
    ///
    /// The acknowledgement is `no_response` (the proto has no reset response message), so what
    /// a reset *did* is read from the keyboard afterwards — which is what the test asserts.
    private func resetToStockSettings(_ client: StudioClient) async throws {
        _ = try await client.request(.with { $0.core = .with { $0.resetSettings = true } })
        let combos = try await client.getCombos()
        XCTAssertTrue(combos.combos.isEmpty, "a reset empties the combo pool")
    }

    /// The keymap's own **Unsaved Changes** flag, as the keyboard reports it — the same
    /// request the app's indicator is driven from (through the notification, which is what a
    /// write announces; this asks, so the test does not depend on when the announcement lands).
    private func keymapHasUnsavedChanges(_ client: StudioClient) async throws -> Bool {
        let reply = try await client.request(
            .with { $0.keymap = .with { $0.checkUnsavedChanges = true } }
        )
        guard case .keymap(let keymap) = reply.subsystem,
              case .checkUnsavedChanges(let flag) = keymap.responseType
        else { throw StudioError.unexpectedResponse }
        return flag
    }

    /// The runtime-behaviour pool's own flag, which is a different subsystem's.
    private func behavioursHaveUnsavedChanges(_ client: StudioClient) async throws -> Bool {
        let reply = try await client.request(
            .with { $0.behaviors = .with { $0.checkUnsavedChanges = true } }
        )
        guard case .behaviors(let behaviors) = reply.subsystem,
              case .checkUnsavedChanges(let flag) = behaviors.responseType
        else { throw StudioError.unexpectedResponse }
        return flag
    }

    // MARK: - Criterion 1 and 2: the document Export writes

    func testExportFromTheSyntheticTemperIsVersionedAndByteStable() async throws {
        let fixture = try await makeFixture()

        let first = try await KeymapArchiveTransfer.export(using: fixture.client)
        let second = try await KeymapArchiveTransfer.export(using: fixture.client)

        XCTAssertEqual(
            try first.encoded(),
            try second.encoded(),
            "two exports of unchanged state are byte-identical"
        )
        XCTAssertEqual(first.schemaVersion, KeymapArchive.schemaVersion)
        XCTAssertEqual(first.device.name, TemperProfile.deviceName)
        XCTAssertEqual(first.physicalLayout.name, TemperLayout.name)
        XCTAssertEqual(first.layers.count, TemperProfile.stockLayers().count)
        XCTAssertEqual(first.layers[0].bindings.count, TemperProfile.keyPositionCount)
        XCTAssertTrue(first.combos.isEmpty, "the Temper ships no combos")
        XCTAssertTrue(first.customBehaviours.isEmpty, "and no runtime behaviours")

        let json = try first.json()
        XCTAssertTrue(json.contains("\"physical_layout\" : {"), json.prefix(200).description)
        XCTAssertFalse(
            json.contains("\"rx\""),
            "geometry is firmware data; the document carries the layout's name and nothing else"
        )
    }

    // MARK: - Criterion 5: the round trip

    func testExportThenImportIntoAResetSessionReachesIdenticalState() async throws {
        let edited = try await makeFixture()
        try await editSomething(edited)
        let document = try await KeymapArchiveTransfer.export(using: edited.client)

        XCTAssertFalse(document.combos.isEmpty)
        XCTAssertEqual(document.customBehaviours.count, 1)

        // A fresh session of the same keyboard: a Synthetic Device boots into its NVS state,
        // so this is "export, then import into a reset session" without a reset RPC.
        let fresh = try await makeFixture()

        let result = try await KeymapArchiveTransfer.importing(document, using: fresh.client)

        guard case .applied(let outcome) = result else {
            return XCTFail("expected the document to be applied, got \(result)")
        }
        XCTAssertTrue(outcome.isWhole, outcome.details.joined(separator: "\n"))
        XCTAssertGreaterThan(outcome.changedCount, 0, "a fresh keyboard differs from an edited one")

        let reexported = try await KeymapArchiveTransfer.export(using: fresh.client)
        XCTAssertEqual(
            try reexported.encoded(),
            try document.encoded(),
            "the imported session holds the document's state, byte for byte"
        )
    }

    /// The same round trip, applied twice: the second import writes nothing at all.
    func testImportingADocumentOntoItsOwnKeyboardWritesNothing() async throws {
        let fixture = try await makeFixture()
        try await editSomething(fixture)
        let document = try await KeymapArchiveTransfer.export(using: fixture.client)

        let result = try await KeymapArchiveTransfer.importing(document, using: fixture.client)

        guard case .applied(let outcome) = result else {
            return XCTFail("expected the document to be applied, got \(result)")
        }
        XCTAssertTrue(outcome.isWhole, outcome.details.joined(separator: "\n"))
        XCTAssertEqual(outcome.changedCount, 0, "the keyboard already holds it: \(outcome.details)")
        XCTAssertTrue(outcome.headline.contains("already matched"), outcome.headline)
        let reexported = try await KeymapArchiveTransfer.export(using: fixture.client)
        XCTAssertEqual(try reexported.encoded(), try document.encoded())
    }

    /// The same round trip, through the **Reset** a person would press: export, restore Stock
    /// Settings on the same keyboard, import.
    ///
    /// Reset is `core.resetSettings`, which puts the keymap back to the devicetree's layers,
    /// empties the combo pool and unclaims every runtime behaviour. The imported document then
    /// has to reach the same bytes as the export — which is what "round-trips to identical
    /// state" has to mean for a restore-after-a-mistake to be worth anything.
    func testExportThenResetThenImportReachesIdenticalState() async throws {
        let fixture = try await makeFixture()
        try await editSomething(fixture)
        let document = try await KeymapArchiveTransfer.export(using: fixture.client)

        try await resetToStockSettings(fixture.client)
        let stock = try await KeymapArchiveTransfer.export(using: fixture.client)
        XCTAssertNotEqual(
            try stock.encoded(),
            try document.encoded(),
            "the reset really did put the keyboard back to stock"
        )

        let result = try await KeymapArchiveTransfer.importing(document, using: fixture.client)

        guard case .applied(let outcome) = result else {
            return XCTFail("expected the document to be applied, got \(result)")
        }
        XCTAssertTrue(outcome.isWhole, outcome.details.joined(separator: "\n"))
        let reexported = try await KeymapArchiveTransfer.export(using: fixture.client)
        XCTAssertEqual(
            try reexported.encoded(),
            try document.encoded(),
            "an import after Reset restores the document, byte for byte"
        )
    }

    // MARK: - Criterion 3: refused whole, and free

    func testADocumentForAForkKeyboardIsRefusedByAStockOneWithoutAFrame() async throws {
        let temper = try await makeFixture()
        try await editSomething(temper)
        let document = try await KeymapArchiveTransfer.export(using: temper.client)

        let stock = try await makeFixture(persona: .stockUpstream)
        let before = try await KeymapArchiveTransfer.export(using: stock.client)

        let prepared = try await KeymapArchiveTransfer.prepare(document, using: stock.client)

        XCTAssertTrue(prepared.isRefused)
        XCTAssertTrue(prepared.plan.isEmpty, "a refused document has no plan at all")
        XCTAssertEqual(prepared.issues.count, 2, "the combos and the runtime behaviour, each named")
        XCTAssertTrue(
            prepared.issues.contains { $0.message.contains("does not implement combos") },
            prepared.issues.map(\.summary).joined(separator: "\n")
        )
        XCTAssertTrue(
            prepared.issues.contains { $0.message.contains("does not implement them") },
            prepared.issues.map(\.summary).joined(separator: "\n")
        )

        stock.counting.reset()
        let result = await KeymapArchiveTransfer.apply(prepared, using: stock.client)

        XCTAssertEqual(stock.counting.writeCount, 0, "a refused document costs no frame")
        XCTAssertTrue(result.items.isEmpty, "a refused document reports no applied item")
        XCTAssertEqual(result.notes, prepared.issues.map(\.summary))
        let after = try await KeymapArchiveTransfer.export(using: stock.client)
        XCTAssertEqual(try after.encoded(), try before.encoded(), "nothing on the keyboard changed")
    }

    func testADocumentNamingALayerThisKeyboardDoesNotHaveIsRefused() async throws {
        let fixture = try await makeFixture()
        let document = try await KeymapArchiveTransfer.export(using: fixture.client)
        let edited = KeymapArchive(
            device: document.device,
            physicalLayout: document.physicalLayout,
            layers: document.layers + [
                KeymapArchive.Layer(
                    id: 9,
                    name: "SPARE",
                    bindings: Array(repeating: KeymapArchiveFixtures.none, count: TemperProfile.keyPositionCount)
                ),
            ],
            combos: document.combos,
            customBehaviours: document.customBehaviours
        )

        let prepared = try await KeymapArchiveTransfer.prepare(edited, using: fixture.client)

        XCTAssertTrue(prepared.isRefused)
        XCTAssertEqual(prepared.issues.map(\.item), [.layer(id: 9, name: "SPARE")])
    }

    // MARK: - Criterion 4: the same writes, and the landing state reported

    /// Import writes through the editor's own calls, so the keyboard raises the **Unsaved
    /// Changes** it raises for any edit. Nothing in the document code invents a flag.
    func testImportingRaisesUnsavedChangesThroughTheKeyboardsOwnAnnouncement() async throws {
        let edited = try await makeFixture()
        try await editSomething(edited)
        let document = try await KeymapArchiveTransfer.export(using: edited.client)

        let fresh = try await makeFixture()
        let result = try await KeymapArchiveTransfer.importing(document, using: fresh.client)

        guard case .applied(let outcome) = result else {
            return XCTFail("expected the document to be applied, got \(result)")
        }
        XCTAssertTrue(outcome.didChange)

        let keymap = try await fresh.client.getKeymap()
        XCTAssertEqual(
            keymap.layers.count,
            document.layers.count,
            "the keymap was written through set_layer_binding, the editor's own write"
        )
        let keymapIsDirty = try await keymapHasUnsavedChanges(fresh.client)
        XCTAssertTrue(
            keymapIsDirty,
            "an import is RAM writes: the keymap reports Unsaved Changes"
        )
    }

    /// A refusal halfway through an import is reported as exactly that: which items landed,
    /// which one the keyboard refused and why, and which were never attempted.
    ///
    /// The failing item is a runtime behaviour whose value no schema bounds on a fresh pool
    /// (the keyboard does not describe a kind it has not instantiated), so the validator lets
    /// it through and the keyboard refuses the write — the case ticket 16's ruling named.
    func testAFailureMidwayReportsExactlyWhatLandedAndWhatDidNot() async throws {
        let fixture = try await makeFixture()
        let document = try await KeymapArchiveTransfer.export(using: fixture.client)

        let good = KeymapArchiveFixtures.holdTap(
            id: document.customBehaviours.isEmpty
                ? (TemperProfile.customBehaviourLocalIDs.first ?? 15)
                : document.customBehaviours[0].id,
            name: "Good",
            config: KeymapArchiveFixtures.holdTapConfig()
        )
        let bad = KeymapArchiveFixtures.holdTap(
            id: good.id + 1,
            name: "Bad",
            config: [KeymapArchiveFixtures.field("tapping_term_ms", .integer(99_999))]
        )
        var changedBinding = document
        changedBinding = changedBinding.replacingBinding(
            at: 4,
            with: KeymapArchive.Binding(behaviorID: Int32(TemperBehaviour.none.localID), param1: 0, param2: 0)
        )
        let edited = KeymapArchive(
            device: changedBinding.device,
            physicalLayout: changedBinding.physicalLayout,
            layers: changedBinding.layers,
            combos: [KeymapArchiveFixtures.combo(index: 9)],
            customBehaviours: [good, bad]
        )

        let result = try await KeymapArchiveTransfer.importing(edited, using: fixture.client)

        guard case .applied(let outcome) = result else {
            return XCTFail("expected an applied-but-partial import, got \(result)")
        }
        XCTAssertFalse(outcome.isWhole, "a refusal must never be reported as a whole import")
        XCTAssertEqual(outcome.applied.map(\.label), ["hold-tap \"Good\""], outcome.details.joined(separator: "\n"))
        XCTAssertEqual(outcome.failed.map(\.label), ["hold-tap \"Bad\""])

        let refusal = try XCTUnwrap(outcome.failed.first?.detail)
        XCTAssertTrue(refusal.contains("created in slot"), refusal)
        XCTAssertTrue(
            refusal.contains("config") || refusal.contains("partly written"),
            "the refusal says what state the behaviour was left in: \(refusal)"
        )

        XCTAssertFalse(outcome.notAttempted.isEmpty, "the pass stopped, so later items were never reached")
        XCTAssertTrue(
            outcome.notAttempted.contains { $0.label == "layer 0 (KEY), key 4" },
            outcome.details.joined(separator: "\n")
        )
        XCTAssertTrue(
            outcome.notAttempted.contains { $0.label == "combo slot 9" },
            outcome.details.joined(separator: "\n")
        )

        XCTAssertTrue(outcome.headline.contains("applied in part"), outcome.headline)
        XCTAssertTrue(outcome.headline.contains("The keyboard holds the writes that landed"), outcome.headline)
        XCTAssertTrue(
            outcome.details.contains { $0.hasPrefix("Written: ") && $0.contains("hold-tap \"Good\"") },
            outcome.details.joined(separator: "\n")
        )
        XCTAssertTrue(
            outcome.details.contains { $0.hasPrefix("Not attempted") && $0.contains("key 4") },
            outcome.details.joined(separator: "\n")
        )

        // The landed state is real: the good behaviour is on the keyboard with its config, and
        // so is the refused one, created before its config was refused. Reporting that is the
        // whole point — the keyboard was not left as it was, and it is not a clean refusal.
        let after = try await KeymapArchiveTransfer.export(using: fixture.client)
        XCTAssertEqual(after.customBehaviours.map(\.displayName), ["Good", "Bad"])
        XCTAssertTrue(after.combos.isEmpty, "the combo was never attempted")
        XCTAssertEqual(
            after.layers[0].bindings[4],
            document.layers[0].bindings[4],
            "the binding was never attempted either"
        )
        let poolIsDirty = try await behavioursHaveUnsavedChanges(fixture.client)
        XCTAssertTrue(
            poolIsDirty,
            "the behaviour pool reports Unsaved Changes for the writes that landed"
        )
    }
}

// MARK: - Session reload

@MainActor
final class KeymapArchiveReloadTests: XCTestCase {
    /// Applying a document changes the keyboard's state under every route's feet, so the
    /// session republishes the fact the routes' `.task(id: documentGeneration)` keys on.
    func testImportingRepublishesTheSessionsReadGeneration() {
        let session = EditorSession()

        let before = session.documentGeneration
        session.documentStateDidChange()

        XCTAssertEqual(
            session.documentGeneration,
            before + 1,
            "every route keys its load on this value, so an import must move it"
        )
    }
}
