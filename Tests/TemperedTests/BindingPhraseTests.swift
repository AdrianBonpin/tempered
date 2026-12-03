import SwiftProtobuf
import XCTest
@testable import Tempered

/// Pins the plain-English sentence for a binding, from the keyboard's own
/// behaviour metadata.
///
/// Every fixture below is written by hand from the shapes the protocol can
/// express — a display name, parameter names, and one domain per cell — and every
/// **expected sentence is written out by hand as a literal**. None of them is
/// computed by a helper this file shares with the implementation: a test that
/// built its expectation out of `BindingPhrase`'s own pieces would pass while the
/// sentence was wrong.
///
/// The domains are the ones the Temper's firmware reports
/// (`behaviors.get_behavior_details`): a HID usage bounded at
/// `keyboard_max` 0xE7 / `consumer_max` 0x29C, a modifiers-only usage (consumer
/// max 0), a layer id, and bounded ranges for the commands.
final class BindingPhraseTests: XCTestCase {
    // MARK: - The metadata fixtures

    /// A HID usage cell accepting both pages, as `&kp`, `&sk` and the pool's
    /// hold-taps report it.
    private static let keyUsage = BehaviourParameterValueDomain.hidUsage(
        keyboardMax: 0xE7,
        consumerMax: 0x29C
    )

    private static func usageCell(_ name: String) -> BehaviourParameter {
        BehaviourParameter(name: name, domains: [keyUsage])
    }

    private static func layerCell(_ name: String) -> BehaviourParameter {
        BehaviourParameter(name: name, domains: [.layerID])
    }

    private static func rangeCell(_ name: String, _ minimum: Int32, _ maximum: Int32) -> BehaviourParameter {
        BehaviourParameter(name: name, domains: [.range(minimum: minimum, maximum: maximum)])
    }

    /// The behaviour families, described the way a keyboard describes them. The
    /// ids are the Synthetic Temper's local ids so the fixtures read against the
    /// device's table, but nothing here is keyed on them: the sentences below are
    /// produced by the metadata.
    private let behaviours: [UInt32: BehaviourMetadata] = [
        // `&kp` — one key, both HID pages.
        0: BehaviourMetadata(
            id: 0,
            displayName: "Key Press",
            parameters: [usageCell("Key")]
        ),
        // `&trans`, `&none`, `&studio_unlock` — no cells at all.
        2: BehaviourMetadata(id: 2, displayName: "Transparent", parameters: []),
        12: BehaviourMetadata(id: 12, displayName: "Studio Unlock", parameters: []),
        // `&mo` — one layer.
        3: BehaviourMetadata(
            id: 3,
            displayName: "Momentary Layer",
            parameters: [layerCell("Layer")]
        ),
        // `&lt` — the layer is held, the key is tapped.
        6: BehaviourMetadata(
            id: 6,
            displayName: "Layer Tap",
            parameters: [layerCell("Layer"), usageCell("Key")]
        ),
        // `&mt` — a modifiers-only cell, then the tapped key.
        7: BehaviourMetadata(
            id: 7,
            displayName: "Mod Tap",
            parameters: [
                BehaviourParameter(
                    name: "Modifiers",
                    domains: [.hidUsage(keyboardMax: 0xE7, consumerMax: 0)]
                ),
                usageCell("Key"),
            ]
        ),
        // `&bt` — two numbers, which are not a hold-tap.
        10: BehaviourMetadata(
            id: 10,
            displayName: "Bluetooth",
            parameters: [rangeCell("Command", 0, 4), rangeCell("Profile", 0, 4)]
        ),
        // `&out` — one number.
        11: BehaviourMetadata(
            id: 11,
            displayName: "Output Selection",
            parameters: [rangeCell("Output", 0, 2)]
        ),
        // The fork's runtime pool: a claimed hold-tap, named by the user, with two
        // key cells (`hold_tap_parameter_metadata` borrows `&kp`'s description).
        15: BehaviourMetadata(
            id: 15,
            displayName: "Numpad Hold",
            parameters: [usageCell("Key"), usageCell("Key")]
        ),
        // A behaviour whose parameters the device never named: the words come
        // from the domains instead.
        20: BehaviourMetadata(
            id: 20,
            displayName: "Unknown Layer Thing",
            parameters: [BehaviourParameter(name: "", domains: [.layerID])]
        ),
        // A cell that is a closed set of values — the protocol's "enumeration".
        21: BehaviourMetadata(
            id: 21,
            displayName: "Pick One",
            parameters: [
                BehaviourParameter(name: "Choice", domains: [.constant(1), .constant(2)])
            ]
        ),
    ]

