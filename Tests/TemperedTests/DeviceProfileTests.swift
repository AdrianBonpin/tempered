import SwiftProtobuf
import XCTest
@testable import Tempered

/// Ticket 18: a Temper feels configured on first connect.
///
/// Three layers, each pinned where it can be:
///
/// - **Recognition** is a pure function of the reported name
///   (`DeviceProfile.applied(toReportedName:)`): the Temper's name matches, near
///   misses and stock keyboards do not.
/// - **Application** is two decisions, both pure and both tested without a device —
///   which Physical Layout is drawn (`PhysicalLayoutChoice`) and what a freshly
///   chosen behaviour starts with (`PickerDefaults` through
///   `BehaviourParameterEditor.preferredParameter(from:...)`).
/// - **The session** applies exactly that, from the name `core.get_device_info`
///   reported, through the same call Demo Mode takes
///   (`EditorSession.startDemo` → `begin`), and drops it on the way out.
@MainActor
final class DeviceProfileTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A layout that is not the Temper's: two keys, no rotations, its own name.
    private var foreignLayout: PhysicalLayoutShape {
        PhysicalLayoutShape(
            name: "Split 4x6",
            keys: [
                KeyPhysicalAttributes(width: 100, height: 100, x: 0, y: 0, r: 0, rx: 0, ry: 0),
                KeyPhysicalAttributes(width: 100, height: 100, x: 100, y: 0, r: 0, rx: 0, ry: 0),
            ]
        )
    }

    private var bundledLayout: PhysicalLayoutShape { DeviceProfile.temper.bundledLayout }

    // MARK: - Criterion 2: recognition keys off the reported device name

    func testTheNameATemperReportsIsRecognised() {
        XCTAssertEqual(
            DeviceProfile.applied(toReportedName: "RanTemper"), .temper,
            "CONFIG_ZMK_KEYBOARD_NAME, as core.get_device_info reports it"
        )
        XCTAssertEqual(DeviceProfile.applied(toReportedName: "RanTemper")?.keyboard, .temper)

        // One definition of the string, so the fixture that reports it and the rule
        // that matches it cannot drift apart.
        XCTAssertEqual(TemperProfile.deviceName, "RanTemper")
        XCTAssertEqual(TemperProfile.deviceName, DeviceProfile.KeyboardModel.temper.reportedName)
    }

    /// Near misses are near misses. Every one of these is a string some other build
    /// could report, and a profile that matched it would draw the Temper's 36 keys
    /// over a board that may have a different geometry.
    func testNearMissesAreNotTheTemper() {
        let nearMisses = [
            "rantemper",       // case is the keyboard's own; a literal C string
            "RANTEMPER",
            "RanTemper-1",     // someone else's build with its own name
            "RanTemper2",
            "RanTemper_BLE",
            "RanTemper BLE",
            "Ran Temper",      // inner whitespace is never normalised
            "The RanTemper",
            "xRanTemper",
            "Temper",          // the app's name, not the firmware's
        ]

        for name in nearMisses {
            XCTAssertNil(
                DeviceProfile.applied(toReportedName: name),
                "\(name.debugDescription) is not the Temper"
            )
        }
    }

    /// Surrounding whitespace is trimmed — a Kconfig string with a stray newline is
    /// the same board — and nothing else about the string is.
    func testSurroundingWhitespaceIsIgnoredButNothingInsideTheNameIs() {
        for name in [" RanTemper", "RanTemper\n", "\tRanTemper  ", "RanTemper\r\n"] {
            XCTAssertEqual(
                DeviceProfile.applied(toReportedName: name), .temper,
                "\(name.debugDescription) is the Temper with a stray space or newline"
            )
        }
        XCTAssertNil(DeviceProfile.applied(toReportedName: " Ran Temper "), "the space inside is not a stray one")
    }

    /// The negative half of the feature: a keyboard Tempered does not know gets
    /// nothing — no bundled layout, no picker defaults — and the canvas draws exactly
    /// what it reported.
    func testAStockKeyboardGetsNoProfile() {
        for name in ["Lucky65", "Corne", "Corne LP", "Planck", "ZMK Keyboard", ""] {
            XCTAssertNil(DeviceProfile.applied(toReportedName: name), "\(name.debugDescription) is not the Temper")
        }

        // …and with no profile the layout rule is the one the canvas has always had:
        // the keyboard's own answer, or nothing at all.
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(activeIndex: 0, reported: [foreignLayout], bundled: nil),
            .reported(index: 0)
        )
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(activeIndex: 9, reported: [foreignLayout, bundledLayout], bundled: nil),
            .reported(index: 0),
            "no profile: an out-of-range index falls back to the first layout, as before"
        )
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(activeIndex: 0, reported: [], bundled: nil),
            .none
        )
    }

    // MARK: - Criterion 1: which layout is the drawn layout

    /// The Temper declares one layout and reports it active, so the profile's copy is
    /// the drawn layout — and the choice records that the profile confirmed it rather
    /// than that a coincidence of index did.
    func testTheBundledLayoutIsTheChoiceWhenTheKeyboardReportsIt() {
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(activeIndex: 0, reported: [bundledLayout], bundled: bundledLayout),
            .bundled(reportedIndex: 0)
        )
        XCTAssertTrue(
            PhysicalLayoutChoice.choose(activeIndex: 0, reported: [bundledLayout], bundled: bundledLayout)
                .isProfileChoice
        )
    }

    /// Where the two disagree, the keyboard wins. A board that reports a layout
    /// Tempered does not recognise is telling us about itself, and drawing the bundled
    /// keys over it would misdraw the keyboard the user is looking at.
    func testTheKeyboardsOwnLayoutWinsWhereItDiffersFromTheBundledOne() {
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(activeIndex: 0, reported: [foreignLayout], bundled: bundledLayout),
            .reported(index: 0)
        )
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(
                activeIndex: 0,
                reported: [foreignLayout, bundledLayout],
                bundled: bundledLayout
            ),
            .reported(index: 0),
            "a valid active index is confirmed at most — never overruled"
        )
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(
                activeIndex: 1,
                reported: [foreignLayout, bundledLayout],
                bundled: bundledLayout
            ),
            .bundled(reportedIndex: 1),
            "…and when it does name the bundled one, that is the confirmation"
        )
    }

    /// The one case that used to be guessed at: an `active_layout_index` outside the
    /// list. A recognised keyboard's bundled copy is preferred over "whichever layout
    /// is first".
    func testAnOutOfRangeActiveIndexPrefersTheBundledCopyTheKeyboardOffers() {
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(
                activeIndex: 9,
                reported: [foreignLayout, bundledLayout],
                bundled: bundledLayout
            ),
            .bundled(reportedIndex: 1)
        )
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(activeIndex: 9, reported: [foreignLayout], bundled: bundledLayout),
            .reported(index: 0),
            "the keyboard offers no bundled layout, so there is nothing to prefer"
        )
    }

    /// The profile is a fallback as well as a preference: a recognised Temper that
    /// reports no layout at all is drawn on the geometry Tempered generated from its
    /// firmware, where an unrecognised keyboard still gets nothing to draw.
    func testAKeyboardThatReportsNoLayoutDrawsTheBundledOneOnlyWhenItHasAProfile() {
        XCTAssertEqual(
            PhysicalLayoutChoice.choose(activeIndex: 0, reported: [], bundled: bundledLayout),
            .bundled(reportedIndex: nil)
        )
        XCTAssertEqual(PhysicalLayoutChoice.choose(activeIndex: 0, reported: [], bundled: nil), .none)
    }

    /// The bundled layout is the generated one — 36 keys, the declared rotations — so
    /// "the profile supplies the layout" and "the canvas draws the real board" are the
    /// same statement.
    func testTheBundledLayoutIsTheGeneratedTemperLayout() {
        XCTAssertEqual(bundledLayout.name, TemperLayout.name)
        XCTAssertEqual(bundledLayout.geometry.keycaps.count, TemperProfile.keyPositionCount)
        XCTAssertEqual(
            bundledLayout.geometry.keycaps.filter(\.rotationDegrees.isZero).count,
            32,
            "four thumb keys rotate; the other 32 do not"
        )
    }

    // MARK: - Criterion 1: the Behaviour Picker's defaults

    /// A layer parameter starts on the base layer for a Temper, whatever order the
    /// keyboard listed its layers in; on an unknown keyboard it starts on the first one
    /// listed, which is the metadata's own rule.
    func testPickerDefaultsComeFromTheProfileForATemper() {
        let momentary = BehaviourMetadataFixtures.metadata(
            id: TemperBehaviour.momentaryLayer.localID,
            name: "Momentary Layer",
            param1: [BehaviourMetadataFixtures.layer(name: "Layer")]
        )
        // Layers reported out of their devicetree order — `keymap.move_layer` can do
        // this (ticket 12), which is why a layer is addressed by id everywhere else.
        let layerIDs: [UInt32] = [3, 0, 1, 2]

        let fromMetadata = BehaviourDraft(metadata: momentary, layerIDs: layerIDs)
        XCTAssertEqual(
            fromMetadata.binding.param1, 3,
            "no profile: the metadata's rule is the first layer the keyboard listed"
        )

        let fromProfile = BehaviourDraft(
            metadata: momentary,
            layerIDs: layerIDs,
            defaults: DeviceProfile.temper.pickerDefaults
        )
        XCTAssertEqual(
            fromProfile.binding.param1, 0,
            "the Temper profile's base layer — KEY, the layer config/temper.keymap binds first"
        )
    }

    /// A key parameter starts on `A`, in the spelling this device uses: `0x70004` on
    /// firmware that prefixes the page, `0x04` on the Synthetic Device's bare ids. The
    /// profile's default is a usage id, not a literal, so it travels in whichever
    /// spelling the session is already writing.
    func testAProfileUsageDefaultIsWrittenInTheDevicesOwnSpelling() {
        let keyPress = BehaviourMetadataFixtures.metadata(
            id: TemperBehaviour.keyPress.localID,
            name: "Key Press",
            param1: [BehaviourMetadataFixtures.usage()]
        )

        let bare = BehaviourDraft(
            metadata: keyPress,
            layerIDs: [0],
            usageEncoding: .bare,
            defaults: DeviceProfile.temper.pickerDefaults
        )
        XCTAssertEqual(bare.binding.param1, HIDUsageName.firstKeyboardUsage)

        let pagePrefixed = BehaviourDraft(
            metadata: keyPress,
            layerIDs: [0],
            usageEncoding: .pagePrefixed,
            defaults: DeviceProfile.temper.pickerDefaults
        )
        XCTAssertEqual(pagePrefixed.binding.param1, 0x70004, "the same key in the device's own spelling")
    }

    /// A profile default is a preference, never an override: a value the keyboard's
    /// own metadata does not admit is not offered, and the metadata's answer stands.
    /// This is what keeps a profile from ever putting a number on the wire that the
    /// keyboard would refuse.
    func testAProfileDefaultTheKeyboardCannotAcceptIsNotUsed() {
        let momentary = BehaviourMetadataFixtures.metadata(
            id: TemperBehaviour.momentaryLayer.localID,
            name: "Momentary Layer",
            param1: [BehaviourMetadataFixtures.layer()]
        )
        let missingBaseLayer = BehaviourDraft(
            metadata: momentary,
            layerIDs: [1, 2],
            defaults: DeviceProfile.temper.pickerDefaults
        )
        XCTAssertEqual(
            missingBaseLayer.binding.param1, 1,
            "layer 0 was not reported, so the metadata's first layer is the only valid default"
        )

        // A parameter bounded to the consumer page only: the profile's keyboard-page
        // usage is not in that domain, so the metadata's consumer floor stands.
        let consumerOnly = BehaviourMetadataFixtures.metadata(
            id: 99,
            name: "Consumer Key",
            param1: [BehaviourMetadataFixtures.usage(keyboardMax: 0, consumerMax: 0x29C)]
        )
        let fromMetadata = BehaviourDraft(metadata: consumerOnly, layerIDs: [0])
        let fromProfile = BehaviourDraft(
            metadata: consumerOnly,
            layerIDs: [0],
            defaults: DeviceProfile.temper.pickerDefaults
        )
        XCTAssertEqual(fromProfile.binding.param1, fromMetadata.binding.param1)
        XCTAssertNotEqual(
            fromProfile.binding.param1, HIDUsageName.firstKeyboardUsage,
            "0x04 is not on the page this domain admits"
        )
    }

    /// The picker defaults are the profile's *only* contribution to a draft: a
    /// behaviour whose pre-fill the metadata already settles (a range's lower bound)
    /// is unchanged by them, so a profile can never invent an opinion the keyboard
    /// did not describe.
    func testAProfileHasNoOpinionOnABehavioursOwnShape() {
        let bounded = BehaviourMetadataFixtures.metadata(
            id: 98,
            name: "Bounded",
            param1: [BehaviourMetadataFixtures.range(10, 20)]
        )
        let fromMetadata = BehaviourDraft(metadata: bounded, layerIDs: [0])
        let fromProfile = BehaviourDraft(
            metadata: bounded,
            layerIDs: [0],
            defaults: DeviceProfile.temper.pickerDefaults
        )
        XCTAssertEqual(fromProfile.binding, fromMetadata.binding)
        XCTAssertEqual(fromProfile.binding.param1, 10)
    }

    // MARK: - Criterion 3: the session applies it, and only for the session

    /// Demo Mode's Temper persona goes through the same call a real keyboard does —
    /// `startDemo` reaches `begin`, which recognises the name `core.get_device_info`
    /// answered — so a demo session is not a shortcut around the profile.
    func testADemoTemperSessionAppliesTheProfileAndLeavingDropsIt() async {
        let session = EditorSession()
        XCTAssertNil(session.deviceProfile, "nothing is recognised before a session")

        await session.startDemo(.temper)
        XCTAssertEqual(session.deviceName, TemperProfile.deviceName, "the name the Synthetic Device reports")
        XCTAssertEqual(session.deviceProfile, .temper, "recognised from that name, not from the persona")

        session.leave()
        XCTAssertNil(session.deviceProfile, "leaving drops the profile with everything else the session owned")

        await session.startDemo(.temper)
        XCTAssertEqual(session.deviceProfile, .temper, "applying is idempotent: twice is once")
        session.leave()
        XCTAssertNil(session.deviceProfile)
    }

    /// The locked Temper persona is the same keyboard, so it recognises the same way —
    /// the profile is not a reward for being unlocked, and it is in place while the
    /// canvas is still refused by the lock.
    func testALockedTemperSessionAppliesTheSameProfile() async {
        let session = EditorSession()
        await session.startDemo(.lockedTemper)

        XCTAssertTrue(session.isLocked)
        XCTAssertEqual(session.deviceProfile, .temper)
        session.leave()
        XCTAssertNil(session.deviceProfile)
    }

    // MARK: - Criterion 1 and 3, end to end: the canvas a Temper session is handed

    /// The whole chain, on Demo Mode's Temper: the session recognises the reported
    /// name, the canvas load is handed the profile, the drawn layout is the bundled
    /// one, and the picker's drafts carry the profile's defaults.
    func testADemoTemperSessionDrawsTheBundledLayout() async throws {
        let session = EditorSession()
        await session.startDemo(.temper)
        let client = try XCTUnwrap(session.studioClient)

        let model = KeymapModel()
        await model.load(using: client, profile: session.deviceProfile)

        let document = try XCTUnwrap(model.document, "the Temper answers every keymap read")
        XCTAssertEqual(model.deviceProfile, .temper)
        XCTAssertEqual(document.layoutChoice, .bundled(reportedIndex: 0))
        XCTAssertEqual(document.layoutName, TemperLayout.name)
        XCTAssertEqual(
            document.geometry, bundledLayout.geometry,
            "the drawn layout is the bundled one, key for key"
        )
        XCTAssertEqual(document.geometry.keycaps.count, TemperProfile.keyPositionCount)
        XCTAssertEqual(model.activeLayer?.displayName, "KEY", "…and the picker's base layer is on screen")
    }

    /// A keyboard with someone else's name, driven through a real `StudioClient`
    /// against the Synthetic Device: nothing is recognised, so nothing is added. The
    /// canvas draws what the keyboard reported, and the drafts are the metadata's own.
    func testASessionAgainstAnotherKeyboardAddsNothing() async throws {
        let harness = SyntheticDeviceHarness(persona: .otherKeyboard)
        let info = try await harness.connect()

        XCTAssertEqual(info.name, "Lucky65", "the name this board reports for itself")
        let profile = DeviceProfile.applied(toReportedName: info.name)
        XCTAssertNil(profile, "somebody else's keyboard gets no Temper profile")

        let model = KeymapModel()
        await model.load(using: harness.client, profile: profile)

        let document = try XCTUnwrap(model.document, "the upstream Studio surface still answers")
        XCTAssertNil(model.deviceProfile)
        XCTAssertEqual(
            document.layoutChoice, .reported(index: 0),
            "the canvas draws the layout the keyboard reported — not a bundled copy"
        )
        XCTAssertEqual(document.geometry.keycaps.count, 36, "its own geometry, unchanged")
    }

    /// The stock-firmware persona is the **same board**: it reports `RanTemper` and so
    /// recognises. A profile is a fact about the keyboard, not about its firmware, which
    /// is why the negative case above needs a board with a different name.
    func testTheTemperRunningStockFirmwareIsStillATemper() async throws {
        let harness = SyntheticDeviceHarness(persona: .stockUpstream)
        let info = try await harness.connect()

        XCTAssertEqual(DeviceProfile.applied(toReportedName: info.name), .temper)
    }
}
