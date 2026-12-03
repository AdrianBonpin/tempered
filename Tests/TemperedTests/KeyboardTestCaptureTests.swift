import XCTest
@testable import Tempered

/// Capture, driven through the model and the two injectable seams.
///
/// `KeyTestCaptureModeTests` proves the decisions; this file proves that the model actually
/// installs and releases the platform driver on those decisions, that a start without a
/// frontmost window touches nothing, and — the point of the feature — that the observer keeps
/// lighting the canvas while a tap is swallowing keys. No test installs a tap or touches TCC.
@MainActor
final class KeyboardTestCaptureTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    private static let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
    ]

    private func usage(_ id: UInt32) -> UInt32 {
        HIDUsage.usage(page: HIDUsage.keyboardPage, id: id)
    }

    /// One keymap with A on position 0, so a press has a keycap to light.
    private func document() -> KeymapDocument {
        KeymapDocument(
            layers: [
                KeymapLayer(
                    id: 0,
                    name: "KEY",
                    bindings: [
                        BindingValue(behaviorID: 0, param1: usage(0x04), param2: 0),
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

    private func offer() -> KeyboardTestOffer {
        .offered(.usb(name: "RanTemper", identity: .keyboard()))
    }

    private func makeModel(
        accessibility: AccessibilityAccess = .granted
    ) -> (KeyboardTestModel, FakeHIDObserver, FakeEventTap, FakeAccessibilityAccess) {
        let observer = FakeHIDObserver()
        observer.access = .granted
        observer.interfaces = [.usbKeyboard()]
        observer.captureOutcomes = [[.opened]]

        let tap = FakeEventTap()
        let access = FakeAccessibilityAccess(current: accessibility)
        let model = KeyboardTestModel(
            makeObserver: { observer },
            makeTap: { tap },
            accessibility: access
        )
        model.apply(document: document())
        return (model, observer, tap, access)
    }

    /// Opens the surface and waits until the observer is watching and capture's silent
    /// pre-flight has been folded in.
    private func opened(
        _ model: KeyboardTestModel,
        expecting mode: KeyTestCaptureMode
    ) async {
        model.open(offer: offer())
        await expectEventually("the test to be watching") { model.presentation.stage == .observing }
        await expectEventually("the capture state to settle") { model.capture.mode == mode }
    }

    /// Opens, starts capture, and waits until the fake tap has installed and said so.
    private func capturing(
        _ model: KeyboardTestModel,
        _ tap: FakeEventTap
    ) async {
        await opened(model, expecting: .ready)
        model.startCapture(windowIsFrontmost: true)
        await expectEventually("the tap to install") { tap.installCount == 1 }
        tap.report(.installed)
        await expectEventually("capture to be on") { model.isCapturing }
    }

    // MARK: - Asking and starting

    /// Opening the test reads Accessibility without prompting, and it is what makes capture
    /// offerable. Nothing was read before the surface opened.
    func testOpeningTheTestPreflightsAccessibilityWithoutPrompting() async {
        let (model, _, _, access) = makeModel()

        XCTAssertEqual(access.currentCallCount, 0, "the app never reads a consent at launch")
        XCTAssertEqual(access.requestCallCount, 0)

        await opened(model, expecting: .ready)

        XCTAssertGreaterThan(access.currentCallCount, 0, "the silent pre-flight runs when the test opens")
        XCTAssertEqual(access.requestCallCount, 0, "a pre-flight must never raise the prompt")
    }

    /// With Accessibility off, the test still observes and says capture is unavailable-with-a-
    /// path; it does not offer a Start it cannot honour.
    func testWithoutAccessibilityTheTestObservesButOffersTheSettingsPath() async {
        let (model, _, tap, _) = makeModel(accessibility: .denied)

        await opened(model, expecting: .refused(reason: KeyTestCaptureReason.denied))

        XCTAssertEqual(model.presentation.stage, .observing, "the canvas still works observer-only")
        XCTAssertEqual(model.capture.action, .openAccessibilitySettings)
        model.startCapture(windowIsFrontmost: true)
        XCTAssertEqual(tap.installCount, 0, "a refused consent installs nothing")
    }

    /// The request is the prompt, made once, and only from the state that offers it.
    func testRequestingAccessibilityAsksOnceAndFoldsTheAnswerIn() async {
        let (model, _, _, access) = makeModel(accessibility: .notDetermined)
        access.afterRequest = .granted

        await opened(model, expecting: .needsConsent)
        XCTAssertEqual(access.requestCallCount, 0)

        model.requestAccessibilityConsent()
        await expectEventually("the grant to arrive") { model.capture.mode == .ready }
        model.requestAccessibilityConsent()

        XCTAssertEqual(access.requestCallCount, 1, "a second click does not re-ask")
        XCTAssertEqual(model.capture.action, .startCapture)
    }

    /// **The frontmost guard.** A start pressed while another app is frontmost installs
    /// nothing at all — not a tap that is immediately stopped, no tap.
    func testCaptureIsNotInstalledWhileAnotherAppIsFrontmost() async {
        let (model, _, tap, _) = makeModel()
        await opened(model, expecting: .ready)

        model.startCapture(windowIsFrontmost: false)

        XCTAssertEqual(tap.installCount, 0)
        XCTAssertFalse(model.isCapturing)
        XCTAssertEqual(model.capture.action, .startCapture)

        model.startCapture(windowIsFrontmost: true)
        await expectEventually("the tap to install") { tap.installCount == 1 }
    }

    /// The refused state's button opens the Accessibility pane, by the URL the consent type
    /// names.
    func testTheSettingsActionOpensTheAccessibilityPane() async {
        let (model, _, _, _) = makeModel(accessibility: .denied)
        await opened(model, expecting: .refused(reason: KeyTestCaptureReason.denied))

        var openedURL: URL?
        model.performCapture(.openAccessibilitySettings, windowIsFrontmost: true) { openedURL = $0 }

        XCTAssertEqual(openedURL?.absoluteString, AccessibilityConsent.settingsURLString)
    }

    // MARK: - The observer keeps working while capture does

    /// The fact the whole feature depends on: the tap is in front of the apps, and the HID
    /// observer is upstream of it, so the canvas must keep lighting presses while capture is on.
    func testTheCanvasStillLightsWhileCaptureIsOn() async {
        let (model, observer, tap, _) = makeModel()
        await capturing(model, tap)

        observer.press([a()])
        await expectEventually("the press to reach the canvas") {
            model.presentation.canvas?.glowingPositions == [0]
        }

        XCTAssertTrue(model.isCapturing, "the press was seen while keys were being held back")
        XCTAssertEqual(model.presentation.capture.mode, .capturing)
        XCTAssertEqual(model.presentation.capture.action, .stopCapture)
    }

    /// The canvas is a read-out, not a filter: releasing every key clears it while capture
    /// stays on.
    func testReleasingEveryKeyClearsTheCanvasButNotCapture() async {
        let (model, observer, tap, _) = makeModel()
        await capturing(model, tap)

        observer.press([a()])
        await expectEventually("the press to light") { model.presentation.canvas?.glowingPositions == [0] }

        observer.press([])
        await expectEventually("the glow to clear") { model.presentation.canvas?.glowingPositions == [] }
        XCTAssertTrue(model.isCapturing)
    }

    // MARK: - Every escape releases the platform driver

    /// The visible Stop: the driver is stopped, and the bar returns to the state a person can
    /// start from.
    func testStopCaptureReleasesTheTap() async {
        let (model, _, tap, _) = makeModel()
        await capturing(model, tap)

        model.stopCapture()
        await expectEventually("the tap to stop") { tap.stopCount == 1 }

        XCTAssertFalse(model.isCapturing)
        XCTAssertEqual(model.capture.action, .startCapture)
    }

    /// Window deactivation: keys are never swallowed while another app is frontmost.
    func testLosingWindowFocusReleasesTheTap() async {
        let (model, _, tap, _) = makeModel()
        await capturing(model, tap)

        model.windowLostFocus()
        await expectEventually("the tap to stop") { tap.stopCount == 1 }

        XCTAssertFalse(model.isCapturing)
        model.startCapture(windowIsFrontmost: false)
        XCTAssertEqual(tap.installCount, 1, "a resigned window cannot reinstall")
    }

    /// The test closing (and with it the session's surface): capture cannot outlive it.
    func testClosingTheTestReleasesTheTapAndForgetsCapture() async {
        let (model, _, tap, _) = makeModel()
        await capturing(model, tap)

        model.close()
        await expectEventually("the tap to stop") { tap.stopCount == 1 }

        XCTAssertFalse(model.isCapturing)
        XCTAssertEqual(model.capture.mode, .unavailable(reason: KeyTestCaptureReason.notWatching))
        XCTAssertEqual(tap.installCount, 1)
    }

    /// macOS disabling the tap (`kCGEventTapDisabledByTimeout` / `ByUserInput`): capture ends
    /// with the platform's reason, and is not silently re-armed.
    func testASystemDisabledTapEndsCaptureWithTheReason() async {
        let (model, _, tap, _) = makeModel()
        await capturing(model, tap)

        tap.report(.disabledBySystem(reason: "macOS disabled the event tap after a timeout"))
        await expectEventually("the tap to stop") { tap.stopCount == 1 }

        XCTAssertEqual(
            model.capture.mode,
            .failed(reason: "macOS disabled the event tap after a timeout")
        )
        XCTAssertFalse(model.isCapturing)
    }

    /// The always-passed chord: the tap let the event through and reported it, and capture
    /// ends without the person touching the mouse.
    func testTheAlwaysPassedChordReleasesCapture() async {
        let (model, _, tap, _) = makeModel()
        await capturing(model, tap)

        tap.report(.escapeChord)
        await expectEventually("the tap to stop") { tap.stopCount == 1 }

        XCTAssertFalse(model.isCapturing)
        XCTAssertEqual(model.capture.mode, .ready)
    }

    /// A tap that cannot install says so, in the platform's words, and stops nothing that was
    /// not installed.
    func testAFailedInstallIsReportedAndLeavesCaptureOff() async {
        let (model, _, tap, _) = makeModel()
        await opened(model, expecting: .ready)

        model.startCapture(windowIsFrontmost: true)
        await expectEventually("the install to start") { tap.installCount == 1 }
        tap.report(.failed(reason: "Accessibility is off for Tempered"))
        await expectEventually("the failure to land") {
            model.capture.mode == .failed(reason: "Accessibility is off for Tempered")
        }

        XCTAssertFalse(model.isCapturing)
        XCTAssertEqual(model.capture.action, .startCapture, "a platform reason is retryable")
        XCTAssertTrue(model.capture.detail.contains("Accessibility is off for Tempered"))
    }

    /// Accessibility turned off in System Settings while capture runs: the next silent read
    /// refuses the state and releases the tap.
    func testARevokedConsentStopsCaptureAndRefuses() async {
        let (model, _, tap, access) = makeModel()
        await capturing(model, tap)

        access.current = .denied
        model.refreshAccessibility()
        await expectEventually("the tap to stop") { tap.stopCount == 1 }

        XCTAssertFalse(model.isCapturing)
        XCTAssertEqual(model.capture.mode, .refused(reason: KeyTestCaptureReason.revoked))
    }
}
