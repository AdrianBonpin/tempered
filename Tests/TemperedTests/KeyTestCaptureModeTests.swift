import XCTest
@testable import Tempered

/// The capture machine, driven as a value: no tap, no TCC, no Core Graphics.
///
/// Every escape the ADR promises is one event here, and every state the surface can show is
/// one transition. The model's half — that the platform driver is actually installed and
/// stopped on these transitions — is `KeyboardTestCaptureTests`.
final class KeyTestCaptureModeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A machine watching a keyboard with Accessibility granted: the state capture may start
    /// from.
    private func ready() -> KeyTestCaptureMachine {
        var machine = KeyTestCaptureMachine()
        machine.apply(.consentChecked(.granted))
        machine.apply(.observationStarted)
        return machine
    }

    /// A machine with the tap installed.
    private func capturing() -> KeyTestCaptureMachine {
        var machine = ready()
        machine.apply(.enableRequested(windowIsFrontmost: true))
        machine.apply(.installSucceeded)
        return machine
    }

    // MARK: - The states

    /// Capture is not offered until the test is watching a keyboard: there is nothing to
    /// capture for, and a bar that could install outside an observation would hold keys back
    /// for no surface at all.
    func testCaptureIsUnavailableUntilTheTestWatchesAKeyboard() {
        var machine = KeyTestCaptureMachine()
        XCTAssertEqual(machine.mode, .unavailable(reason: KeyTestCaptureReason.notWatching))

        machine.apply(.consentChecked(.granted))
        XCTAssertFalse(machine.mode == .ready, "consent alone is not an observation")

        machine.apply(.enableRequested(windowIsFrontmost: true))
        XCTAssertFalse(machine.shouldInstallTap, "nothing can be installed with nothing to capture for")

        machine.apply(.observationStarted)
        XCTAssertEqual(machine.mode, .ready)
    }

    /// The three Accessibility answers map to the three things a surface can offer, and the
    /// mapping is the consent types' own.
    func testTheThreeConsentAnswersAreTheThreeOffers() {
        var machine = KeyTestCaptureMachine()
        machine.apply(.observationStarted)

        machine.apply(.consentChecked(.notDetermined))
        XCTAssertEqual(machine.mode, .needsConsent)
        XCTAssertTrue(machine.hasCheckedAccess)

        machine.apply(.consentChecked(.denied))
        XCTAssertEqual(machine.mode, .refused(reason: KeyTestCaptureReason.denied))

        machine.apply(.consentChecked(.granted))
        XCTAssertEqual(machine.mode, .ready)
    }

    /// The request is recorded so the copy can say "waiting for macOS", and it does not by
    /// itself claim the consent is on.
    func testRequestingConsentWaitsForTheAnswer() {
        var machine = KeyTestCaptureMachine()
        machine.apply(.observationStarted)
        machine.apply(.consentChecked(.notDetermined))
        machine.apply(.consentRequested)

        XCTAssertTrue(machine.hasRequestedAccess)
        XCTAssertEqual(machine.mode, .needsConsent)

        let surface = KeyTestCaptureSurface.make(machine: machine, deviceName: "RanTemper")
        XCTAssertEqual(surface.headline, "Waiting for macOS")
        XCTAssertEqual(surface.action, .openAccessibilitySettings)
    }

    // MARK: - The one guarded transition

    /// A start pressed while the window is not frontmost installs nothing. This is the machine
    /// half of "capture is never active while Tempered is not frontmost"; the model proves the
    /// driver was not touched.
    func testAStartIsRefusedWhileTheWindowIsNotFrontmost() {
        var machine = ready()

        machine.apply(.enableRequested(windowIsFrontmost: false))

        XCTAssertFalse(machine.shouldInstallTap)
        XCTAssertEqual(machine.mode, .ready)

        machine.apply(.enableRequested(windowIsFrontmost: true))
        XCTAssertTrue(machine.shouldInstallTap)
    }

    /// Installing is a state of its own: the surface shows the work in flight, and only the
    /// tap's own answer turns it on.
    func testInstallingBecomesCapturingOnlyWhenTheTapSaysSo() {
        var machine = ready()
        machine.apply(.enableRequested(windowIsFrontmost: true))
        XCTAssertTrue(machine.isInstalling)
        XCTAssertFalse(machine.mode.isCapturing, "a requested tap is not a running one")

        machine.apply(.installSucceeded)
        XCTAssertFalse(machine.isInstalling)
        XCTAssertEqual(machine.mode, .capturing)
    }

    // MARK: - Every escape, at the seam

    /// The visible Stop control.
    func testTheVisibleStopEndsCapture() {
        var machine = capturing()

        machine.apply(.stopRequested)

        XCTAssertEqual(machine.mode, .ready, "Stop returns to the state a person can start from")
        XCTAssertFalse(machine.mode.isCapturing)
    }

    /// The window losing focus: a key must never be swallowed while another app is frontmost.
    func testWindowResignationEndsCaptureAndBlocksAnImmediateRestart() {
        var machine = capturing()

        machine.apply(.windowResigned)

        XCTAssertEqual(machine.mode, .ready)
        XCTAssertFalse(machine.isWindowFrontmost)
        machine.apply(.enableRequested(windowIsFrontmost: false))
        XCTAssertFalse(machine.shouldInstallTap, "a resigned window cannot start capture again")
    }

    /// The test closing or the session ending.
    func testTheObservationEndingEndsCapture() {
        var machine = capturing()

        machine.apply(.observationEnded)

        XCTAssertEqual(machine.mode, .unavailable(reason: KeyTestCaptureReason.notWatching))
        XCTAssertFalse(machine.isInstalling)
    }

    /// macOS disabling the tap (`kCGEventTapDisabledByTimeout` / `ByUserInput`) is a failure
    /// with the platform's reason, never a silent re-arm.
    func testASystemDisabledTapIsAFailureWithItsReason() {
        var machine = capturing()

        machine.apply(.tapDisabledBySystem(reason: "macOS disabled the event tap after a timeout"))

        XCTAssertEqual(
            machine.mode,
            .failed(reason: "macOS disabled the event tap after a timeout")
        )
    }

    /// A tap that cannot install reports the platform's reason and can be retried.
    func testAFailedInstallCarriesTheReasonAndCanBeRetried() {
        var machine = ready()
        machine.apply(.enableRequested(windowIsFrontmost: true))
        machine.apply(.installFailed(reason: "Accessibility is off"))

        XCTAssertEqual(machine.mode, .failed(reason: "Accessibility is off"))
        XCTAssertFalse(machine.shouldInstallTap)

        machine.apply(.enableRequested(windowIsFrontmost: true))
        XCTAssertTrue(machine.shouldInstallTap, "a platform reason is something a person can fix and retry")
    }

    /// Accessibility turned off while capture is running: refused, with the Settings path.
    func testARevokedConsentRefusesAndLeavesNothingInstalled() {
        var machine = capturing()

        machine.apply(.permissionRevoked)

        XCTAssertEqual(machine.mode, .refused(reason: KeyTestCaptureReason.revoked))
        XCTAssertFalse(machine.isInstalling)
        XCTAssertEqual(machine.access, .denied)
    }

    /// A grant made while the test is open takes effect without reopening it.
    func testAGrantArrivingWhileTheTestIsOpenMakesCaptureReady() {
        var machine = KeyTestCaptureMachine()
        machine.apply(.observationStarted)
        machine.apply(.consentChecked(.notDetermined))
        XCTAssertEqual(machine.mode, .needsConsent)

        machine.apply(.consentChecked(.granted))

        XCTAssertEqual(machine.mode, .ready)
    }

    // MARK: - The surface's words

    /// The two facts that must never be confused: which keyboard is being tested, and that
    /// capture is global while it is on. The pill says the state, the popover's paragraph says
    /// what is happening, and the scope sentence — the one that is true in every state, and the
    /// one the pill speaks — names the keyboard and says the capture is not scoped to it.
    func testTheCapturingSurfaceNamesTheTestedKeyboardAndSaysItIsGlobal() {
        let surface = KeyTestCaptureSurface.make(machine: capturing(), deviceName: "RanTemper")

        XCTAssertEqual(surface.statusLabel, "Capturing")
        XCTAssertEqual(surface.action, .stopCapture)
        XCTAssertTrue(surface.isCapturing)
        XCTAssertTrue(surface.headline.contains("every keyboard on this Mac"), surface.headline)
        XCTAssertTrue(surface.detail.contains("RanTemper"), surface.detail)
        XCTAssertTrue(surface.scope.contains("every keyboard"), surface.scope)
        XCTAssertTrue(
            surface.scope.contains("not only RanTemper"),
            "the capture is not scoped to the tested keyboard, and the sentence says so by name: \(surface.scope)"
        )
    }

    /// The scope sentence states the always-passed chord in every state, so it is read before
    /// capture is turned on and again while it is running.
    func testTheScopesStateTheEscapeChordInEveryState() {
        let surface = KeyTestCaptureSurface.make(machine: ready(), deviceName: "RanTemper")
        XCTAssertEqual(surface.statusLabel, "Capture off")
        XCTAssertEqual(surface.action, .startCapture)
        XCTAssertTrue(surface.scope.contains(KeyTestCaptureChord.display), surface.scope)
        XCTAssertTrue(KeyTestCaptureChord.spoken.contains("Control"))

        var unavailable = KeyTestCaptureMachine()
        unavailable.apply(.consentChecked(.granted))
        XCTAssertTrue(
            KeyTestCaptureSurface.make(machine: unavailable, deviceName: "RanTemper")
                .scope.contains(KeyTestCaptureChord.display)
        )
    }

    /// One action per state, and none that a state cannot honour.
    func testEachStateOffersTheOneActionItCanHonour() {
        var machine = KeyTestCaptureMachine()
        XCTAssertNil(KeyTestCaptureSurface.make(machine: machine, deviceName: nil).action)

        machine.apply(.observationStarted)
        machine.apply(.consentChecked(.notDetermined))
        XCTAssertEqual(
            KeyTestCaptureSurface.make(machine: machine, deviceName: nil).action,
            .requestAccessibility
        )

        machine.apply(.consentChecked(.denied))
        XCTAssertEqual(
            KeyTestCaptureSurface.make(machine: machine, deviceName: nil).action,
            .openAccessibilitySettings
        )

        machine.apply(.consentChecked(.granted))
        XCTAssertEqual(
            KeyTestCaptureSurface.make(machine: machine, deviceName: nil).action,
            .startCapture
        )

        machine.apply(.enableRequested(windowIsFrontmost: true))
        XCTAssertNil(
            KeyTestCaptureSurface.make(machine: machine, deviceName: nil).action,
            "installing is in flight, not a thing to press again"
        )

        machine.apply(.installSucceeded)
        XCTAssertEqual(
            KeyTestCaptureSurface.make(machine: machine, deviceName: nil).action,
            .stopCapture
        )
    }

    /// The refused state sends a person to the pane by name, because asking again will
    /// silently do nothing.
    func testTheRefusedBarNamesTheAccessibilityPane() {
        var machine = KeyTestCaptureMachine()
        machine.apply(.observationStarted)
        machine.apply(.consentChecked(.denied))

        let surface = KeyTestCaptureSurface.make(machine: machine, deviceName: nil)
        XCTAssertEqual(surface.action, .openAccessibilitySettings)
        XCTAssertTrue(surface.detail.contains(AccessibilityConsent.settingsPath), surface.detail)
    }

    // MARK: - The consent value itself

    /// macOS's trust bit plus "have we asked" is the three states; the mapping is a pure
    /// function, so the surfaces cannot disagree about what an untrusted app may offer.
    func testTheConsentValueMapsTrustAndRequestHistory() {
        XCTAssertEqual(AccessibilityAccess(isTrusted: true, hasAsked: false), .granted)
        XCTAssertEqual(AccessibilityAccess(isTrusted: true, hasAsked: true), .granted)
        XCTAssertEqual(AccessibilityAccess(isTrusted: false, hasAsked: false), .notDetermined)
        XCTAssertEqual(AccessibilityAccess(isTrusted: false, hasAsked: true), .denied)

        XCTAssertTrue(AccessibilityAccess.granted.allowsCapture)
        XCTAssertFalse(AccessibilityAccess.denied.allowsCapture)
    }

    /// Both consents are drawn by one card, and neither claims to be the other.
    func testTheTwoPermissionsAreDistinctCards() {
        let monitoring = InputMonitoringConsent(stage: .requestable)
        let accessibility = AccessibilityConsent(stage: .requestable)

        XCTAssertEqual(monitoring.cardTitle, "Input Monitoring")
        XCTAssertEqual(accessibility.cardTitle, "Accessibility")
        XCTAssertNotEqual(monitoring.powers, accessibility.powers)
        XCTAssertTrue(accessibility.powers.contains("every keyboard on this Mac"))
        XCTAssertEqual(AccessibilityConsent(stage: .granted).statusLabel, "Granted")
        XCTAssertEqual(AccessibilityConsent(stage: .denied).statusLabel, "Not granted")
        XCTAssertEqual(AccessibilityConsent(stage: .requestable).statusLabel, "Not yet asked")
    }
}