    private let layerNames: [UInt32: String] = [
        0: "KEY", 1: "CTL", 2: "NAV", 3: "NUM", 4: "FUN", 5: "FPS", 6: "FRG",
    ]

    /// The sentences here are about the grammar, not about which glyph a modifier
    /// takes, so they are composed in the **text** convention (`ModifierDisplay`);
    /// the three conventions' own spellings are `ModifierDisplayTests`'.
    private func phrase(_ binding: BindingValue) -> String {
        BindingPhrase.phrase(
            for: binding,
            behaviours: behaviours,
            layerNames: layerNames,
            display: .text
        )
    }

    // MARK: - Criterion 1: hold/tap, in plain English

    /// `&lt 2 TAB` — the layer is held, the key is tapped. The layer is named by
    /// the keymap's display name, the key by its HID usage name.
    func testALayerTapReadsAsHoldAndTap() {
        let sentence = phrase(BindingValue(behaviorID: 6, param1: 2, param2: 0x2B))

        XCTAssertEqual(sentence, "Layer Tap: Hold = NAV, Tap = Tab")
    }

    /// The same binding as real firmware spells it: the tap key carries its page,
    /// `ZMK_HID_USAGE(0x07, 0x2B) = 0x7002B`. Both spellings must read identically,
    /// or every key on the owner's keyboard is described by hex.
    func testALayerTapReadsTheSameWithPagePrefixedUsages() {
        let sentence = phrase(BindingValue(behaviorID: 6, param1: 2, param2: 0x7002B))

        XCTAssertEqual(sentence, "Layer Tap: Hold = NAV, Tap = Tab")
    }

    /// `&mt LEFT_GUI A` — the modifier is held, the letter tapped.
    func testAModTapReadsTheHeldModifierAndTheTappedKey() {
        let sentence = phrase(BindingValue(behaviorID: 7, param1: 0xE3, param2: 0x04))

        XCTAssertEqual(sentence, "Mod Tap: Hold = Left GUI, Tap = A")
    }

    /// A layer-tap with no tap key at all: the wire says zero, and the sentence
    /// says so rather than ending in a dangling "=".
    func testAnEmptyCellSaysThereIsNoKey() {
        let sentence = phrase(BindingValue(behaviorID: 6, param1: 6, param2: 0))

        XCTAssertEqual(sentence, "Layer Tap: Hold = FRG, Tap = no key")
    }

    // MARK: - Criterion 2: usages by human name

    /// `&mo 2` — one layer, named the way the keyboard names it.
    func testAMomentaryLayerNamesItsLayer() {
        let sentence = phrase(BindingValue(behaviorID: 3, param1: 2, param2: 0))

        XCTAssertEqual(sentence, "Momentary Layer: Layer = NAV")
    }

    /// A layer the document does not have falls back to the number rather than to
    /// an empty word.
    func testALayerOutsideTheDocumentFallsBackToItsNumber() {
        let sentence = phrase(BindingValue(behaviorID: 3, param1: 9, param2: 0))

        XCTAssertEqual(sentence, "Momentary Layer: Layer = Layer 9")
    }

    /// `&kp SPACE`, page-prefixed as firmware writes it.
    func testAPlainKeyPressReadsTheKeysName() {
        let sentence = phrase(BindingValue(behaviorID: 0, param1: 0x7002C, param2: 0))

        XCTAssertEqual(sentence, "Space")
    }

    /// `&kp ESC` in the Synthetic Temper's bare spelling: the same words.
    func testABareUsageIsNamedLikeAPagePrefixedOne() {
        let sentence = phrase(BindingValue(behaviorID: 0, param1: 0x29, param2: 0))

        XCTAssertEqual(sentence, "Escape")
    }

    /// A consumer key — `&kp C_VOL_UP`, `0x0C00E9` on the wire — is named from the
    /// consumer page, not read as a keyboard-page id.
    func testAConsumerUsageIsNamedFromTheConsumerPage() {
        let sentence = phrase(BindingValue(behaviorID: 0, param1: 0x0C00E9, param2: 0))

        XCTAssertEqual(sentence, "Volume Up")
    }

