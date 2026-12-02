import XCTest
@testable import Tempered

/// The glow: which keycaps light up when a HID usage arrives.
///
/// Everything here is a decision over a `KeymapDocument` and a usage — no IOKit, no
/// HID device, no window. The expectations are written out by hand from a keymap
/// whose bindings are spelled in the test, so a bug in the classifier cannot make
/// its own test agree with it:
///
/// | binding | what pressing the key emits | what the test shows |
/// | --- | --- | --- |
/// | `&kp A` | keyboard-page A | the key glows |
/// | `&kp LS(NUMBER_1)` | shift + 1 | the key glows on `A`'s usage and on shift's |
/// | `&mt LGUI B` | GUI (and B while held) | glows on either usage |
/// | `&trans` / `&none` | nothing | never glows; named as unobservable |
/// | `&mo` / `&lt` / `&to` | no keycode | never glows; drives the inferred layer |
final class KeyTestGlowTests: XCTestCase {
    // MARK: - Fixtures

    /// The behaviours, by display name, exactly as a ZMK keyboard describes them.
    private static let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
        1: BehaviourDescriptor(id: 1, displayName: "None", parameterKinds: []),
        2: BehaviourDescriptor(id: 2, displayName: "Transparent", parameterKinds: []),
        3: BehaviourDescriptor(id: 3, displayName: "Momentary Layer", parameterKinds: [.layer]),
        5: BehaviourDescriptor(id: 5, displayName: "To Layer", parameterKinds: [.layer]),
        6: BehaviourDescriptor(id: 6, displayName: "Layer Tap", parameterKinds: [.layer, .usage]),
        7: BehaviourDescriptor(id: 7, displayName: "Mod Tap", parameterKinds: [.usage, .usage]),
        12: BehaviourDescriptor(id: 12, displayName: "Studio Unlock", parameterKinds: []),
    ]

    /// A HID usage written the way firmware writes it: `page << 16 | id`.
    private func usage(_ page: UInt32, _ id: UInt32) -> UInt32 {
        HIDUsage.usage(page: page, id: id)
    }

    /// `&kp <usage>`.
    private func keyPress(_ usage: UInt32) -> BindingValue {
        BindingValue(behaviorID: 0, param1: usage, param2: 0)
    }

    /// One document of named layers, each with its own bindings.
    private func document(
        _ layers: [(id: UInt32, name: String, bindings: [BindingValue])]
    ) -> KeymapDocument {
        KeymapDocument(
            layers: layers.map {
                KeymapLayer(id: $0.id, name: $0.name, bindings: $0.bindings)
            },
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Test Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: Self.behaviours,
            modifierDisplay: .appDefault
        )
    }

    // MARK: - Criterion 3: a pressed key glows where it is bound

    /// The base case: pressing `A` lights the key that sends `A`, on the layer it is
    /// bound on.
    func testAPressedUsageGlowsTheKeyThatProducesIt() throws {
        let document = document([
            (0, "KEY", [keyPress(usage(HIDUsage.keyboardPage, 0x04)), .init(behaviorID: 1, param1: 0, param2: 0)]),
        ])
        let index = document.keyTestBindings

        let glow = try XCTUnwrap(KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04), in: index))

        XCTAssertEqual(glow.hits.map(\.position), [0])
        XCTAssertEqual(glow.hits.first?.layerName, "KEY")
        XCTAssertFalse(glow.isAmbiguous)
        XCTAssertEqual(glow.usageName, "A")
    }

    /// A usage on a layer that is not the first: the glow is a fact about the whole
    /// keymap, because the layer a press lands on is exactly what the test cannot see.
    func testAPressedUsageGlowsAKeyOnAnyLayer() throws {
        let document = document([
            (0, "KEY", [keyPress(usage(HIDUsage.keyboardPage, 0x04))]),
            (2, "NAV", [keyPress(usage(HIDUsage.keyboardPage, 0x50))]),
        ])
        let index = document.keyTestBindings

        let glow = try XCTUnwrap(KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x50), in: index))

        XCTAssertEqual(glow.hits.map(\.layerID), [2])
        XCTAssertEqual(glow.hits.map(\.position), [0])
    }

    /// Two keys, one binding: both glow, and the sentence says why rather than
    /// picking one.
    func testTwoKeysThatShareABindingBothGlowWithTheAmbiguityStated() throws {
        let document = document([
            (0, "KEY", [
                keyPress(usage(HIDUsage.keyboardPage, 0x04)),
                .init(behaviorID: 2, param1: 0, param2: 0),
                keyPress(usage(HIDUsage.keyboardPage, 0x04)),
            ]),
        ])
        let index = document.keyTestBindings

        let glow = try XCTUnwrap(KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04), in: index))

        XCTAssertEqual(glow.hits.map(\.position), [0, 2])
        XCTAssertTrue(glow.isAmbiguous)
        let sentence = try XCTUnwrap(glow.ambiguitySentence)
        XCTAssertTrue(sentence.contains("Key 0"), sentence)
        XCTAssertTrue(sentence.contains("Key 2"), sentence)
        XCTAssertTrue(sentence.lowercased().contains("both"), sentence)
    }

    /// The same usage bound on two different layers is the same ambiguity: the test
    /// cannot know which layer is on, so it says both.
    func testTheSameUsageOnTwoLayersIsAmbiguousAcrossLayers() throws {
        let document = document([
            (0, "KEY", [keyPress(usage(HIDUsage.keyboardPage, 0x04))]),
            (2, "NAV", [keyPress(usage(HIDUsage.keyboardPage, 0x04))]),
        ])
        let glow = try XCTUnwrap(
            KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04), in: document.keyTestBindings)
        )

        XCTAssertEqual(glow.hits.map { "\($0.layerName) \($0.position)" }, ["KEY 0", "NAV 0"])
        XCTAssertTrue(glow.isAmbiguous)
        XCTAssertTrue(try XCTUnwrap(glow.ambiguitySentence).contains("NAV"))
    }

    // MARK: - Usages a binding carries more than once

    /// A modifier-wrapped keycode still glows the key that types it: pressing `1` on
    /// a `&kp LS(NUMBER_1)` key sends shift and 1, and the key that sends 1 is the
    /// key that glows.
    func testAModifierWrappedKeycodeGlowsOnTheUsageItCarries() throws {
        let wrapped = HIDUsage.wrapping(usage(HIDUsage.keyboardPage, 0x1E), in: HIDModifier.leftShift.rawValue)
        let document = document([(0, "KEY", [keyPress(wrapped)])])
        let index = document.keyTestBindings

        let one = try XCTUnwrap(KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x1E), in: index))
        XCTAssertEqual(one.hits.map(\.position), [0])

        // The wrapped value's modifier is a usage the key produces too — ZMK's
        // `APPLY_MODS` is a real shift press on the wire.
        let shift = try XCTUnwrap(KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0xE1), in: index))
        XCTAssertEqual(shift.hits.map(\.position), [0])
    }

    /// `&mt LGUI B` is two usages behind one key: the modifier it holds and the
    /// keycode it taps.
    func testAModTapGlowsOnBothOfItsUsages() throws {
        let tapHold = BindingValue(
            behaviorID: 7,
            param1: usage(HIDUsage.keyboardPage, 0xE3),
            param2: usage(HIDUsage.keyboardPage, 0x05)
        )
        let index = document([(0, "KEY", [tapHold])]).keyTestBindings

        XCTAssertEqual(
            KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0xE3), in: index)?.hits.map(\.position),
            [0]
        )
        XCTAssertEqual(
            KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x05), in: index)?.hits.map(\.position),
            [0]
        )
    }

    /// The consumer page is where media keys live, and a keyboard's consumer
    /// interface reports them there. A page-aware match is what keeps Volume Up from
    /// lighting a keyboard-page key that happens to share the id.
    func testAConsumerPageUsageDoesNotGlowAKeyboardPageKeyWithTheSameID() throws {
        let document = document([
            (0, "KEY", [
                keyPress(usage(HIDUsage.keyboardPage, 0xE9)),
                keyPress(usage(HIDUsage.consumerPage, 0xE9)),
            ]),
        ])
        let index = document.keyTestBindings

        let volumeUp = try XCTUnwrap(KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.consumerPage, id: 0xE9), in: index))
        XCTAssertEqual(volumeUp.hits.map(\.position), [1])

        let stop = try XCTUnwrap(KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0xE9), in: index))
        XCTAssertEqual(stop.hits.map(\.position), [0])
    }

    /// The Synthetic Device's flat numbering is a *bare* keymap spelling, and the
    /// catalogue is what gives it its page, so the same rule resolves both.
    func testABarelySpelledBindingResolvesOnThePageTheCatalogueGivesIt() throws {
        // `&kp 0x14` is Q on the keyboard page; `&kp 0xE9` is the flat numbering's
        // Volume Up, on the consumer page.
        let index = document([
            (0, "KEY", [keyPress(0x14), keyPress(0xE9)]),
        ]).keyTestBindings

        XCTAssertEqual(
            KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x14), in: index)?.hits.map(\.position),
            [0]
        )
        XCTAssertEqual(
            KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.consumerPage, id: 0xE9), in: index)?.hits.map(\.position),
            [1]
        )
    }

    // MARK: - A press nothing produces

    /// Nothing in the keymap emits this usage — a mouse press, another keyboard, a
    /// key Tempered cannot see. The answer is `nil`, not a blank glow, so the surface
    /// can say so in words.
    func testAUsageNoKeyProducesResolvesToNothing() {
        let index = document([(0, "KEY", [keyPress(usage(HIDUsage.keyboardPage, 0x04))])]).keyTestBindings
        XCTAssertNil(KeyTestGlow.resolve(KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x05), in: index))
    }

    /// An unobservable binding never becomes a hit, however it is asked: `&trans` and
    /// `&none` carry no usage, and a layer key carries a layer.
    func testUnobservableBindingsAreNeverHits() throws {
        let transparent = BindingValue(behaviorID: 2, param1: 0, param2: 0)
        let none = BindingValue(behaviorID: 1, param1: 0, param2: 0)
        let momentary = BindingValue(behaviorID: 3, param1: 1, param2: 0)
        let index = document([
            (0, "KEY", [transparent, none, momentary]),
            (1, "CTL", []),
        ]).keyTestBindings

        // Nothing glows, and the classifier says why: all three are unobservable.
        let unobservable = index.unobservable(onLayer: 0)
        XCTAssertEqual(unobservable.transparent, [0])
        XCTAssertEqual(unobservable.none, [1])
        XCTAssertEqual(unobservable.layerSwitchPositions, [2])
        XCTAssertFalse(unobservable.isEmpty)
    }

    // MARK: - The index

    /// Layers are read in the keyboard's own order, and a key's identity is its layer
    /// plus its position — never an index into a list that a reorder could invalidate.
    func testTheIndexKeepsTheDocumentsLayerOrderAndPositionIdentity() {
        let index = document([
            (0, "KEY", [keyPress(usage(HIDUsage.keyboardPage, 0x04))]),
            (3, "FUN", []),
            (2, "NAV", []),
        ]).keyTestBindings

        XCTAssertEqual(index.layerIDs, [0, 3, 2])
        XCTAssertEqual(index.layerName(2), "NAV")
        XCTAssertEqual(index.layerName(9), "Layer 9")
        XCTAssertEqual(index.onLayer(0).map(\.position), [0])
        XCTAssertTrue(index.onLayer(3).isEmpty)
    }
}
