import XCTest
@testable import Tempered

/// The convention, carried: from one Settings choice to every surface that names
/// a modifier.
///
/// `ModifierDisplayTests` pins the spellings themselves. These tests pin that the
/// *document* is where the choice lives, so a keycap, its spoken form, the
/// sentence beside it and a combo's row are one decision rather than four
/// surfaces that may each pick their own — and that changing the choice re-renders
/// the keymap in hand instead of re-reading it.
final class ModifierDisplayFlowTests: XCTestCase {
    /// The Temper's own shapes, written by hand so these tests need no session: a
    /// plain key at 0, `&mt LGUI A` at 1, `&kp RGUI` at 2.
    private func document(_ display: ModifierDisplay) -> KeymapDocument {
        let behaviours: [UInt32: BehaviourDescriptor] = [
            0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
            7: BehaviourDescriptor(id: 7, displayName: "Mod Tap", parameterKinds: [.usage, .usage]),
        ]
        let bindings = [
            BindingValue(behaviorID: 0, param1: 0x70014, param2: 0), // Q
            BindingValue(behaviorID: 7, param1: 0x700E3, param2: 0x70004), // &mt LGUI A
            BindingValue(behaviorID: 0, param1: 0x700E7, param2: 0), // &kp RGUI
            BindingValue(behaviorID: 0, param1: 0x70004, param2: 0), // A
        ]
        return KeymapDocument(
            layers: [KeymapLayer(id: 0, name: "KEY", bindings: bindings)],
            availableLayers: 4,
            maxLayerNameLength: 8,
            layoutName: "Default Layout",
            geometry: .empty,
            behaviours: behaviours,
            modifierDisplay: display
        )
    }

    private func base(_ document: KeymapDocument) -> KeymapLayer {
        document.layer(id: 0)!
    }

    // MARK: - The document renders the choice

    /// One keycap, three conventions — the same bindings, read three ways.
    func testADocumentLabelsKeysInItsOwnConvention() {
        XCTAssertEqual(
            document(.text).label(forKey: 1, in: base(document(.text))).secondary,
            "MT LGUI"
        )
        XCTAssertEqual(
            document(.macOS).label(forKey: 1, in: base(document(.macOS))).secondary,
            "MT ⌘"
        )
        XCTAssertEqual(
            document(.windows).label(forKey: 1, in: base(document(.windows))).secondary,
            "MT ⊞"
        )
    }

    /// A modifier key on its own, and the spoken form VoiceOver reads: both follow
    /// the document, which is what keeps the canvas's label and its value in step.
    func testTheKeycapsSpokenFormFollowsTheSameConvention() {
        let text = document(.text)
        XCTAssertEqual(text.label(forKey: 2, in: base(text)).primary, "RGUI")
        XCTAssertEqual(text.label(forKey: 2, in: base(text)).spokenBinding, "RGUI, KP, Key Press")

        let mac = document(.macOS)
        XCTAssertEqual(mac.label(forKey: 2, in: base(mac)).primary, "⌘")
        XCTAssertEqual(mac.label(forKey: 2, in: base(mac)).spokenBinding, "⌘, KP, Key Press")
    }

    /// A key that names no modifier is untouched in every convention: the setting
    /// renames modifiers, it does not re-decode the keyboard.
    func testAnOrdinaryKeyReadsTheSameInEveryConvention() {
        for display in ModifierDisplay.allCases {
            let document = document(display)
            XCTAssertEqual(document.label(forKey: 0, in: base(document)).primary, "Q")
            XCTAssertEqual(document.label(forKey: 3, in: base(document)).primary, "A")
        }
    }

    // MARK: - Changing the choice is a redraw

    /// The same document in another convention: the keymap is untouched and the
    /// labels change.
    func testTheSameDocumentCanBeRenderedInAnotherConvention() {
        let text = document(.text)
        let mac = text.withModifierDisplay(.macOS)

        XCTAssertEqual(mac.layers, text.layers, "the keymap the device sent is unchanged")
        XCTAssertEqual(mac.modifierDisplay, .macOS)
        XCTAssertEqual(mac.label(forKey: 1, in: base(mac)).secondary, "MT ⌘")
        XCTAssertNotEqual(mac, text, "a different rendering is a different document")
        XCTAssertEqual(text.withModifierDisplay(.text), text, "the same convention changes nothing")
    }

    /// Every edit a route can make to the document keeps the user's convention —
    /// the class of bug where a save silently puts every keycap back to a default.
    func testEveryDocumentEditCarriesTheConvention() {
        let text = document(.text)
        let layer = base(text)

        let edits: [(String, KeymapDocument)] = [
            (
                "a binding write",
                text.replacingBinding(
                    BindingValue(behaviorID: 0, param1: 0x70005, param2: 0),
                    at: 0,
                    inLayer: 0
                )
            ),
            (
                "the metadata arriving",
                text.replacingBehaviours([0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage])])
            ),
            ("a layer rename", text.renaming(layerID: 0, to: "BASE")),
            (
                "a layer added",
                text.appending(KeymapLayer(id: 1, name: "NEW", bindings: layer.bindings))
            ),
            (
                "a layer removed",
                text.appending(KeymapLayer(id: 1, name: "NEW", bindings: layer.bindings))
                    .removingLayer(id: 1)
            ),
        ]

        for (edit, edited) in edits {
            XCTAssertEqual(edited.modifierDisplay, .text, "\(edit) kept the convention")
        }
    }

    // MARK: - Sentences through the same selection

    /// A plain-English sentence reads the convention too — the spec's own example
    /// is "Hold = ⌘" against "Hold = Left GUI" — from the same document, so the
    /// keycap and the sentence cannot disagree.
    func testASentenceRendersTheSameConventionAsTheKeycap() {
        let usageDomain = [BehaviourParameterValueDomain.hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C)]
        let behaviours: [UInt32: BehaviourMetadata] = [
            7: BehaviourMetadata(
                id: 7,
                displayName: "Mod Tap",
                parameters: [
                    BehaviourParameter(name: "Modifiers", domains: usageDomain),
                    BehaviourParameter(name: "Key", domains: usageDomain),
                ]
            ),
        ]
        let binding = BindingValue(behaviorID: 7, param1: 0x700E3, param2: 0x70004)

        XCTAssertEqual(
            BindingPhrase.phrase(
                for: binding,
                behaviours: behaviours,
                layerNames: [:],
                display: .macOS
            ),
            "Mod Tap: Hold = ⌘, Tap = A"
        )
        XCTAssertEqual(
            BindingPhrase.phrase(
                for: binding,
                behaviours: behaviours,
                layerNames: [:],
                display: .windows
            ),
            "Mod Tap: Hold = ⊞, Tap = A"
        )
        XCTAssertEqual(
            BindingPhrase.phrase(
                for: binding,
                behaviours: behaviours,
                layerNames: [:],
                display: .text
            ),
            "Mod Tap: Hold = Left GUI, Tap = A"
        )
    }
}
