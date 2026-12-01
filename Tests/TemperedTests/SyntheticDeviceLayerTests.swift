import XCTest
@testable import Tempered

/// Proves the layer bounds the device reports are the firmware's, and that the
/// layer operations behave the way the Reserved Layer mechanism requires: a
/// created layer claims a free slot, a removed one frees it again, and a remove
/// can be undone.
///
/// Tickets 12 and 15 build on exactly these replies, so they are pinned here
/// rather than first discovered by the UI.
final class SyntheticDeviceLayerTests: XCTestCase {
    func testTheKeymapReportsReservedLayerHeadroom() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let keymap = try await harness.client.getKeymap()

        XCTAssertEqual(keymap.layers.count, 7, "the layers the devicetree binds")
        XCTAssertEqual(
            keymap.availableLayers,
            UInt32(TemperProfile.reservedLayerIDs.count),
            "the Reserved Layers are declared, hold no bindings, and are not reported as layers"
        )
        XCTAssertFalse(
            keymap.layers.contains { TemperProfile.reservedLayerIDs.contains($0.id) },
            "a Reserved Layer holds no bindings, so it is not reported as a layer"
        )
    }

    func testCreatingALayerClaimsTheLowestFreeSlotAndConsumesHeadroom() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let added = try await harness.addLayer()
        guard case .ok(let created) = added.result else {
            return XCTFail("a declared Reserved Layer means there is always somewhere to put a layer")
        }
        XCTAssertEqual(created.index, 7, "the first Reserved Layer's slot, appended after the bound layers")
        XCTAssertEqual(created.layer.id, 7, "the layer's identity is the slot it claimed")
        XCTAssertEqual(created.layer.name, "", "a created layer is unnamed until set_layer_props names it")
        XCTAssertEqual(created.layer.bindings.count, 36)
        XCTAssertEqual(
            Set(created.layer.bindings.map(\.behaviorID)),
            [Int32(TemperBehaviour.none.localID)],
            "a new layer does nothing until it is bound"
        )

        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.count, 8)
        XCTAssertEqual(keymap.availableLayers, 3, "one Reserved Layer is now in use")
        XCTAssertEqual(keymap.layers.last?.id, 7)
    }

    func testRemovingALayerFreesItsSlotAndRestorePutsItBack() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        // The FPS layer, at reported index 5.
        let removed = try await harness.removeLayer(at: 5)
        guard case .ok = removed.result else {
            return XCTFail("a non-base layer can be removed")
        }

        var keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.map(\.name), ["KEY", "CTL", "NAV", "NUM", "FUN", "FRG"])
        XCTAssertEqual(keymap.availableLayers, 5, "the freed slot is headroom again")

        let restored = try await harness.restoreLayer(id: 5, at: 5)
        guard case .ok(let layer) = restored.result else {
            return XCTFail("a layer removed in this session can be put back")
        }
        XCTAssertEqual(layer.name, "FPS", "with the bindings and name it had")

        keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.map(\.name), ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"])
        XCTAssertEqual(keymap.availableLayers, 4)
        XCTAssertEqual(keymap.layers[5].bindings, TemperProfile.stockLayers()[5].bindings)
    }

    func testTheBaseLayerCannotBeRemoved() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let removed = try await harness.removeLayer(at: 0)
        guard case .err(let code) = removed.result else {
            return XCTFail("removing the base layer would leave a keymap with no base")
        }
        XCTAssertEqual(code, .removeLayerErrInvalidIndex)

        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.count, 7)
        XCTAssertEqual(keymap.layers.first?.name, "KEY")
    }

    func testALayerNameIsBoundedByTheReportedLimit() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let renamed = try await harness.setLayerProps(id: 1, name: "CONTROL")
        XCTAssertEqual(renamed, .setLayerPropsRespOk)

        let tooLong = String(repeating: "x", count: Int(TemperProfile.maxLayerNameLength) + 1)
        let refused = try await harness.setLayerProps(id: 1, name: tooLong)
        XCTAssertEqual(refused, .setLayerPropsRespErrGeneric)

        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers[1].name, "CONTROL", "the refused rename changed nothing")
        XCTAssertEqual(keymap.maxLayerNameLength, TemperProfile.maxLayerNameLength)
    }

    // MARK: - Moving a layer
    //
    // The fidelity assumption `move_layer` rests on is written into the device:
    // `start_index` and `dest_index` are **positions in the reported layer list**,
    // not layer ids, and a layer keeps its id as it moves. These tests are what
    // would say so if the assumption were wrong.

    func testMovingALayerReordersItAndTheReplyCarriesTheWholeKeymap() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let before = try await harness.client.getKeymap()
        XCTAssertEqual(before.layers.map(\.name), ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"])

        // The FPS layer is at reported position 5; move it to position 1, just
        // above CTL.
        let moved = try await harness.moveLayer(from: 5, to: 1)
        guard case .ok(let reported) = moved.result else {
            return XCTFail("a move between two reported positions is valid")
        }

        // The reply is the keymap as it now is: a caller never has to re-read to
        // learn what the order became.
        XCTAssertEqual(reported.layers.map(\.name), ["KEY", "FPS", "CTL", "NAV", "NUM", "FUN", "FRG"])
        XCTAssertEqual(reported.layers[1].id, 5, "a layer keeps its id as it moves; the index is a position")
        XCTAssertEqual(
            reported.layers[1].bindings,
            TemperProfile.stockLayers()[5].bindings,
            "the bindings travel with the layer"
        )

        let reloaded = try await harness.client.getKeymap()
        XCTAssertEqual(reloaded.layers.map(\.name), reported.layers.map(\.name), "the device holds the new order")
        let hasUnsavedChanges = try await harness.hasUnsavedChanges()
        XCTAssertTrue(hasUnsavedChanges, "a move is an unsaved change, like any other edit")
    }

    func testMovingALayerOutOfBoundsIsRefusedAndChangesNothing() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let unknownLayer = try await harness.moveLayer(from: 7, to: 1)
        guard case .err(let startError) = unknownLayer.result else {
            return XCTFail("there is no seventh position to move")
        }
        XCTAssertEqual(startError, .moveLayerErrInvalidLayer)

        let unknownDestination = try await harness.moveLayer(from: 1, to: 7)
        guard case .err(let destinationError) = unknownDestination.result else {
            return XCTFail("there is no seventh position to move into")
        }
        XCTAssertEqual(destinationError, .moveLayerErrInvalidDestination)

        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(
            keymap.layers.map(\.name),
            ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"],
            "a refused move left the order alone"
        )
        let hasUnsavedChanges = try await harness.hasUnsavedChanges()
        XCTAssertFalse(hasUnsavedChanges, "and nothing became unsaved")
    }

    // MARK: - The active Physical Layout
    //
    // The Temper declares exactly one layout, so "switch to the other one" is not
    // a state this device can reach without lying about the hardware. What is
    // pinned here is everything that is real: the active index is reported, a
    // valid index is accepted and answered with the whole keymap, and an index
    // the device does not have is refused by index without moving the active one.

    func testTheActivePhysicalLayoutIsReportedAndCanBeSetThroughTheClient() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let layouts = try await harness.client.getPhysicalLayouts()
        XCTAssertEqual(layouts.activeLayoutIndex, 0, "the Temper declares one layout, and it is the active one")
        XCTAssertEqual(layouts.layouts, [TemperLayout.physicalLayout])

        // Index 0 is the only layout there is, so asking for it is a no-op that
        // still says so — with the whole keymap, as the proto defines the reply.
        let activated = try await harness.setActivePhysicalLayout(0)
        guard case .ok(let reported) = activated.result else {
            return XCTFail("the declared layout's own index is a valid choice")
        }
        XCTAssertEqual(reported.layers.count, 7)

        let after = try await harness.client.getPhysicalLayouts()
        XCTAssertEqual(after.activeLayoutIndex, 0)

        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(
            keymap.layers.map(\.name),
            reported.layers.map(\.name),
            "the reply carries the keymap the device now holds"
        )

        // A layout the device does not have is refused by index, and the active
        // layout does not move.
        let refused = try await harness.setActivePhysicalLayout(1)
        guard case .err(let code) = refused.result else {
            return XCTFail("the device declares one layout, so index 1 does not exist")
        }
        XCTAssertEqual(code, .setActivePhysicalLayoutErrInvalidLayoutIndex)
        let unchanged = try await harness.client.getPhysicalLayouts()
        XCTAssertEqual(unchanged.activeLayoutIndex, 0)
    }
}
