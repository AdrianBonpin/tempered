import XCTest
@testable import Tempered

/// Proves the RPC client completes a whole session against the Synthetic Device
/// over the in-process pipe (spec seam 3): handshake, load, an edit read back,
/// and Unsaved Changes announced the way firmware announces them.
///
/// Every assertion here is a round trip through `FrameCodec` and a real
/// `Transport`, so the client is exercised as it will be over BLE — the device
/// is a peer, not a stand-in for the client's own bookkeeping.
final class SyntheticDeviceSessionTests: XCTestCase {
    func testClientCompletesTheHandshakeAgainstTheTemperDevice() async throws {
        let harness = SyntheticDeviceHarness()

        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper", "the name the firmware reports (CONFIG_ZMK_KEYBOARD_NAME)")
        XCTAssertEqual(info.serialNumber, TemperProfile.serialNumber)

        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .unlocked)

        // The capability probe is answered by the fork, so both routes are open.
        let probed = try await harness.client.probeCapabilities()
        XCTAssertEqual(probed.combos, .supported)
        XCTAssertEqual(probed.customBehaviors, .supported)
    }

    func testTheReportedPhysicalLayoutIsTheGeneratedTemperLayout() async throws {
        let harness = SyntheticDeviceHarness()

        let layouts = try await harness.client.getPhysicalLayouts()
        XCTAssertEqual(layouts.activeLayoutIndex, 0)
        let layout = try XCTUnwrap(layouts.layouts.first)
        XCTAssertEqual(layout.name, "Default Layout")
        XCTAssertEqual(layout.keys.count, 36, "the matrix_transform's 36 RC() entries")

        // A rotated thumb key, by hand-derived value: 15° about (4.29, 4.22).
        XCTAssertEqual(layout.keys[31].r, 1500)
        XCTAssertEqual(layout.keys[31].rx, 429)
        XCTAssertEqual(layout.keys[31].ry, 422)
        XCTAssertEqual(layout.keys[32].r, 3000)
        XCTAssertEqual(layout.keys[33].r, -3000)

        // The device reports the bundle's own value, so a regenerated layout
        // cannot drift from what Demo Mode draws.
        XCTAssertEqual(layouts.layouts, [TemperLayout.physicalLayout])
    }

    func testClientLoadsTheTemperKeymapWithItsLayersAndBindings() async throws {
        let harness = SyntheticDeviceHarness()

        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(
            keymap.layers.map(\.name),
            ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"],
            "the layers the firmware's temper.keymap declares, in keymap order"
        )
        XCTAssertEqual(
            keymap.availableLayers,
            4,
            "the four Reserved Layers are the headroom for runtime-created layers"
        )
        XCTAssertEqual(keymap.maxLayerNameLength, TemperProfile.maxLayerNameLength)
        for layer in keymap.layers {
            XCTAssertEqual(layer.bindings.count, 36, "one binding per key position, on \(layer.name)")
        }

        // Bindings are the firmware's: `&kp Q`, and a home-row `&mt LEFT_GUI A`.
        XCTAssertEqual(keymap.layers[0].bindings[0], TemperBinding.kp(.q).proto)
        XCTAssertEqual(keymap.layers[0].bindings[10], TemperBinding.mt(.leftGui, .a).proto)
        XCTAssertEqual(keymap.layers[0].bindings[30], TemperBinding.lt(1, .escape).proto)
        // …and a transparent key on the gaming layer's upper half.
        XCTAssertEqual(keymap.layers[6].bindings[2], TemperBinding.trans.proto)
    }

    func testClientListsBehavioursAndFetchesDetailsWithMetadata() async throws {
        let harness = SyntheticDeviceHarness()

        let ids = try await harness.client.listAllBehaviors()
        XCTAssertEqual(ids, TemperProfile.behaviours.map(\.localID))
        XCTAssertTrue(ids.contains(TemperBehaviour.layerTap.localID))

        let keyPress = try await harness.client.getBehaviorDetails(
            id: TemperBehaviour.keyPress.localID
        )
        XCTAssertEqual(keyPress.id, TemperBehaviour.keyPress.localID)
        XCTAssertEqual(keyPress.displayName, "Key Press")
        let keyPressParameters = try XCTUnwrap(keyPress.metadata.first)
        XCTAssertEqual(keyPressParameters.param1.first?.name, "Key")
        guard case .hidUsage(let usage)? = keyPressParameters.param1.first?.valueType else {
            return XCTFail("a keycode parameter must be described as a HID usage")
        }
        XCTAssertEqual(usage.keyboardMax, 0xE7, "keyboard usages end at RIGHT_GUI")
        XCTAssertEqual(usage.consumerMax, 0x29C, "then the consumer page, for media keys")
        XCTAssertTrue(keyPressParameters.param2.isEmpty, "&kp takes one parameter")

        // A two-parameter behaviour, which is what a hold-tap binding needs.
        let layerTap = try await harness.client.getBehaviorDetails(
            id: TemperBehaviour.layerTap.localID
        )
        XCTAssertEqual(layerTap.displayName, "Layer Tap")
        let layerTapParameters = try XCTUnwrap(layerTap.metadata.first)
        XCTAssertEqual(layerTapParameters.param1.first?.name, "Layer")
        XCTAssertEqual(
            layerTapParameters.param1.first?.valueType,
            .layerID(Zmk_Behaviors_BehaviorParameterLayerId())
        )
        XCTAssertEqual(layerTapParameters.param2.first?.name, "Key")

        // `&bt`: **two** alternative sets, exactly as `behavior_bt.c` registers them, with the
        // firmware's own numbering and per-value names. A synthetic device that flattened
        // these into one set (or renumbered them) would make the alternatives untestable.
        let bluetooth = try await harness.client.getBehaviorDetails(
            id: TemperBehaviour.bluetooth.localID
        )
        XCTAssertEqual(bluetooth.metadata.count, 2, "no_args_set, then profile_index_metadata_set")

        let noArguments = bluetooth.metadata[0]
        XCTAssertEqual(
            noArguments.param1.map(\.constant),
            [
                BluetoothCommand.clear.rawValue,
                BluetoothCommand.next.rawValue,
                BluetoothCommand.previous.rawValue,
                BluetoothCommand.clearAll.rawValue,
            ],
            "bt.h's numbering: BT_CLR 0, BT_NXT 1, BT_PRV 2, BT_CLR_ALL 4"
        )
        XCTAssertEqual(
            noArguments.param1.map(\.name),
            ["Clear Selected Profile", "Next Profile", "Previous Profile", "Clear All Profiles"],
            "the display_names behavior_bt.c sends with each value"
        )
        XCTAssertTrue(noArguments.param2.isEmpty, "a no-argument command takes no profile")

        let withProfile = bluetooth.metadata[1]
        XCTAssertEqual(
            withProfile.param1.map(\.constant),
            [BluetoothCommand.select.rawValue, BluetoothCommand.disconnect.rawValue],
            "BT_SEL 3 and BT_DISC 5"
        )
        guard case .range(let profile)? = withProfile.param2.first?.valueType else {
            return XCTFail("&bt's profile parameter is a range")
        }
        XCTAssertEqual(withProfile.param2.first?.name, "Profile")
        XCTAssertEqual(profile.min, 0)
        XCTAssertEqual(profile.max, Int32(BluetoothCommand.profileCount), "0…ZMK_BLE_PROFILE_COUNT, as the firmware reports it")
    }

    func testAnEditIsWrittenAndReadBackFromTheLayer() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let before = try await harness.client.getKeymap()
        XCTAssertEqual(before.layers[0].bindings[30], TemperBinding.lt(1, .escape).proto)

        let edit = TemperBinding.kp(.escape).proto
        let result = try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 30,
            binding: edit
        )
        XCTAssertEqual(result, .setLayerBindingRespOk)

        // Read back over the wire: the device holds the new binding, not just the
        // client's copy of what it sent.
        let reloaded = try await harness.client.getKeymap()
        XCTAssertEqual(reloaded.layers[0].bindings[30], edit)
        XCTAssertEqual(reloaded.layers[0].bindings[29], before.layers[0].bindings[29])

        // And the change is live-but-unsaved, as firmware reports it.
        let deviceKeymap = await harness.session.device.keymap
        XCTAssertEqual(deviceKeymap.layers[0].bindings[30], edit)
        let hasUnsavedChanges = try await harness.hasUnsavedChanges()
        XCTAssertTrue(hasUnsavedChanges)
    }

    func testAnEditAnnouncesUnsavedChangesOnceAndSaveClearsThem() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let notifications = await harness.client.notifications()
        var received = notifications.makeAsyncIterator()

        _ = try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 30,
            binding: TemperBinding.kp(.escape).proto
        )
        let announced = await received.next()
        XCTAssertEqual(announced, .unsavedChangesChanged(.keymap, hasUnsavedChanges: true))

        // A second edit in the same pending change is not a new flip, so the next
        // element on the stream is the save's — proving the device did not repeat
        // itself, without waiting for an absence.
        _ = try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 31,
            binding: TemperBinding.kp(.tab).proto
        )
        let saved = try await harness.saveChanges()
        guard case .ok(let ok) = saved.result else {
            return XCTFail("save_changes must answer ok, got \(saved)")
        }
        XCTAssertTrue(ok)

        let cleared = await received.next()
        XCTAssertEqual(cleared, .unsavedChangesChanged(.keymap, hasUnsavedChanges: false))
        let hasUnsavedChanges = try await harness.hasUnsavedChanges()
        XCTAssertFalse(hasUnsavedChanges)
    }

    func testResetSettingsRestoresTheStockKeymap() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        _ = try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 30,
            binding: TemperBinding.kp(.escape).proto
        )
        let added = try await harness.addLayer()
        guard case .ok = added.result else {
            return XCTFail("a Reserved Layer is available before the reset")
        }

        let reply = try await harness.client.request(
            .with { $0.core = .with { $0.resetSettings = true } }
        )
        guard case .meta(let meta) = reply.subsystem, case .noResponse = meta.responseType else {
            return XCTFail("reset_settings is acknowledged with no_response, got \(reply)")
        }

        // **Stock Settings**: the compiled-in keymap, its own layer count, and
        // nothing pending in RAM.
        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.map(\.name), ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"])
        XCTAssertEqual(keymap.availableLayers, 4)
        XCTAssertEqual(keymap.layers[0].bindings[30], TemperBinding.lt(1, .escape).proto)
        let hasUnsavedChanges = try await harness.hasUnsavedChanges()
        XCTAssertFalse(hasUnsavedChanges)
    }

    func testDiscardRestoresWhatNVSHolds() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let before = try await harness.client.getKeymap()

        let edit = TemperBinding.kp(.escape).proto
        _ = try await harness.client.setLayerBinding(layerID: 0, keyPosition: 30, binding: edit)
        try await harness.saveChanges()

        _ = try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 30,
            binding: TemperBinding.kp(.tab).proto
        )
        try await harness.discardChanges()

        let reloaded = try await harness.client.getKeymap()
        XCTAssertEqual(
            reloaded.layers[0].bindings[30],
            edit,
            "discard reloads RAM from what was last saved, not from Stock Settings"
        )
        XCTAssertNotEqual(reloaded.layers[0].bindings[30], before.layers[0].bindings[30])
    }
}