    /// An unknown usage reads "Unknown usage" — never an empty string, never a
    /// confident guess, and never hex as the sentence's subject. The value the
    /// device sent stays available as technical micro copy
    /// (`HIDUsageName.technical`), which is what a tooltip or a keycap's small
    /// line shows beside it.
    func testAnUnknownUsageReadsAsUnknownUsage() {
        XCTAssertEqual(
            phrase(BindingValue(behaviorID: 0, param1: 0xA5, param2: 0)),
            "Unknown usage"
        )
        XCTAssertEqual(
            phrase(BindingValue(behaviorID: 0, param1: 0x700A5, param2: 0)),
            "Unknown usage"
        )
        XCTAssertEqual(HIDUsageName.technical(0x700A5), "0x700A5", "the value is not lost")
    }

    /// `&kp 0` — the wire's "no key in this cell" is not a hex zero on a key's
    /// sentence: the behaviour's name is what is left to say.
    func testAKeyPressWithNoKeyReadsAsItsBehaviour() {
        let sentence = phrase(BindingValue(behaviorID: 0, param1: 0, param2: 0))

        XCTAssertEqual(sentence, "Key Press")
    }

    // MARK: - Criterion 3: every family, including the runtime pool

    /// A behaviour with no parameters says its own name — `&trans`, `&studio_unlock`
    /// and the other parameterless behaviours of the profile.
    func testAParameterlessBehaviourReadsItsDisplayName() {
        XCTAssertEqual(phrase(BindingValue(behaviorID: 12, param1: 0, param2: 0)), "Studio Unlock")
        XCTAssertEqual(phrase(BindingValue(behaviorID: 2, param1: 0, param2: 0)), "Transparent")
    }

    /// The fork's runtime pool: a claimed hold-tap is a behaviour this client has
    /// no table entry for, and it still reads by the display name the device gave
    /// it plus the cells its metadata declares.
    func testACustomHoldTapReadsByItsDisplayName() {
        let sentence = phrase(BindingValue(behaviorID: 15, param1: 0x04, param2: 0x05))

        XCTAssertEqual(sentence, "Numpad Hold: Hold = A, Tap = B")
    }

    /// Two numbers are not a hold-tap, whatever the behaviour is called: the
    /// sentence says which parameter is which, because "Hold = 2" would be a lie.
    func testTwoNumberOfParametersReadByTheirOwnNames() {
        let sentence = phrase(BindingValue(behaviorID: 10, param1: 2, param2: 1))

        XCTAssertEqual(sentence, "Bluetooth: Command = 2, Profile = 1")
    }

    /// A binding whose behaviour reports **alternatives** is read in the shape it actually
    /// takes, with the keyboard's own names for the values: `&bt BT_SEL 1` reads as the
    /// command and its profile — not as a number, and not as a shape with a stray profile
    /// cell on a command that takes none.
    func testAnAlternativeShapeIsReadWithTheDevicesOwnValueNames() {
        let bluetooth: [UInt32: BehaviourMetadata] = [10: BehaviourMetadataFixtures.bluetooth]

        func sentence(_ param1: UInt32, _ param2: UInt32) -> String {
            BindingPhrase.phrase(
                for: BindingValue(behaviorID: 10, param1: param1, param2: param2),
                behaviours: bluetooth,
                layerNames: layerNames,
                display: .text
            )
        }

        XCTAssertEqual(sentence(3, 1), "Bluetooth: Command = Select Profile, Profile = 1")
        XCTAssertEqual(sentence(5, 0), "Bluetooth: Command = Disconnect Profile, Profile = 0")
        XCTAssertEqual(
            sentence(0, 0),
            "Bluetooth: Command = Clear Selected Profile",
            "a no-argument command has one cell, and the sentence says one"
        )
    }

    /// A value the keyboard never named reads as its number — the truth, not a placeholder.
    func testAValueTheKeyboardNeverNamedReadsAsItsNumber() {
        let unnamed: [UInt32: BehaviourMetadata] = [
            21: BehaviourMetadata(
                id: 21,
                displayName: "Pick One",
                parameters: [BehaviourParameter(name: "Mode", domains: [.constant(1), .constant(2)])]
            ),
        ]
        let sentence = BindingPhrase.phrase(
            for: BindingValue(behaviorID: 21, param1: 2, param2: 0),
            behaviours: unnamed,
            layerNames: layerNames,
            display: .text
        )
        XCTAssertEqual(sentence, "Pick One: Mode = 2")
    }

