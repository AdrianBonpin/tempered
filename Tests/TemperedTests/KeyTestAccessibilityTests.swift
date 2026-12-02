import XCTest
@testable import Tempered

/// The Keyboard Test as a screen reader reads it: the consent states, the inferred layer, the
/// glow and the unobservable keys, all as values.
///
/// Accessibility is part of correctness in this project, so the surface's spoken form is
/// decided in the same values the paint is decided in — `InputMonitoringConsent`,
/// `KeyTestObservation`, `KeyTestLayerView`, `KeyTestUnobservable` — rather than assembled by
/// the view, where a unit test could not reach it.
final class KeyTestAccessibilityTests: XCTestCase {
    private func usage(_ page: UInt32, _ id: UInt32) -> UInt32 {
        HIDUsage.usage(page: page, id: id)
    }

    private static let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
        2: BehaviourDescriptor(id: 2, displayName: "Transparent", parameterKinds: []),
        3: BehaviourDescriptor(id: 3, displayName: "Momentary Layer", parameterKinds: [.layer]),
    ]

    // MARK: - Consent

    /// Each consent state says itself in full: the state, what is asked for, and — when it is
    /// refused — the exact pane to open. A screen reader user gets the same path a sighted one
    /// does.
    func testEveryConsentStateIsReadable() {
        let granted = InputMonitoringConsent(stage: .granted)
        XCTAssertTrue(granted.accessibilityValue.contains("allowed"), granted.accessibilityValue)
        XCTAssertNil(granted.actionLabel)

        let requestable = InputMonitoringConsent(stage: .requestable)
        XCTAssertTrue(requestable.accessibilityValue.contains("never at launch"), requestable.accessibilityValue)
        XCTAssertEqual(requestable.actionLabel, "Allow Input Monitoring")

        let denied = InputMonitoringConsent(stage: .denied)
        XCTAssertTrue(denied.accessibilityValue.contains(InputMonitoringConsent.settingsPath))
        XCTAssertTrue(denied.detail.contains("Turn Tempered on"), denied.detail)
        XCTAssertEqual(denied.actionLabel, "Open System Settings")
        XCTAssertEqual(denied.actionURLString, InputMonitoringConsent.settingsURLString)
    }

    // MARK: - The Bluetooth states (ticket 17)

    /// A Bluetooth session's honest absence, and its confirm-by-press prompt, read as the same
    /// sentences a sighted user reads — and the keyboard is named, so the absence says *whose*.
    func testTheBluetoothAbsenceAndConfirmationAreReadable() {
        var absent = KeyTestState(offer: .offered(.bluetooth(name: "RanTemper")))
        absent.apply(.access(.granted))
        absent.apply(.interfaces([.usbKeyboard()]))
        let absence = KeyTestReporter.present(state: absent, index: nil)
        XCTAssertEqual(absence.stage, .noBluetoothHIDNode)
        XCTAssertEqual(absence.accessibilityIdentifier, "keytest.stage.noBluetoothHIDNode")
        XCTAssertTrue(absence.accessibilityValue.contains("RanTemper"), absence.accessibilityValue)
        XCTAssertNil(absence.observation, "an absent keyboard glows nothing")

        var confirming = KeyTestState(offer: .offered(.bluetooth(name: "RanTemper")))
        confirming.apply(.access(.granted))
        confirming.apply(.interfaces([.bluetoothKeyboard(registryID: 8001), .bluetoothKeyboard(registryID: 8002)]))
        let confirmation = KeyTestReporter.present(state: confirming, index: nil)
        XCTAssertEqual(confirmation.stage, .needsConfirmation)
        XCTAssertEqual(confirmation.accessibilityIdentifier, "keytest.stage.needsConfirmation")
        XCTAssertTrue(confirmation.accessibilityValue.contains("Press a key"), confirmation.accessibilityValue)
        XCTAssertNil(confirmation.observation, "nothing glows before the keyboard is confirmed")
    }

    // MARK: - The observing canvas

    private func observation(pressed: [KeyTestUsage]) -> KeyTestObservation? {
        let document = KeymapDocument(
            layers: [
                KeymapLayer(
                    id: 0,
                    name: "KEY",
                    bindings: [
                        BindingValue(behaviorID: 0, param1: usage(HIDUsage.keyboardPage, 0x04), param2: 0),
                        BindingValue(behaviorID: 3, param1: 1, param2: 0),
                        BindingValue(behaviorID: 2, param1: 0, param2: 0),
                    ]
                ),
                KeymapLayer(
                    id: 1,
                    name: "NAV",
                    bindings: [BindingValue(behaviorID: 0, param1: usage(HIDUsage.keyboardPage, 0x05), param2: 0)]
                ),
            ],
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Test Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: Self.behaviours,
            modifierDisplay: .appDefault
        )
        var state = KeyTestState(offer: .offered(.usb(name: "RanTemper", identity: .keyboard())))
        state.apply(.access(.granted))
        state.apply(.interfaces([.usbKeyboard()]))
        state.apply(.capture(.observing(interfaceCount: 1)))
        state.apply(.pressed(pressed))
        return KeyTestReporter.present(state: state, index: document.keyTestBindings).observation
    }

    /// The canvas reads as: which layer it is, saying **inferred** when it is, and what is
    /// glowing.
    func testTheCanvasReadsTheInferredLayerAndItsGlow() throws {
        let observation = try XCTUnwrap(observation(pressed: [KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x05)]))

        XCTAssertEqual(observation.layer.label, "NAV — inferred")
        let spoken = observation.accessibilityValue
        XCTAssertTrue(spoken.contains("Showing the NAV layer, inferred"), spoken)
        XCTAssertTrue(spoken.contains("B is Key 0 (NAV)"), spoken)
    }

    /// The same reading names what the test cannot see on the layer it is showing: `&trans`,
    /// `&none` and the layer keys.
    func testTheCanvasReadsWhatItCannotSee() throws {
        let observation = try XCTUnwrap(observation(pressed: [KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04)]))
        let spoken = observation.accessibilityValue

        XCTAssertTrue(spoken.contains("transparent"), spoken)
        XCTAssertTrue(spoken.contains("switch layers"), spoken)
    }

    /// A layer that is *not* inferred says so plainly — the label is the guarantee, and it is
    /// never the inverse of the truth.
    func testAPinnedLayerIsNotAnnouncedAsInferred() throws {
        let observation = try XCTUnwrap(observation(pressed: [KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04)]))
        XCTAssertEqual(observation.layer.label, "KEY")
        XCTAssertFalse(observation.accessibilityValue.contains("inferred"))
    }

    /// The layer strip's chips are named for the rotor-less reading too: a chip says
    /// "inferred" and "shown" where those are true.
    func testTheLayerChipsNameTheInferredAndShownLayers() throws {
        let observation = try XCTUnwrap(observation(pressed: [KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x05)]))
        let chips = observation.layers

        XCTAssertEqual(chips.first(where: { $0.layerID == 1 })?.label, "NAV, inferred, shown")
        XCTAssertEqual(chips.first(where: { $0.layerID == 0 })?.label, "KEY")
    }

    /// A press announces once, in the same words the canvas reads: the glow, then the
    /// ambiguity when two keys share the binding.
    func testAPressAnnouncesItsSentence() throws {
        let observation = try XCTUnwrap(observation(pressed: [KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04)]))
        XCTAssertEqual(
            observation.announcement(for: KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04)),
            "A is Key 0 (KEY)."
        )
        // A usage with no hit announces nothing: there is nothing to say about a key this
        // keymap does not bind.
        XCTAssertNil(observation.announcement(for: KeyTestUsage(page: HIDUsage.consumerPage, id: 0x30)))
    }

    /// The standing rule is always spoken; the layer's own unobservable keys are added when it
    /// has any.
    func testTheUnobservableRuleIsSpokenWithAndWithoutSpecificKeys() {
        let layer = KeyTestUnobservable(
            bindings: [
                KeyTestBindingIndex.Binding(
                    layerID: 0,
                    layerName: "KEY",
                    position: 3,
                    behaviourName: "Transparent",
                    label: "&trans",
                    emission: .transparent
                )
            ]
        )
        XCTAssertTrue(layer.accessibilityValue(includeStanding: true).contains("&trans"))
        XCTAssertTrue(layer.accessibilityValue(includeStanding: true).contains("Key 3"))

        let empty = KeyTestUnobservable(bindings: [])
        XCTAssertEqual(empty.accessibilityValue(), "")
        XCTAssertTrue(empty.accessibilityValue(includeStanding: true).contains("&none"))
    }
}
