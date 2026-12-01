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
}
