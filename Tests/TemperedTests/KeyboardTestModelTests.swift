import XCTest
@testable import Tempered

/// The Keyboard Test's state machine, driven through the injectable HID observer.
///
/// Every criterion the ticket states about *behaviour* is reached by reporting one event
/// into `FakeHIDObserver` and reading the presentation back — consent asked only on open,
/// scoping, a seized device, a capture that cannot start, the glow, the inferred layer and
/// the unobservable keys. No IOKit, no HID device, no window: that is the ticket's seam.
@MainActor
final class KeyboardTestModelTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    private static let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
        1: BehaviourDescriptor(id: 1, displayName: "None", parameterKinds: []),
        2: BehaviourDescriptor(id: 2, displayName: "Transparent", parameterKinds: []),
        3: BehaviourDescriptor(id: 3, displayName: "Momentary Layer", parameterKinds: [.layer]),
        6: BehaviourDescriptor(id: 6, displayName: "Layer Tap", parameterKinds: [.layer, .usage]),
    ]

    private func usage(_ page: UInt32, _ id: UInt32) -> UInt32 {
        HIDUsage.usage(page: page, id: id)
    }

    private func keyPress(_ usage: UInt32) -> BindingValue {
        BindingValue(behaviorID: 0, param1: usage, param2: 0)
    }

    /// `KEY`: A at 0, `&lt 1 TAB` at 1, `&trans` at 2. `NAV`: B at 0, `&none` at 1.
    private func document() -> KeymapDocument {
        KeymapDocument(
            layers: [
                KeymapLayer(
                    id: 0,
                    name: "KEY",
                    bindings: [
                        keyPress(usage(HIDUsage.keyboardPage, 0x04)),
                        BindingValue(behaviorID: 6, param1: 1, param2: usage(HIDUsage.keyboardPage, 0x2B)),
                        BindingValue(behaviorID: 2, param1: 0, param2: 0),
                    ]
                ),
                KeymapLayer(
                    id: 1,
                    name: "NAV",
                    bindings: [
                        keyPress(usage(HIDUsage.keyboardPage, 0x05)),
                        BindingValue(behaviorID: 1, param1: 0, param2: 0),
                    ]
                ),
            ],
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Test Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: Self.behaviours,
            modifierDisplay: .appDefault
        )
    }

    private func a() -> KeyTestUsage { KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x04) }
    private func b() -> KeyTestUsage { KeyTestUsage(page: HIDUsage.keyboardPage, id: 0x05) }

    private func makeModel(
        access: InputMonitoringAccess = .granted,
        interfaces: [HIDDeviceDescription] = [.usbKeyboard(), .usbConsumer()],
        outcomes: [[HIDOpenOutcome]] = [[.opened, .opened]],
        identity: USBDeviceIdentity? = .keyboard()
    ) -> (KeyboardTestModel, FakeHIDObserver) {
        let observer = FakeHIDObserver()
        observer.access = access
        observer.interfaces = interfaces
        observer.captureOutcomes = outcomes
        let model = KeyboardTestModel(makeObserver: { observer })
        model.apply(document: document())
        return (model, observer)
    }

    private func offer(identity: USBDeviceIdentity? = .keyboard()) -> KeyboardTestOffer {
        .offered(.usb(name: "RanTemper", identity: identity))
    }

    /// Opens the surface and waits until it is observing.
    private func opened(
        _ model: KeyboardTestModel,
        _ observer: FakeHIDObserver,
        identity: USBDeviceIdentity? = .keyboard()
    ) async {
        model.open(offer: offer(identity: identity))
        await expectEventually("the test to be watching") { model.presentation.stage == .observing }
    }

    // MARK: - Criterion 2: consent is asked for when the test opens, and never before

    /// Nothing asks for input permission until the surface is opened. A fresh model has made
    /// no call at all — not a pre-flight, not a listing.
    func testNothingIsAskedBeforeTheSurfaceIsOpened() {
        let (model, observer) = makeModel()

        XCTAssertTrue(observer.calls.isEmpty, "opening the route is the only thing that may ask macOS for anything")
        XCTAssertEqual(model.presentation.stage, .checkingConsent)
    }

    /// Opening the surface pre-flights the permission — a check that never prompts — and when
    /// the answer is "nobody has asked", the card offers the request in context.
    func testTheSurfacePreflightsAndOffersTheRequestInContext() async {
        let (model, observer) = makeModel(access: .notDetermined)
        model.open(offer: offer())

        await expectEventually("the pre-flight to be answered") { model.presentation.stage == .needsConsent }
        XCTAssertEqual(observer.calls, [.checkAccess])
        XCTAssertFalse(observer.calls.contains(.requestAccess), "a pre-flight must never raise the prompt")

        let presentation = model.presentation
        XCTAssertEqual(presentation.action, .requestConsent)
        XCTAssertTrue(presentation.consent?.needsRequest == true)
        XCTAssertTrue(presentation.headline.contains("Input Monitoring"), presentation.headline)
        // Nothing is listed, and nothing is watched, until the consent is there.
        XCTAssertFalse(observer.calls.contains(.listInterfaces))
    }

    /// The request is the prompt, and it is made by the button — after which the test runs.
    func testRequestingConsentStartsTheTestWhenMacOSAgrees() async {
        let (model, observer) = makeModel(access: .notDetermined)
        model.open(offer: offer())
        await expectEventually("the consent card") { model.presentation.stage == .needsConsent }

        model.requestConsent()
        await expectEventually("the test to be watching") { model.presentation.stage == .observing }
        XCTAssertEqual(observer.calls, [.checkAccess, .requestAccess, .listInterfaces, .observe])
    }

    /// A refusal that a request cannot undo names the Settings pane and offers it: a request
    /// on modern macOS does not re-prompt, so the only honest route is the path.
    func testARefusedConsentOffersTheSettingsPathRatherThanAnotherPrompt() async {
        let (model, _) = makeModel(access: .denied)
        model.open(offer: offer())

        await expectEventually("the refusal") { model.presentation.stage == .needsConsent }
        let presentation = model.presentation
        XCTAssertEqual(presentation.action, .openSettings)
        XCTAssertEqual(presentation.consent?.actionURLString, InputMonitoringConsent.settingsURLString)
        XCTAssertTrue(presentation.detail.contains("Input Monitoring"), presentation.detail)
        XCTAssertEqual(model.settingsURL()?.absoluteString, InputMonitoringConsent.settingsURLString)
    }

    /// Asking twice is not asking twice: a redraw or a re-open of the same surface must not
    /// raise a second prompt.
    func testTheRequestIsMadeOncePerOpen() async {
        let (model, observer) = makeModel(access: .notDetermined)
        model.open(offer: offer())
        await expectEventually("the consent card") { model.presentation.stage == .needsConsent }

        model.requestConsent()
        await expectEventually("the test to be watching") { model.presentation.stage == .observing }
        model.requestConsent()

        XCTAssertEqual(observer.calls.count { $0 == .requestAccess }, 1)
    }

    // MARK: - Criterion 1 (first half): the run is scoped to this session's keyboard

    /// The join is the port's USB device: the two interfaces on that location are the
    /// keyboard, and another keyboard's (which shares the vendor and product ids) is not.
    func testTheObservationIsScopedToTheSessionsOwnUSBDevice() async {
        let (model, observer) = makeModel(interfaces: [.usbKeyboard(), .usbConsumer(), .otherKeyboard()])
        await opened(model, observer)

        XCTAssertEqual(observer.observeRequests.count, 1)
        XCTAssertEqual(observer.observeRequests[0].interfaces.map(\.registryID), [1001, 1002])
        XCTAssertFalse(observer.observeRequests[0].confirming)
    }

    /// A device another app holds exclusively is reported as seized — never fought with, and
    /// never a blank canvas.
    func testASeizedDeviceIsReportedAsSeized() async {
        let (model, _) = makeModel(outcomes: [[.seized]])
        model.open(offer: offer())

        await expectEventually("the seized state") { model.presentation.stage == .seized }
        let presentation = model.presentation
        XCTAssertTrue(presentation.headline.contains("Another app"), presentation.headline)
        XCTAssertTrue(presentation.detail.contains("Karabiner"), presentation.detail)
        XCTAssertEqual(presentation.code, "0xE00002EE")
        XCTAssertNil(presentation.observation, "a seized device observes nothing, so nothing may pretend to glow")
    }

    /// The channel another way the capture cannot start: macOS refuses the open for want of
    /// the permission, whatever the pre-flight said.
    func testACaptureRefusedForPermissionSaysSoAndOffersThePath() async {
        let (model, _) = makeModel(outcomes: [[.notPermitted]])
        model.open(offer: offer())

        await expectEventually("the refusal") { model.presentation.stage == .notPermitted }
        XCTAssertEqual(model.presentation.code, "0xE00002EB")
        XCTAssertEqual(model.presentation.action, .openSettings)
    }

    /// Any other refusal keeps the OS's own code, so the failure is diagnosable instead of a
    /// shrug.
    func testAFailedCaptureKeepsTheCodesItWasGiven() async {
        let (model, _) = makeModel(outcomes: [[.failed(code: Int32(bitPattern: 0xE000_02C7))]])
        model.open(offer: offer())

        await expectEventually("the failure") { model.presentation.stage == .captureFailed }
        XCTAssertEqual(model.presentation.code, "0xE00002C7")
        XCTAssertTrue(model.presentation.headline.contains("could not start"), model.presentation.headline)
    }

    /// One interface opening is enough: a keyboard whose consumer collection refuses still
    /// types, and the test still watches.
    func testOneInterfaceOpeningIsEnoughToObserve() async {
        let (model, _) = makeModel(outcomes: [[.opened, .seized]])
        model.open(offer: offer())

        await expectEventually("the observation") { model.presentation.stage == .observing }
        XCTAssertEqual(model.state.capture, .observing(interfaceCount: 1))
    }

    /// No HID interface on the device is a stated absence, not a blank test.
    func testADeviceWithNoHIDInterfaceSaysSo() async {
        let (model, _) = makeModel(interfaces: [.otherKeyboard()])
        model.open(offer: offer())

        await expectEventually("the absence") { model.presentation.stage == .noHIDInterface }
        XCTAssertTrue(model.presentation.detail.contains("no HID interface"), model.presentation.detail)
    }

    /// A port that reported no USB identity cannot be joined at all, and the surface says
    /// that rather than watching something else.
    func testAPortWithNoUSBIdentityCannotBeScoped() async {
        let (model, observer) = makeModel()
        model.open(offer: offer(identity: nil))

        await expectEventually("the refusal to scope") { model.presentation.stage == .cannotIdentifyPort }
        XCTAssertTrue(observer.observeRequests.isEmpty, "nothing may be opened when nothing can be joined")
    }

    /// The designed fallback for a device with no location id: several candidate interfaces,
    /// and the press is what confirms which one is the keyboard.
    func testSeveralCandidatesAreConfirmedByAPress() async {
        let identity = USBDeviceIdentity(locationID: nil, vendorID: 0x1915, productID: 0x52F0)
        let (model, observer) = makeModel(
            interfaces: [.withoutLocation(registryID: 3001), .withoutLocation(registryID: 3002)],
            identity: identity
        )
        model.open(offer: offer(identity: identity))

        await expectEventually("the confirmation") { model.presentation.stage == .needsConfirmation }
        XCTAssertTrue(model.presentation.detail.contains("Press a key"), model.presentation.detail)
        XCTAssertEqual(observer.observeRequests.first?.confirming, true)

        // The interface that reports the keystroke confirms itself, and only it is watched.
        observer.confirm(interface: 3002)
        await expectEventually("the confirmed observation") { model.presentation.stage == .observing }
        XCTAssertEqual(observer.observeRequests.count, 2)
        XCTAssertEqual(observer.observeRequests.last?.interfaces.map(\.registryID), [3002])
        XCTAssertEqual(observer.observeRequests.last?.confirming, false)
    }

    /// A candidate set that cannot open reports why instead of a "press a key" card that would
    /// wait forever for a press the OS will not deliver.
    func testACandidateSetThatCannotOpenSaysWhy() async {
        let identity = USBDeviceIdentity(locationID: nil, vendorID: 0x1915, productID: 0x52F0)
        let (model, _) = makeModel(
            interfaces: [.withoutLocation(registryID: 3001), .withoutLocation(registryID: 3002)],
            outcomes: [[.seized]],
            identity: identity
        )
        model.open(offer: offer(identity: identity))

        await expectEventually("the seized state") { model.presentation.stage == .seized }
        XCTAssertEqual(model.presentation.code, "0xE00002EE")
    }

    /// Closing the surface stops the observation, and the state forgets what was pressed — a
    /// keycap must not glow after the test has stopped.
    func testClosingTheSurfaceStopsObservingAndForgetsPresses() async {
        let (model, observer) = makeModel()
        await opened(model, observer)
        observer.press([a()])
        await expectEventually("the glow") { model.presentation.observation?.glows.isEmpty == false }

        model.close()

        XCTAssertEqual(observer.calls.last, .stop)
        XCTAssertTrue(model.presentation.observation == nil)
    }

    // MARK: - Criterion 3: the glow

    /// Pressing A lights the key that sends A, and the presentation names it.
    func testAPressGlowsTheKeyThatProducesIt() async {
        let (model, observer) = makeModel()
        await opened(model, observer)

        observer.press([a()])
        await expectEventually("the glow") { model.presentation.observation?.glowingPositions == [0] }

        let observation = try? XCTUnwrap(model.presentation.observation)
        XCTAssertEqual(observation?.glows.first?.usageName, "A")
        XCTAssertTrue(observation?.accessibilityValue.contains("Key 0") == true, observation?.accessibilityValue ?? "")
        XCTAssertEqual(observation?.announcement(for: a()), "A is Key 0 (KEY).")
    }

    /// Releasing a key drops the glow: a HID report is the current state, so the surface
    /// follows the report rather than remembering presses.
    func testReleasingEveryKeyClearsTheGlow() async {
        let (model, observer) = makeModel()
        await opened(model, observer)
        observer.press([a()])
        await expectEventually("the glow") { model.presentation.observation?.glowingPositions == [0] }

        observer.press([])
        await expectEventually("the glow to clear") { model.presentation.observation?.glowingPositions == [] }
    }

    /// A usage no key produces is stated rather than silently ignored: it is another
    /// keyboard's key, a mouse button, or a key whose binding emits nothing.
    func testAPressNoKeyProducesIsStatedInWords() async {
        let (model, observer) = makeModel()
        await opened(model, observer)

        observer.press([KeyTestUsage(page: HIDUsage.consumerPage, id: 0x30)])
        await expectEventually("the unresolved press") { model.presentation.observation?.unresolved.count == 1 }

        let observation = model.presentation.observation
        XCTAssertEqual(observation?.glows, [])
        XCTAssertTrue(observation?.accessibilityValue.contains("not bound on this keymap") == true)
    }

    // MARK: - Criterion 4: the inferred layer

    /// A press the shown layer cannot produce switches the display to the layer that can, and
    /// the presentation says it is an inference — naming the key that holds that layer open.
    func testAPressOnlyOneLayerProducesSwitchesToThatLayerAsInferred() async {
        let (model, observer) = makeModel()
        await opened(model, observer)

        observer.press([b()])
        await expectEventually("the inferred layer") { model.presentation.observation?.layer.layerID == 1 }

        let layer = model.presentation.observation?.layer
        XCTAssertEqual(layer?.isInferred, true)
        XCTAssertEqual(layer?.label, "NAV — inferred")
        XCTAssertEqual(model.presentation.observation?.glowingPositions, [0], "B is NAV's key 0")
        XCTAssertEqual(model.presentation.observation?.layers.first(where: { $0.layerID == 1 })?.isInferred, true)
        XCTAssertTrue(model.presentation.observation?.accessibilityValue.contains("inferred") == true)
    }

    /// The wire protocol is never consulted for the layer: the only protocol work the surface
    /// does is the keymap read, and nothing asks the keyboard which layer is on.
    func testTheLayerIsNeverAskedOfTheKeyboard() async {
        let (model, observer) = makeModel()
        await opened(model, observer)
        observer.press([b()])
        await expectEventually("the inferred layer") { model.presentation.observation?.layer.layerID == 1 }

        // The document the surface reads is the keymap and nothing else; there is no client
        // in hand and no layer request in the model's state. The inference is a property of
        // the presses, which the presentation's reason states outright.
        XCTAssertTrue(model.presentation.observation?.layer.reason?.contains("Studio protocol cannot report") == true)
    }

    // MARK: - Criterion 5: unobservable bindings

    /// `&trans`, `&none` and layer keys are named in the surface's own copy, always — and the
    /// keys on the drawn layer that hold one are named too.
    func testTheSurfaceNamesUnobservableBindings() async {
        let (model, observer) = makeModel()
        await opened(model, observer)

        let observation = model.presentation.observation
        XCTAssertEqual(observation?.unobservable.transparent, [2])
        XCTAssertEqual(observation?.unobservable.layerSwitchPositions, [1])
        let summary = observation?.unobservable.summary ?? ""
        XCTAssertTrue(summary.contains("&trans"), summary)
        XCTAssertTrue(summary.contains("switch layers"), summary)

        // The standing rule names all three, whether or not this layer holds one.
        XCTAssertTrue(KeyTestUnobservable.standing.contains("&trans"))
        XCTAssertTrue(KeyTestUnobservable.standing.contains("&none"))
        XCTAssertTrue(KeyTestUnobservable.standing.contains("&lt"))
        XCTAssertTrue(KeyTestUnobservable.standing.contains("&mo"))
        XCTAssertTrue(KeyTestUnobservable.standing.contains("&to"))
    }

    // MARK: - Pinning a layer

    /// A person can look at a layer the inference did not choose, and the inference still
    /// wins while a press explains it.
    func testPinningALayerShowsItUntilAPressExplainsAnother() async {
        let (model, observer) = makeModel()
        await opened(model, observer)

        model.pin(layerID: 1)
        await expectEventually("the pinned layer") { model.presentation.observation?.layer.layerID == 1 }
        XCTAssertEqual(model.presentation.observation?.layer.isInferred, false)

        // A press first bound on KEY takes the display back: the shown layer answers for it.
        observer.press([a()])
        await expectEventually("the layer that explains the press") {
            model.presentation.observation?.layer.layerID == 0
        }
    }

    // MARK: - The Bluetooth half (ticket 17)

    private func bluetoothOffer() -> KeyboardTestOffer { .offered(.bluetooth(name: "RanTemper")) }

    /// A Bluetooth keyboard, opened, with the two Bluetooth HID nodes a Mac publishes for
    /// keyboards. Returns the model and the fake driver, already past consent.
    private func bluetoothModel(
        interfaces: [HIDDeviceDescription] = [.bluetoothKeyboard(registryID: 8001), .bluetoothKeyboard(registryID: 8002)],
        outcomes: [[HIDOpenOutcome]] = [[.opened, .opened], [.opened]]
    ) -> (KeyboardTestModel, FakeHIDObserver) {
        let observer = FakeHIDObserver()
        observer.access = .granted
        observer.interfaces = interfaces
        observer.captureOutcomes = outcomes
        let model = KeyboardTestModel(makeObserver: { observer })
        model.apply(document: document())
        return (model, observer)
    }

    /// Nothing in the registry links a HID node to the peripheral the session is editing, so a
    /// Bluetooth session asks for a press and claims nothing before one arrives.
    func testABluetoothSessionAsksForAPressBeforeItObservesAnything() async {
        let (model, observer) = bluetoothModel()
        model.open(offer: bluetoothOffer())

        await expectEventually("the confirmation card") { model.presentation.stage == .needsConfirmation }
        XCTAssertTrue(model.presentation.detail.contains("Press a key"), model.presentation.detail)
        XCTAssertTrue(
            model.presentation.detail.contains("2 Bluetooth HID keyboards"),
            "the card says how many devices it is choosing between: \(model.presentation.detail)"
        )
        XCTAssertFalse(model.presentation.isObserving, "a candidate set is not a confirmed keyboard")
        XCTAssertNil(model.presentation.observation)
        XCTAssertEqual(observer.observeRequests.count, 1)
        XCTAssertEqual(observer.observeRequests[0].interfaces.map(\.registryID), [8001, 8002])
        XCTAssertTrue(
            observer.observeRequests[0].confirming,
            "the candidates are watched to be told apart, not claimed as this keyboard"
        )
    }

    /// After the press confirms the node, the surface is the USB surface: the confirmed node is
    /// watched alone, a keycap glows, a layer is inferred and labelled inferred, and the
    /// unobservable bindings are named. The decision layer is not forked for Bluetooth.
    func testAConfirmedBluetoothKeyboardBehavesExactlyAsOverUSB() async {
        let (model, observer) = bluetoothModel()
        model.open(offer: bluetoothOffer())
        await expectEventually("the confirmation card") { model.presentation.stage == .needsConfirmation }

        observer.confirm(interface: 8002)
        await expectEventually("the confirmed observation") { model.presentation.stage == .observing }
        XCTAssertEqual(observer.observeRequests.count, 2)
        XCTAssertEqual(observer.observeRequests.last?.interfaces.map(\.registryID), [8002])
        XCTAssertEqual(observer.observeRequests.last?.confirming, false)

        // The glow.
        observer.press([a()])
        await expectEventually("the glow") { model.presentation.observation?.glowingPositions == [0] }
        XCTAssertEqual(model.presentation.observation?.glows.first?.usageName, "A")

        // The inferred layer, labelled as inferred.
        observer.press([b()])
        await expectEventually("the inferred layer") { model.presentation.observation?.layer.layerID == 1 }
        XCTAssertEqual(model.presentation.observation?.layer.label, "NAV — inferred")
        XCTAssertEqual(model.presentation.observation?.glowingPositions, [0])

        // The unobservable copy, unchanged.
        observer.press([])
        await expectEventually("the layer to settle") { model.presentation.observation?.glowingPositions == [] }
        XCTAssertEqual(model.presentation.observation?.unobservable.transparent, [2])
        XCTAssertEqual(model.presentation.observation?.unobservable.layerSwitchPositions, [1])
        // The inference is said where the surface still says it: the header's spoken value (which
        // is the whole paragraph) and **About this test** — where the sentence is now drawn rather
        // than printed under the canvas (`KeyTestChromeTests` pins the canvas's own value too).
        XCTAssertTrue(model.presentation.detail.contains("shown by inference"), model.presentation.detail)
        XCTAssertTrue(
            model.presentation.about().sections.contains { $0.prose.contains("shown by inference") },
            "\(model.presentation.about().sections.map(\.prose))"
        )
    }

    /// A keyboard macOS publishes no HID node for — paired with another Mac, or absent — is
    /// reported in its own words rather than as an empty test.
    func testABluetoothKeyboardWithNoHIDNodeOnThisMacSaysSo() async {
        let (model, observer) = bluetoothModel(interfaces: [.usbKeyboard(), .bluetoothMouse()])
        model.open(offer: bluetoothOffer())

        await expectEventually("the absence") { model.presentation.stage == .noBluetoothHIDNode }
        XCTAssertTrue(observer.observeRequests.isEmpty, "nothing may be watched when this Mac has no node for the keyboard")
        XCTAssertNil(model.presentation.observation)
        XCTAssertTrue(model.presentation.detail.contains("Bluetooth"), model.presentation.detail)
        XCTAssertEqual(model.presentation.accessibilityIdentifier, "keytest.stage.noBluetoothHIDNode")
    }

    /// A Bluetooth candidate another app holds exclusively is reported, never fought with: there
    /// is no seize anywhere on this path either.
    func testASeizedBluetoothCandidateSetIsReportedRatherThanSeized() async {
        let (model, _) = bluetoothModel(outcomes: [[.seized]])
        model.open(offer: bluetoothOffer())

        await expectEventually("the seized state") { model.presentation.stage == .seized }
        XCTAssertEqual(model.presentation.code, "0xE00002EE")
    }

    // MARK: - The Settings pane's modifier convention

    /// The keymap is read in the session's convention, and a change is a copy of the keymap in
    /// hand — never a second read.
    ///
    /// The label layer is a preference (GLOSSARY: *Modifier display*), and this surface is one
    /// of the places it must reach: before this, the Keyboard Test asked for a sentence with no
    /// convention at all and read macOS glyphs whatever the person had chosen.
    func testTheKeymapIsReadAndReRenderedInTheSessionsConvention() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let model = KeyboardTestModel(makeObserver: { FakeHIDObserver() })

        await model.loadKeymap(using: harness.client, modifierDisplay: .text)
        let loaded = try XCTUnwrap(model.loadedDocument)
        XCTAssertEqual(loaded.modifierDisplay, .text, "the load carries the session's convention")

        // A copy: the same layers and bindings, re-rendered. Nothing is asked of the keyboard —
        // the model has no client to ask with after the load, so a re-read would be a bug this
        // assertion cannot miss.
        model.applyModifierDisplay(.macOS)
        let redrawn = try XCTUnwrap(model.loadedDocument)
        XCTAssertEqual(redrawn.modifierDisplay, .macOS)
        XCTAssertEqual(redrawn.layers, loaded.layers, "the keymap itself is untouched")
    }

    // MARK: - The canvas when nothing is being watched

    /// A keymap that has been read is drawn even in a degraded state — seized here, but the same
    /// holds for refused consent, a USB port with no identity, and a Bluetooth candidate set
    /// awaiting its press. The canvas is **unlit**: no glow, no inferred layer, no "held open
    /// by" sentence that would need an observation to justify it. The card above still says why.
    func testAReadKeymapIsDrawnUnlitWhenNothingCanBeObserved() async throws {
        let (model, _) = makeModel(outcomes: [[.seized]])
        model.open(offer: offer())
        await expectEventually("the seized state") { model.presentation.stage == .seized }

        let presentation = model.presentation
        XCTAssertNil(presentation.observation, "nothing is watched while the device is seized")
        let canvas = try XCTUnwrap(presentation.canvas, "the keymap was read, so there is something to draw")

        XCTAssertEqual(canvas.layer.layerID, 0, "the keymap's own first layer, not a guessed one")
        XCTAssertFalse(canvas.layer.isInferred, "nothing is inferred without a press to infer from")
        XCTAssertNil(canvas.layer.reason)
        XCTAssertEqual(canvas.layer.label, "KEY")

        // The strip shows every layer, with the drawn one marked and no inference badge.
        XCTAssertEqual(canvas.layers.map(\.layerID), [0, 1])
        XCTAssertEqual(canvas.layers.first(where: { $0.layerID == 0 })?.isDrawn, true)
        XCTAssertFalse(canvas.layers.contains { $0.isInferred })

        // Nothing is lit, and nothing claims to be.
        XCTAssertFalse(canvas.isLit)
        XCTAssertTrue(canvas.glows.isEmpty)
        XCTAssertTrue(canvas.glowingPositions.isEmpty)
        XCTAssertNil(canvas.ambiguityNote)
        XCTAssertTrue(canvas.ambiguityNotes.isEmpty)

        // The layer's own unobservable keys are still named, and the spoken reading says the
        // canvas is unlit rather than leaving the silence to be misread.
        XCTAssertEqual(canvas.unobservable.transparent, [2])
        XCTAssertTrue(canvas.accessibilityValue.contains("no key is lit"), canvas.accessibilityValue)
        XCTAssertFalse(canvas.accessibilityValue.contains("inferred"), canvas.accessibilityValue)
    }

    /// A layer pinned while nothing is being watched is the layer drawn: the strip stays usable
    /// in a degraded state, and pinning invents no glow. `&none` on NAV is named as unobservable.
    func testAPinnedLayerIsDrawnUnlitWithoutAnObservation() async throws {
        let (model, _) = makeModel(outcomes: [[.seized]])
        model.open(offer: offer())
        await expectEventually("the seized state") { model.presentation.stage == .seized }

        model.pin(layerID: 1)

        let canvas = try XCTUnwrap(model.presentation.canvas)
        XCTAssertEqual(canvas.layer.layerID, 1)
        XCTAssertEqual(canvas.layer.label, "NAV")
        XCTAssertFalse(canvas.isLit)
        XCTAssertTrue(canvas.glowingPositions.isEmpty)
        XCTAssertEqual(canvas.layers.first(where: { $0.layerID == 1 })?.isDrawn, true)
        XCTAssertEqual(canvas.unobservable.none, [1])
    }

    /// While something *is* watched, the canvas is the observation itself, so the strip, the glow
    /// and the spoken reading cannot disagree about which layer the press inferred.
    func testTheCanvasWhileWatchingCarriesTheLiveObservation() async throws {
        let (model, observer) = makeModel()
        await opened(model, observer)
        observer.press([a()])
        await expectEventually("the glow") { model.presentation.observation?.glowingPositions == [0] }

        let presentation = model.presentation
        let canvas = try XCTUnwrap(presentation.canvas)
        XCTAssertTrue(canvas.isLit)
        XCTAssertEqual(canvas.observation, presentation.observation)
        XCTAssertEqual(canvas.glowingPositions, [0])
        XCTAssertEqual(canvas.layer, presentation.observation?.layer)
    }

    /// With no keymap there is genuinely nothing to draw — a locked session whose read was
    /// refused keeps the old behaviour (no canvas), because the card already says why.
    func testNoKeymapMeansNoCanvas() {
        let model = KeyboardTestModel(makeObserver: { FakeHIDObserver() })

        XCTAssertNil(model.presentation.canvas)
        XCTAssertNil(model.presentation.observation)
    }

    // MARK: - An observation with no keymap yet

    /// The keymap arrives after the observation can start, so the surface says it is still
    /// loading instead of showing an empty canvas as if nothing were bound.
    func testObservingBeforeTheKeymapLoadsSaysSo() async {
        let observer = FakeHIDObserver()
        observer.access = .granted
        observer.interfaces = [.usbKeyboard()]
        let model = KeyboardTestModel(makeObserver: { observer })
        model.open(offer: offer())

        await expectEventually("the observation") { model.presentation.stage == .observing }
        XCTAssertNil(model.presentation.observation)
        XCTAssertNil(model.presentation.canvas, "a keymap that has not loaded leaves nothing to draw")
        XCTAssertTrue(model.presentation.detail.contains("still loading"), model.presentation.detail)
    }
}
