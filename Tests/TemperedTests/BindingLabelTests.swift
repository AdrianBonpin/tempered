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
            layerNames: layerNames,
            display: .text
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

    // MARK: - A behaviour with alternative shapes

    /// `&bt BT_SEL 0/1/2` on the CTL layer: three different bindings that used to read
    /// alike.
    ///
    /// `&bt` reports **two** shapes — four commands, then two commands plus a profile
    /// index (`BehaviourMetadataFixtures.bluetooth`, the firmware's own answer). A label
    /// drawn from the behaviour's default shape saw one number cell, so all three keys
    /// read `BLUETOOTH` over `3`: the command, with the profile the keyboard is holding
    /// dropped off the keycap.
    ///
    /// This suite's hand-written fixtures could not catch it — each declares exactly one
    /// shape, and with one shape the default *is* the shape a key holds. That is why this
    /// descriptor is built from the shared fixture through
    /// `BehaviourDescriptor(_ metadata:)`, the same path a session's metadata takes: the
    /// defect only exists where a device reports alternatives.
    func testAProfileCommandSaysWhichProfile() {
        let bluetooth = BehaviourDescriptor(BehaviourMetadataFixtures.bluetooth)
        let labels = (0...2).map { profile in
            BindingLabel.keycap(
                for: BindingValue(behaviorID: 10, param1: 3, param2: UInt32(profile)),
                position: 7 + profile,
                behaviours: [10: bluetooth],
                layerNames: layerNames
            )
        }

        XCTAssertEqual(
            labels.map(\.primary),
            ["BLUETOOTH", "BLUETOOTH", "BLUETOOTH"],
            "every one of them still names the behaviour"
        )
        XCTAssertEqual(
            labels.map(\.secondary),
            ["3 0", "3 1", "3 2"],
            "the command and the profile, both drawn — the second alternative admits all three"
        )
        XCTAssertEqual(
            Set(labels.map(\.microCopy)),
            ["3 0", "3 1", "3 2"],
            "three bindings, three labels: a keycap that read the same for all three said less than the device"
        )
    }

    /// The other half of the same rule: a command that takes **no** profile still says only
    /// its command.
    ///
    /// The fix reads the shape the key holds, so it does not widen every `&bt` keycap to
    /// every cell the behaviour ever declares — `BT_CLR` is one cell because the shape that
    /// admits it has one, and the device said as much.
    func testACommandWithNoProfileStillSaysOnlyItsCommand() {
        let bluetooth = BehaviourDescriptor(BehaviourMetadataFixtures.bluetooth)

        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 10, param1: 0, param2: 0),
            position: 6,
            behaviours: [10: bluetooth],
            layerNames: layerNames
        )

        XCTAssertEqual(label.primary, "BLUETOOTH")
        XCTAssertEqual(label.secondary, "0", "the command alone: no profile cell to draw")
        XCTAssertEqual(label.spokenBinding, "BLUETOOTH, 0, Bluetooth")
    }

    /// A value **no** alternative admits — a keyboard holding something it does not describe
    /// — is drawn by the default shape and by the number the device sent, never read as a
    /// value one of the alternatives would have admitted.
    func testAValueNoAlternativeAdmitsIsDrawnAsTheNumberItIs() {
        let bluetooth = BehaviourDescriptor(BehaviourMetadataFixtures.bluetooth)

        let label = BindingLabel.keycap(
            // 7 is neither a command of either shape nor a profile cell's value.
            for: BindingValue(behaviorID: 10, param1: 7, param2: 0),
            position: 6,
            behaviours: [10: bluetooth],
            layerNames: layerNames
        )

        XCTAssertEqual(label.primary, "BLUETOOTH")
        XCTAssertEqual(label.secondary, "7")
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
        XCTAssertEqual(HIDUsageName.short(0xE3, display: .text), "LGUI")
        XCTAssertEqual(HIDUsageName.short(0xE7, display: .text), "RGUI")
        XCTAssertEqual(HIDUsageName.short(0xCD), "PLAY")
        XCTAssertEqual(HIDUsageName.short(0xE9), "VOL+")
        XCTAssertEqual(HIDUsageName.short(0x70), "BRI-")

        XCTAssertTrue(HIDUsageName.isNamed(0x39))
        XCTAssertTrue(HIDUsageName.isNamed(0x9F), "the completed keyboard page names Separator")
        XCTAssertEqual(HIDUsageName.short(0x9F), "SEP")
        XCTAssertFalse(HIDUsageName.isNamed(0xA5), "0xA5 is unassigned on the keyboard page")
        XCTAssertEqual(HIDUsageName.short(0xA5), "0xA5", "an unnamed usage is the number it is")
        XCTAssertEqual(HIDUsageName.short(0x100), "0x100")
    }

    // MARK: - Page-prefixed usages, the way real firmware spells them

    /// ZMK writes a keycode as `page << 16 | id`, so the owner's keyboard reports
    /// `&kp Q` as `0x70014` and `&kp W` as `0x7001A` — the values the hardware run
    /// recorded, and the ones that used to render as hex. The page is decoded and
    /// the id inside it is looked up, so a page prefix changes where a usage lives
    /// and not what it is called.
    func testAPagePrefixedKeyboardUsageIsNamedLikeItsBareUsage() {
        XCTAssertEqual(HIDUsageName.short(0x70014), "Q", "0x70014 is Q (0x14) on the keyboard page")
        XCTAssertEqual(HIDUsageName.short(0x7001A), "W", "0x7001A is W (0x1A) — HID Usage Tables, page 0x07")
        XCTAssertEqual(HIDUsageName.short(0x7001D), "Z")
        XCTAssertEqual(HIDUsageName.short(0x700E2, display: .text), "LALT")
        XCTAssertEqual(HIDUsageName.short(0x700E7, display: .text), "RGUI")
        XCTAssertEqual(HIDUsageName.short(0x70028), "ENT")

        for id in [UInt32(0x04), 0x14, 0x1A, 0x2B, 0xE3] {
            XCTAssertEqual(
                HIDUsageName.short(HIDUsage.usage(page: HIDUsage.keyboardPage, id: id), display: .text),
                HIDUsageName.short(id, display: .text),
                "a keyboard-page prefix must not change the name (id \(id))"
            )
        }
    }

    /// The consumer page is prefixed the same way: ZMK's `&kp C_VOL_UP` is
    /// `ZMK_HID_USAGE(0x0C, HID_USAGE_CONSUMER_VOLUME_INCREMENT)` = `0x0C00E9`.
    func testAPagePrefixedConsumerUsageIsNamedLikeItsBareUsage() {
        XCTAssertEqual(HIDUsageName.short(0x0C00E9), "VOL+")
        XCTAssertEqual(HIDUsageName.short(0x0C00CD), "PLAY")
        XCTAssertEqual(HIDUsageName.short(0x0C006F), "BRI+")
        XCTAssertEqual(
            HIDUsageName.short(HIDUsage.usage(page: HIDUsage.consumerPage, id: 0xE9)),
            HIDUsageName.short(0xE9)
        )
    }

    /// The hex fallback stays honest about the value the device sent: a usage the
    /// catalogue does not know is shown **as sent**, prefix and all, so a label
    /// can be matched against the keyboard's own answer. (0x9F was this test's
    /// example until the keyboard page was completed — it is `SEPARATOR` now, and
    /// `KeycodeCatalogueTests` pins that. 0xA5 is still unassigned.)
    func testAnUnknownUsageShowsTheValueTheDeviceSent() {
        XCTAssertEqual(HIDUsageName.short(0xA5), "0xA5")
        XCTAssertEqual(HIDUsageName.short(0x700A5), "0x700A5", "unknown on the keyboard page, shown as sent")
        XCTAssertFalse(HIDUsageName.isNamed(0x700A5))

        // Page 0x01 (Generic Desktop) is a page this client has no key names on:
        // masking 0x09 into the keyboard table would name a key the device never
        // sent, so the value is shown as sent instead.
        XCTAssertEqual(HIDUsageName.short(0x10009), "0x10009")
        XCTAssertFalse(HIDUsageName.isNamed(0x10009))
    }

    /// The exact sentence the owner's keyboard used to produce, now naming the
    /// key. `Key 1, 0x7001A, KP, Key Press` → `Key 1, W, KP, Key Press`.
    func testARealKeycapLabelNamesAPagePrefixedKey() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 0, param1: 0x7001A, param2: 0),
            position: 1,
            behaviours: behaviours,
            layerNames: layerNames
        )

        XCTAssertEqual(label.primary, "W")
        XCTAssertEqual(label.secondary, "KP")
        XCTAssertEqual(label.accessibility, "Key 1, W, KP, Key Press")
    }

    /// Both cells of a mod-tap, as the keyboard reported them
    /// (`Key 11, 0x70016, MT 0x700E2, Mod-Tap`).
    func testARealModTapLabelNamesBothPagePrefixedUsages() {
        let label = BindingLabel.keycap(
            for: BindingValue(behaviorID: 7, param1: 0x700E2, param2: 0x70016),
            position: 11,
            behaviours: behaviours,
            layerNames: layerNames,
            display: .text
        )

        XCTAssertEqual(label.primary, "S")
        XCTAssertEqual(label.secondary, "MT LALT")
        XCTAssertEqual(label.accessibility, "Key 11, S, MT LALT, Mod Tap")
    }

    /// The bare spelling is untouched: it is what the Synthetic Temper sends and
    /// what every demo fixture and every other test in this file depends on.
    func testBareUsagesAreReadExactlyAsBefore() {
        XCTAssertEqual(HIDUsage.keyboardPage, 0x07)
        XCTAssertEqual(HIDUsage.consumerPage, 0x0C)
        XCTAssertFalse(HIDUsage.isPaged(0x14), "a bare id carries no page")
        XCTAssertTrue(HIDUsage.isPaged(0x70014))
        XCTAssertEqual(HIDUsage.id(of: 0x70014), 0x14)
        XCTAssertEqual(HIDUsage.usage(page: 0x07, id: 0x14), 0x70014)
    }
}
