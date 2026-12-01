import XCTest
@testable import Tempered

/// Pins what a keycap says, from the device's own metadata.
///
/// The behaviours below are described exactly as the Synthetic Temper's
/// `get_behavior_details` describes them — a display name and parameter kinds —
/// but they are written by hand here so the label rules are tested without a
/// session, and so a change to the device's table cannot quietly redefine them.
final class BindingLabelTests: XCTestCase {
    /// The built-in behaviours' descriptions, in the shapes the Temper reports.
    private let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
        1: BehaviourDescriptor(id: 1, displayName: "None", parameterKinds: []),
        2: BehaviourDescriptor(id: 2, displayName: "Transparent", parameterKinds: []),
        3: BehaviourDescriptor(id: 3, displayName: "Momentary Layer", parameterKinds: [.layer]),
        4: BehaviourDescriptor(id: 4, displayName: "Toggle Layer", parameterKinds: [.layer]),
        6: BehaviourDescriptor(id: 6, displayName: "Layer Tap", parameterKinds: [.layer, .usage]),
        7: BehaviourDescriptor(id: 7, displayName: "Mod Tap", parameterKinds: [.usage, .usage]),
        10: BehaviourDescriptor(id: 10, displayName: "Bluetooth", parameterKinds: [.number, .number]),
        12: BehaviourDescriptor(id: 12, displayName: "Studio Unlock", parameterKinds: []),
    ]

    private let layerNames: [UInt32: String] = [0: "KEY", 1: "CTL", 2: "NAV", 5: "FPS", 6: "FRG"]

    // MARK: - The label rules

    /// `&kp Q`: one parameter, so it is the big line and the behaviour the small
    /// one. The label names the behaviour because a canvas that showed only `A`
    /// for both `&kp A` and `&sk A` would be wrong about what the key does.
    func testAKeyPressShowsItsKeycodeAndItsBehaviour() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 0, param1: 0x14, param2: 0),
            position: 0,
            behaviours: behaviours,
            layerNames: layerNames
        )

        XCTAssertEqual(label.primary, "Q")
        XCTAssertEqual(label.secondary, "KP")
        XCTAssertEqual(label.accessibility, "Key 0, Q, KP, Key Press")
    }

    /// `&mt LEFT_GUI A`: two parameters, so the tap key is big and the hold
    /// modifier rides with the behaviour on the small line — the shape a keymap
    /// is written in.
    func testAModTapShowsTheTapKeyAndTheHeldModifier() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 7, param1: 0xE3, param2: 0x04),
            position: 10,
            behaviours: behaviours,
            layerNames: layerNames
        )

        XCTAssertEqual(label.primary, "A")
        XCTAssertEqual(label.secondary, "MT LGUI")
        XCTAssertEqual(label.accessibility, "Key 10, A, MT LGUI, Mod Tap")
    }

    /// `&lt 2 TAB` on the Temper: the layer parameter is rendered as that layer's
    /// **display name**, which is data the device sent, not a number this client
    /// made up.
    func testALayerTapNamesTheLayerByItsDisplayName() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 6, param1: 2, param2: 0x2B),
            position: 30,
            behaviours: behaviours,
            layerNames: layerNames
        )

        XCTAssertEqual(label.primary, "TAB")
        XCTAssertEqual(label.secondary, "LT NAV")
    }

    /// `&mo 6`: one layer parameter, named.
    func testAMomentaryLayerNamesItsLayer() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 3, param1: 6, param2: 0),
            position: 35,
            behaviours: behaviours,
            layerNames: layerNames
        )

        XCTAssertEqual(label.primary, "FRG")
        XCTAssertEqual(label.secondary, "ML")
    }

    /// A behaviour with no parameters says its own name, upper-cased, and nothing
    /// else — `&studioUnlock` and `&none` have no parameter to show.
    func testParameterlessBehavioursShowTheirName() {
        let unlock = BindingLabel.keycap(
            for: BindingValue(behaviorID: 12, param1: 0, param2: 0),
            position: 0,
            behaviours: behaviours,
            layerNames: layerNames
        )
        XCTAssertEqual(unlock.primary, "STUDIO UNLOCK")
        XCTAssertNil(unlock.secondary)

        let none = BindingLabel.keycap(
            for: BindingValue(behaviorID: 1, param1: 0, param2: 0),
            position: 5,
            behaviours: behaviours,
            layerNames: layerNames
        )
        XCTAssertEqual(none.primary, "NONE")
        XCTAssertNil(none.secondary)
    }

    /// A layer parameter naming a layer this keymap does not have still renders —
    /// as the id, labelled as one, rather than as nothing.
    func testAnUnknownLayerParameterFallsBackToItsIndex() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 3, param1: 9, param2: 0),
            position: 0,
            behaviours: behaviours,
            layerNames: layerNames
        )
        XCTAssertEqual(label.primary, "L9")
    }

    /// A behaviour the device never described is named by its id, not guessed.
    func testAnUndescribedBehaviourIsShownByItsID() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 99, param1: 0x04, param2: 0),
            position: 3,
            behaviours: behaviours,
            layerNames: layerNames
        )

        XCTAssertEqual(label.primary, "#99")
        XCTAssertNil(label.secondary)
        XCTAssertEqual(label.accessibility, "Key 3, unknown behaviour 99")
    }

    /// A usage of 0 is the wire's "no key here": it draws nothing rather than a
    /// name the device never sent.
    func testAnEmptyKeycodeDrawsNoParameter() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 0, param1: 0, param2: 0),
            position: 4,
            behaviours: behaviours,
            layerNames: layerNames
        )
        XCTAssertEqual(label.primary, "KEY PRESS")
    }

    /// A parameter that is an opaque number never takes the big line: the
    /// behaviour keeps it and the number is shown as the number it is, because a
    /// keycap reading `0` would say nothing at all.
    func testOpaqueNumbersKeepTheBehaviourOnTheBigLine() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 10, param1: 4, param2: 1),
            position: 8,
            behaviours: behaviours,
            layerNames: layerNames
        )
        XCTAssertEqual(label.primary, "BLUETOOTH")
        XCTAssertEqual(label.secondary, "4 1")
    }

    // MARK: - The pieces

    /// The abbreviation is the initials of a multi-word name, the first three
    /// letters of a single-word one, and never more than four characters.
    func testBehaviourAbbreviationsAreShortAndDeterministic() {
        XCTAssertEqual(BindingLabel.abbreviate("Key Press"), "KP")
        XCTAssertEqual(BindingLabel.abbreviate("Mod Tap"), "MT")
        XCTAssertEqual(BindingLabel.abbreviate("Momentary Layer"), "ML")
        XCTAssertEqual(BindingLabel.abbreviate("Studio Unlock"), "SU")
        XCTAssertEqual(BindingLabel.abbreviate("Bluetooth"), "BLU")
        XCTAssertEqual(BindingLabel.abbreviate("Spare Hold-Tap 3"), "SHT3")
        XCTAssertEqual(BindingLabel.abbreviate("  "), "?")
    }

    /// The HID usage table: keyboard page names, consumer page names, and an
    /// honest hex value for anything else.
    func testHIDUsageNamesCoverBothPagesAndFallBackToHex() {
        XCTAssertEqual(HIDUsageName.short(0x04), "A")
        XCTAssertEqual(HIDUsageName.short(0x14), "Q")
        XCTAssertEqual(HIDUsageName.short(0x29), "ESC")
        XCTAssertEqual(HIDUsageName.short(0x2C), "SPC")
        XCTAssertEqual(HIDUsageName.short(0xE3), "LGUI")
        XCTAssertEqual(HIDUsageName.short(0xE7), "RGUI")
        XCTAssertEqual(HIDUsageName.short(0xCD), "PLAY")
        XCTAssertEqual(HIDUsageName.short(0xE9), "VOL+")
        XCTAssertEqual(HIDUsageName.short(0x70), "BRI-")

        XCTAssertTrue(HIDUsageName.isNamed(0x39))
        XCTAssertFalse(HIDUsageName.isNamed(0x9F))
        XCTAssertEqual(HIDUsageName.short(0x9F), "0x9F", "an unnamed usage is the number it is")
        XCTAssertEqual(HIDUsageName.short(0x100), "0x100")
    }
}
