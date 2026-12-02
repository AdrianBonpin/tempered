import SwiftProtobuf
import XCTest
@testable import Tempered

/// Ticket 12: layers are creatable and removable at runtime, never beyond what the
/// keyboard holds.
///
/// The device half is already pinned — `SyntheticDeviceLayerTests` proves the
/// Synthetic Temper claims the lowest free Reserved Layer and frees it again. These
/// tests are about the **client** half, which is where the ticket's criteria actually
/// live:
///
/// - the offer is derived from the reported headroom, so a keyboard with no Reserved
///   Layer left is never asked for a layer (the request count is the evidence);
/// - creation claims the slot the keyboard names and makes the new layer the one on
///   screen, editable — proven by writing a binding to it and reading it back off the
///   device;
/// - a removal names the layer and how many of its keys carry a binding before it
///   happens, and the base layer is never offered;
/// - a rename cannot exceed `max_layer_name_length`, and the device would have
///   refused one that did;
/// - a refusal that does reach the wire surfaces the protocol's own code rather than
///   being swallowed.
@MainActor
final class LayerManagementTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A connected session and a canvas model loaded from it — the same pair Demo
    /// Mode builds.
    private func makeModel() async throws -> (harness: SyntheticDeviceHarness, model: KeymapModel) {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let model = KeymapModel()
        await model.load(using: harness.client, behaviours: try await harness.client.sessionBehaviourCatalog())
        return (harness, model)
    }

    // MARK: - Counting what reached the device

    /// How many `keymap.add_layer` requests the device was asked to answer.
    private func addLayerRequests(_ harness: SyntheticDeviceHarness) async -> Int {
        await harness.session.device.requestLog.filter { request in
            guard case .keymap(let keymap) = request.subsystem else { return false }
            if case .addLayer? = keymap.requestType { return true }
            return false
        }.count
    }

    /// How many `keymap.remove_layer` requests the device was asked to answer.
    private func removeLayerRequests(_ harness: SyntheticDeviceHarness) async -> Int {
        await harness.session.device.requestLog.filter { request in
            guard case .keymap(let keymap) = request.subsystem else { return false }
            if case .removeLayer? = keymap.requestType { return true }
            return false
        }.count
    }

    /// The `&none` binding a freshly created layer carries on every key, as this
    /// keyboard's own table spells it.
    private var noneID: Int32 { Int32(TemperBehaviour.none.localID) }

    // MARK: - The offer is a function of the reported headroom

    /// The closed case, the open case and the not-yet-read case, with the copy that
    /// explains them — the Reserved Layer mechanism, in plain words, where the offer
    /// lives.
    func testTheCreateOfferIsDerivedFromTheReportedHeadroom() {
        let open = LayerCreationOffer(limits: LayerLimits(headroom: 2, maxNameLength: 32))
        XCTAssertEqual(open, .offered(headroom: 2))
        XCTAssertTrue(open.isOffered)
        XCTAssertNil(open.refusal)
        XCTAssertTrue(
            open.help.contains("Reserved Layer"),
            "the create control's help says why a layer can be created at all: \(open.help)"
        )

        let closed = LayerCreationOffer(limits: LayerLimits(headroom: 0, maxNameLength: 32))
        XCTAssertEqual(closed, .atCapacity)
        XCTAssertFalse(closed.isOffered, "a keyboard with no Reserved Layer left must not be offered creation")
        XCTAssertNotNil(closed.refusal)
        XCTAssertTrue(closed.help.contains("Reserved Layer"))

        XCTAssertEqual(LayerCreationOffer(limits: nil), .unknown)
        XCTAssertFalse(LayerCreationOffer(limits: nil).isOffered)
    }

    // MARK: - Criterion 1: creation while there is room, none at the limit

    /// Four creates while the keyboard reports room, then a fifth that is refused
    /// **without a request**: the offer closed as the headroom ran out, which is the
    /// ticket's "no offer the device must refuse".
    func testCreationClosesExactlyWhenTheHeadroomRunsOut() async throws {
        let (harness, model) = try await makeModel()

        XCTAssertEqual(model.layerLimits, LayerLimits(headroom: 4, maxNameLength: 32))
        XCTAssertEqual(model.creationOffer, .offered(headroom: 4))

        for index in 0..<4 {
            // The fourth create takes the last Reserved Layer, so the offer closes as
            // it lands: there is no "offered, with no room".
            let expected: LayerCreationOffer = index == 3 ? .atCapacity : .offered(headroom: 3 - index)
            let created = await model.createLayer(using: harness.client)
            XCTAssertTrue(created, "create \(index + 1) of 4")
            XCTAssertEqual(model.creationOffer, expected, "each create claims one Reserved Layer")
        }

        let requested = await addLayerRequests(harness)
        XCTAssertEqual(requested, 4, "four creates, four requests")
        XCTAssertEqual(model.document?.layers.count, 11, "seven bound layers plus four created ones")
        XCTAssertEqual(model.creationOffer, .atCapacity, "the keyboard's Reserved Layers are now all in use")

        // The refusal. This is the assertion the ticket is really about: the client
        // does not ask the question it knows the answer to.
        let refused = await model.createLayer(using: harness.client)
        XCTAssertFalse(refused)
        let requestedAfterRefusal = await addLayerRequests(harness)
        XCTAssertEqual(requestedAfterRefusal, 4, "no request was attempted at zero headroom")
        XCTAssertEqual(model.layerFailure, .noReservedLayer)
        XCTAssertEqual(
            model.layerFailure?.protocolCode,
            "ADD_LAYER_ERR_NO_SPACE",
            "the refusal keeps the code the keyboard answers for the same request"
        )
        XCTAssertEqual(model.document?.layers.count, 11)
    }

    // MARK: - Criteria 1 and 3: the new layer is selected, editable, and real

    /// A create claims the slot the keyboard names, the new layer becomes the one on
    /// screen, its keys start empty, and a binding written to it is in the keyboard's
    /// keymap afterwards.
    func testACreatedLayerBecomesSelectedAndTakesABinding() async throws {
        let (harness, model) = try await makeModel()

        let created = await model.createLayer(using: harness.client)
        XCTAssertTrue(created)

        // The slot the device claimed — its lowest free Reserved Layer, id 7 — is the
        // layer the strip now lists and the canvas draws.
        XCTAssertEqual(model.activeLayerID, 7, "a created layer becomes the selected one")
        XCTAssertEqual(model.activeLayer?.displayName, "Layer 7", "an unnamed layer is still named as a layer")
        XCTAssertEqual(model.document?.layers.map(\.id), [0, 1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(model.document?.availableLayers, 3)

        // Nothing on it yet: every key is `&none`.
        XCTAssertEqual(model.activeLayer?.bindings.map(\.behaviorID), Array(repeating: noneID, count: 36))

        // Criterion 3, the round trip: an ordinary Quick-assign write, aimed at the
        // new layer, lands on the keyboard.
        model.select(key: 0)
        XCTAssertEqual(model.selectedKeySummary, "Key 0, NONE, None")
        await model.assign(behaviourID: UInt32(TemperBehaviour.momentaryLayer.localID), using: harness.client)

        XCTAssertNil(model.writeFailure)
        XCTAssertEqual(model.isWriting, false)
        XCTAssertEqual(
            model.document?.layer(id: 7)?.bindings.first?.behaviorID,
            Int32(TemperBehaviour.momentaryLayer.localID),
            "the canvas relabelled the key it wrote"
        )

        let keymap = try await harness.client.getKeymap()
        let onDevice = try XCTUnwrap(keymap.layers.last)
        XCTAssertEqual(onDevice.id, 7)
        XCTAssertEqual(
            onDevice.bindings.first?.behaviorID,
            Int32(TemperBehaviour.momentaryLayer.localID),
            "the binding is in the keyboard's keymap, on the layer the client created"
        )
        XCTAssertEqual(onDevice.bindings.first?.param1, 0, "`&mo 0` — the metadata default, the base layer")
    }

    // MARK: - Criterion 2: removing names what it drops

    /// The confirm's sentence: which layer, and how many of its keys carry a binding.
    func testARemovalDraftNamesTheLayerAndTheBindingsItDrops() async throws {
        let (harness, model) = try await makeModel()
        let keymap = try await harness.client.getKeymap()
        let ctl = try XCTUnwrap(keymap.layers.first { $0.id == 1 })
        let bound = ctl.bindings.count { $0.behaviorID != noneID }
        XCTAssertGreaterThan(bound, 0, "the CTL layer binds something, or this test proves nothing")

        model.select(layerID: 1)
        let draft = try XCTUnwrap(model.removalDraft(for: 1))

        XCTAssertEqual(draft.layerID, 1)
        XCTAssertEqual(draft.index, 1, "`remove_layer` takes the reported position, so the draft quotes it")
        XCTAssertEqual(draft.title, "Remove CTL?")
        XCTAssertEqual(draft.bindingCount, bound, "what a removal drops, counted from the keyboard's own keymap")
        XCTAssertEqual(draft.keyCount, 36)
        XCTAssertEqual(
            draft.detail,
            "\(bound) of its 36 keys carry a binding, and they go with the layer. Its Reserved Layer slot becomes free for another layer."
        )
        XCTAssertTrue(draft.canRemove)
        XCTAssertNil(draft.refusal)
        XCTAssertEqual(draft.confirmLabel, "Remove layer")

        // And the removal the confirm performs: the layer goes, its slot frees, and the
        // canvas falls back to the base layer rather than to a blank one.
        let removed = await model.removeLayer(draft, using: harness.client)
        XCTAssertTrue(removed)
        XCTAssertNil(model.layerFailure)
        XCTAssertEqual(model.document?.layers.map(\.id), [0, 2, 3, 4, 5, 6])
        XCTAssertEqual(model.document?.availableLayers, 5, "the freed slot is reported as headroom")
        XCTAssertEqual(model.activeLayerID, 0)
        XCTAssertEqual(model.activeLayer?.displayName, "KEY")

        let after = try await harness.client.getKeymap()
        XCTAssertEqual(after.layers.map(\.id), [0, 2, 3, 4, 5, 6])
        XCTAssertEqual(after.availableLayers, 5)
    }

    /// A layer nothing is bound on drops nothing, and the confirm says that instead of
    /// counting thirty-six `&none`s as a loss.
    func testAFreshLayerDropsNothingAndTheConfirmSaysSo() async throws {
        let (harness, model) = try await makeModel()
        let created = await model.createLayer(using: harness.client)
        XCTAssertTrue(created)

        let draft = try XCTUnwrap(model.removalDraft(for: 7))
        XCTAssertEqual(draft.bindingCount, 0)
        XCTAssertEqual(
            draft.detail,
            "Nothing is bound on Layer 7, so nothing is lost, and its Reserved Layer slot becomes free for another layer."
        )

        let removed = await model.removeLayer(draft, using: harness.client)
        XCTAssertTrue(removed)
        XCTAssertEqual(model.document?.availableLayers, 4)
    }

    /// The base layer is the keymap's first layer. No remove is offered for it, and an
    /// attempt made anyway never reaches the wire.
    func testTheBaseLayerCannotBeRemoved() async throws {
        let (harness, model) = try await makeModel()

        let draft = try XCTUnwrap(model.removalDraft(for: 0))
        XCTAssertFalse(draft.canRemove)
        XCTAssertNotNil(draft.refusal)
        XCTAssertTrue(
            draft.refusal?.contains("base layer") == true,
            "the reason names the base layer: \(draft.refusal ?? "nil")"
        )

        let removed = await model.removeLayer(draft, using: harness.client)
        XCTAssertFalse(removed)
        XCTAssertEqual(model.layerFailure, .baseLayer)
        XCTAssertEqual(
            model.layerFailure?.protocolCode,
            "REMOVE_LAYER_ERR_INVALID_INDEX",
            "the code the keyboard answers for index 0"
        )
        let attempts = await removeLayerRequests(harness)
        XCTAssertEqual(attempts, 0, "no remove was attempted")
        XCTAssertEqual(model.document?.layers.count, 7)
        XCTAssertEqual(model.activeLayerID, 0)
    }

    // MARK: - Criterion 4: rename within the reported limit

    /// The limit is the keyboard's, the draft cannot exceed it, and the name the
    /// keyboard ends up holding is the clamped one — while the same keyboard would
    /// have refused a longer name outright.
    func testRenameStaysWithinTheKeyboardsNameLimit() async throws {
        let (harness, model) = try await makeModel()
        XCTAssertEqual(model.layerLimits?.maxNameLength, 32)

        var draft = try XCTUnwrap(model.renameDraft(for: 6))
        XCTAssertEqual(draft.text, "FRG", "the draft starts from the name the keyboard reports")
        XCTAssertEqual(draft.limitNote, "This keyboard accepts names of up to 32 characters.")

        let tooLong = String(repeating: "A", count: 40)
        draft.setText(tooLong)
        XCTAssertEqual(draft.length, 32, "the extra characters are not kept")
        XCTAssertEqual(draft.wireName.unicodeScalars.count, 32)
        XCTAssertTrue(draft.isAtLimit)
        XCTAssertEqual(draft.countNote, "32/32")
        XCTAssertTrue(draft.canCommit)

        let renamed = await model.renameLayer(draft, using: harness.client)
        XCTAssertTrue(renamed)
        XCTAssertNil(model.layerFailure)
        XCTAssertEqual(model.document?.layer(id: 6)?.name, String(repeating: "A", count: 32))

        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.first { $0.id == 6 }?.name, String(repeating: "A", count: 32))

        // The bound is the keyboard's, not the client's invention: the same request
        // with a longer name is refused.
        let refused = try await harness.client.setLayerProps(id: 6, name: tooLong)
        XCTAssertEqual(refused, .setLayerPropsRespErrGeneric)
    }

    /// A name is cut on character boundaries, so the client never sends half a
    /// grapheme and never sends more scalars than the keyboard counts.
    func testANameIsClampedByScalarsWithoutSplittingAGrapheme() {
        XCTAssertEqual(LayerRenameDraft.limited("abcdef", to: 3), "abc")
        XCTAssertEqual(LayerRenameDraft.limited("abcdef", to: 0), "")
        // "e" + combining acute is one Character and two scalars.
        XCTAssertEqual(LayerRenameDraft.limited("e\u{0301}e\u{0301}", to: 3), "e\u{0301}")
        XCTAssertEqual(LayerRenameDraft.limited("e\u{0301}e\u{0301}", to: 4), "e\u{0301}e\u{0301}")
    }

    // MARK: - A refusal that reaches the wire keeps its code

    /// The headroom the client holds and the headroom the keyboard has can disagree —
    /// another client, or a stale read. Then the client does ask, the keyboard refuses,
    /// and the refusal is reported with the protocol's own code instead of being
    /// swallowed.
    func testADeviceRefusalSurfacesTheProtocolsOwnCode() async throws {
        let (harness, model) = try await makeModel()
        XCTAssertEqual(model.creationOffer, .offered(headroom: 4))

        // Four layers claimed behind the client's back: the device is now full while
        // the document still says there is room.
        for _ in 0..<4 {
            let added = try await harness.client.addLayer()
            guard case .ok? = added.result else {
                return XCTFail("the device had four Reserved Layers to claim")
            }
        }
        let before = await addLayerRequests(harness)

        let created = await model.createLayer(using: harness.client)
        XCTAssertFalse(created)

        let after = await addLayerRequests(harness)
        XCTAssertEqual(
            after, before + 1,
            "the client believed there was room, so this create did reach the wire"
        )
        XCTAssertEqual(model.layerFailure, .addLayerNoSpace)
        XCTAssertEqual(model.layerFailure?.protocolCode, "ADD_LAYER_ERR_NO_SPACE")
        XCTAssertTrue(
            model.layerFailure?.sentence.contains("ADD_LAYER_ERR_NO_SPACE") == true,
            "the notice quotes the code the keyboard answered: \(model.layerFailure?.sentence ?? "nil")"
        )
        // The document was not re-read, so the offer still reflects it — and the notice
        // is what tells the user the keyboard disagreed. Nothing is invented about a
        // keymap the client has not read again.
        XCTAssertEqual(model.creationOffer, .offered(headroom: 4))
    }
}