    /// One number, one name.
    func testASingleNumberOfParameterReadsByName() {
        let sentence = phrase(BindingValue(behaviorID: 11, param1: 2, param2: 0))

        XCTAssertEqual(sentence, "Output Selection: Output = 2")
    }

    /// A parameter the device never named is called by the word its domain
    /// implies — the same word `BehaviourCatalog` groups it under.
    func testAnUnnamedParameterIsCalledByItsDomain() {
        let sentence = phrase(BindingValue(behaviorID: 20, param1: 1, param2: 0))

        XCTAssertEqual(sentence, "Unknown Layer Thing: Layer = CTL")
    }

    /// A closed set of values has no names in the protocol, so the value is what
    /// is said.
    func testAnEnumerationCellReadsItsValue() {
        let sentence = phrase(BindingValue(behaviorID: 21, param1: 2, param2: 0))

        XCTAssertEqual(sentence, "Pick One: Choice = 2")
    }

    /// A behaviour the device never described degrades to its id: no crash, no
    /// invented sentence, and never an empty string.
    func testAnUndescribedBehaviourReadsItsId() {
        XCTAssertEqual(
            phrase(BindingValue(behaviorID: 99, param1: 0x2C, param2: 0)),
            "Behaviour #99"
        )
        XCTAssertEqual(
            phrase(BindingValue(behaviorID: -1, param1: 0, param2: 0)),
            "Behaviour #-1"
        )
    }

    /// Every behaviour family the Synthetic Temper actually serves — the built-in
    /// table and the runtime pool's two kinds — yields a sentence, and none of
    /// them falls back to an id.
    ///
    /// This is the coverage test the fixtures above cannot be: it walks the
    /// device's own metadata, so a behaviour added to `TemperBehaviour` is
    /// described here without a line being added to this test.
    func testEveryBehaviourTheDeviceServesYieldsAPhrase() {
        var metadata: [UInt32: BehaviourMetadata] = [:]

        for behaviour in TemperBehaviour.allCases {
            metadata[behaviour.localID] = BehaviourMetadata(Zmk_Behaviors_GetBehaviorDetailsResponse.with {
                $0.id = behaviour.localID
                $0.displayName = behaviour.displayName
                $0.metadata = behaviour.metadata
            })
        }

        // The runtime pool, local ids after the built-in table: one claimed
        // hold-tap and one claimed sticky key, described by the fork's own
        // metadata for each kind.
        let poolStart = (TemperProfile.behaviours.map(\.localID).max() ?? 0) + 1
        for (offset, kind) in TemperForkPool.customBehaviourKinds.enumerated() {
            let id = poolStart + UInt32(offset)
            metadata[id] = BehaviourMetadata(Zmk_Behaviors_GetBehaviorDetailsResponse.with {
                $0.id = id
                $0.displayName = "Custom \(kind.rawValue)"
                $0.metadata = kind.parameterMetadata
            })
        }

        XCTAssertEqual(metadata.count, TemperBehaviour.allCases.count + 2)

        for id in metadata.keys.sorted() {
            // `A` and `Space` are both named usages, and `1` is a layer in
            // `layerNames`, so no cell in this walk has to fall back to hex.
            let binding = BindingValue(behaviorID: Int32(id), param1: 0x04, param2: 0x2C)
            let sentence = BindingPhrase.phrase(
                for: binding,
                behaviours: metadata,
                layerNames: layerNames
            )
            let displayName = metadata[id]?.displayName ?? ""

            XCTAssertFalse(sentence.isEmpty, "behaviour \(id) must have a sentence")
            XCTAssertFalse(
                sentence.hasPrefix("Behaviour #"),
                "behaviour \(id) is described by the device, so it must not fall back to its id"
            )
            XCTAssertFalse(
                sentence.contains("0x"),
                "every cell here is a named usage or a layer, so nothing should read as hex: got \(sentence)"
            )
            XCTAssertTrue(
                sentence.hasPrefix(displayName) || sentence == "A",
                "behaviour \(id)'s sentence should either name it or be the one key it carries: got \(sentence)"
            )
        }
    }
}
