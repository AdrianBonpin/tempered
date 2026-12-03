import XCTest
@testable import Tempered

/// The first-run flow as a state machine, and the permission card's mapping from the
/// live consent to the one action it offers.
///
/// Everything here runs over an `InMemoryPreferenceStore` and a fake
/// `InputMonitoringAccessChecking`: no test touches this Mac's preferences, the real
/// Input Monitoring state, or the checkout (AGENTS.md's harness rules). The UI test
/// proves the same flow in the running app.
@MainActor
final class OnboardingTests: XCTestCase {
    /// A stand-in for macOS: what it says now, what it says after the request, and how
    /// often each was asked.
    private final class FakeInputMonitoringAccess: InputMonitoringAccessChecking, @unchecked Sendable {
        var current: InputMonitoringAccess
        var afterRequest: InputMonitoringAccess
        private(set) var currentCalls = 0
        private(set) var requestCalls = 0

        init(current: InputMonitoringAccess = .notDetermined, afterRequest: InputMonitoringAccess? = nil) {
            self.current = current
            self.afterRequest = afterRequest ?? current
        }

        func currentAccess() -> InputMonitoringAccess {
            currentCalls += 1
            return current
        }

        @discardableResult
        func requestAccess() -> InputMonitoringAccess {
            requestCalls += 1
            current = afterRequest
            return current
        }
    }

    private func model(
        store: InMemoryPreferenceStore = InMemoryPreferenceStore(),
        access: FakeInputMonitoringAccess = FakeInputMonitoringAccess(),
        accessibility: FakeAccessibilityAccess = FakeAccessibilityAccess()
    ) -> OnboardingModel {
        OnboardingModel(store: store, accessChecker: access, accessibilityChecker: accessibility)
    }

    // MARK: - The step machine

    /// A first run starts at Welcome, has recorded nothing, and presents nothing on its own:
    /// the launch asks, and `presentOnFirstRun` is what answers.
    func testAFirstRunStartsAtWelcomeWithNothingRecorded() {
        let store = InMemoryPreferenceStore()
        let model = model(store: store)

        XCTAssertEqual(model.step, .welcome)
        XCTAssertFalse(model.hasCompleted)
        XCTAssertNil(store.string(forKey: OnboardingModel.completedKey))
        XCTAssertFalse(model.isPresented, "the model alone does not present anything")
    }

    /// Continue and Back move one step, in both directions, through the four steps.
    func testAdvancingAndGoingBackMoveThroughTheSteps() {
        let model = model()

        model.advance()
        XCTAssertEqual(model.step, .inputMonitoring)
        model.advance()
        XCTAssertEqual(model.step, .accessibility)
        model.advance()
        XCTAssertEqual(model.step, .ready)

        model.back()
        XCTAssertEqual(model.step, .accessibility)
        model.back()
        XCTAssertEqual(model.step, .inputMonitoring)
        model.back()
        XCTAssertEqual(model.step, .welcome)
    }

    /// Back at Welcome does nothing — it is clamped rather than wrapping to the last step.
    func testBackClampsAtWelcome() {
        let model = model()

        XCTAssertFalse(model.canGoBack)
        model.back()

        XCTAssertEqual(model.step, .welcome)
    }

    /// Four steps, in this order, numbered 1 to 4: the page dots and VoiceOver's "Step N of
    /// 4" read the same list, so a fifth step added without a decision here would be caught
    /// by both this and the UI test.
    func testTheFlowHasFourStepsInOrder() {
        XCTAssertEqual(
            OnboardingStep.allCases,
            [.welcome, .inputMonitoring, .accessibility, .ready]
        )
        XCTAssertEqual(OnboardingStep.allCases.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(OnboardingStep.count, 4)
    }

    /// The last step's primary action (Done) closes the flow instead of walking off the end.
    /// Nothing is written there: the show was recorded when the flow appeared, so closing is
    /// not what records it and cannot be what forgets it.
    func testAdvancingPastReadyClosesTheFlow() {
        let store = InMemoryPreferenceStore()
        let model = model(store: store)

        model.advance()
        model.advance()
        model.advance()
        XCTAssertEqual(model.step, .ready)
        XCTAssertEqual(model.primaryTitle, "Done")

        model.advance()

        XCTAssertFalse(model.isPresented)
        XCTAssertEqual(model.step, .welcome)
        XCTAssertNil(store.string(forKey: OnboardingModel.completedKey), "closing is not what records the show")
    }

    // MARK: - At most once per install

    /// **The rule.** The show is written when the flow is *presented*, so what the store holds
    /// means "this install has shown the flow", not "this person finished it".
    func testPresentingTheFlowRecordsItImmediately() {
        let store = InMemoryPreferenceStore()
        let model = model(store: store)

        XCTAssertTrue(model.presentOnFirstRun())

        XCTAssertTrue(model.isPresented)
        XCTAssertTrue(model.hasCompleted)
        XCTAssertEqual(store.string(forKey: OnboardingModel.completedKey), OnboardingModel.completedValue)
        XCTAssertEqual(model.step, .welcome, "presenting does not move the flow")
    }

    /// A second model over the same store *is* the next launch: it presents nothing, and
    /// writes nothing further.
    func testASecondLaunchPresentsNothing() {
        let store = InMemoryPreferenceStore()
        XCTAssertTrue(model(store: store).presentOnFirstRun())

        let nextLaunch = model(store: store)

        XCTAssertTrue(nextLaunch.hasCompleted)
        XCTAssertFalse(nextLaunch.presentOnFirstRun(), "the flow is shown once per install")
        XCTAssertFalse(nextLaunch.isPresented)
    }

    /// **The nag this rule exists to prevent.** Quitting on step 2 — or a relaunch in the
    /// middle of the flow — is not a reason to meet the flow again, and it does not resume
    /// where it left off either: the next launch is simply onboarded. Nothing about a step is
    /// persisted, so there is no index for a relaunch to read.
    func testQuittingMidFlowNeverBringsTheFlowBack() {
        let store = InMemoryPreferenceStore()
        let first = model(store: store)
        first.presentOnFirstRun()
        first.advance()
        XCTAssertEqual(first.step, .inputMonitoring)
        // No finish and no skip: the app is quit here.

        let relaunched = model(store: store)

        XCTAssertTrue(relaunched.hasCompleted)
        XCTAssertFalse(relaunched.presentOnFirstRun())
        XCTAssertEqual(relaunched.step, .welcome, "nothing resumes across launches")
        XCTAssertFalse(relaunched.isPresented)
    }

    /// Every route out of the flow — Skip from any step, Escape (the same `finish`), Ready's
    /// Done — takes it off screen, leaves the recorded show where it was, and grants nothing.
    func testEveryRouteOutClosesTheFlowAndGrantsNothing() {
        let access = FakeInputMonitoringAccess(current: .notDetermined)

        for step in OnboardingStep.allCases {
            let store = InMemoryPreferenceStore()
            let model = model(store: store, access: access)
            model.presentOnFirstRun()
            while model.step != step { model.advance() }

            model.finish()

            XCTAssertFalse(model.isPresented, "finish closes the flow from \(step)")
            XCTAssertTrue(model.hasCompleted)
            XCTAssertEqual(store.string(forKey: OnboardingModel.completedKey), OnboardingModel.completedValue)
        }

        XCTAssertEqual(access.requestCalls, 0, "leaving the flow is not a consent decision")

        // The sheet's own dismissal is the same outcome — and never a second write.
        let store = InMemoryPreferenceStore()
        let dismissed = model(store: store)
        dismissed.presentOnFirstRun()
        dismissed.dismissed()

        XCTAssertFalse(dismissed.isPresented)
        XCTAssertEqual(store.string(forKey: OnboardingModel.completedKey), OnboardingModel.completedValue)
    }

    /// Reopening from Settings presents the flow at Welcome, keeps the completion, and closing
    /// it leaves the app exactly as onboarded as it found it.
    func testReopeningStartsAtWelcomeAndKeepsTheCompletion() {
        let store = InMemoryPreferenceStore([OnboardingModel.completedKey: OnboardingModel.completedValue])
        let model = model(store: store)

        model.present()

        XCTAssertTrue(model.isPresented)
        XCTAssertEqual(model.step, .welcome)
        XCTAssertTrue(model.hasCompleted)
        XCTAssertEqual(store.string(forKey: OnboardingModel.completedKey), OnboardingModel.completedValue)

        model.finish()

        XCTAssertFalse(model.isPresented)
        XCTAssertEqual(
            store.string(forKey: OnboardingModel.completedKey),
            OnboardingModel.completedValue,
            "closing a reopened flow leaves the install onboarded"
        )
    }

    // MARK: - The permission card

    /// The card's one action, in the three states: the request while it can still ask, the
    /// System Settings path once a denial is recorded, and nothing at all when granted.
    func testTheFirstRunActionForEachConsentState() {
        XCTAssertNil(InputMonitoringConsent(stage: .granted).onboardingActionLabel)

        let requestable = InputMonitoringConsent(stage: .requestable)
        XCTAssertEqual(requestable.onboardingActionLabel, "Grant")
        XCTAssertTrue(requestable.needsRequest)
        XCTAssertNil(requestable.actionURLString, "the request is the prompt, not a Settings trip")

        let denied = InputMonitoringConsent(stage: .denied)
        XCTAssertEqual(denied.onboardingActionLabel, "Open System Settings")
        XCTAssertTrue(denied.needsSettings)
        XCTAssertEqual(denied.actionURLString, InputMonitoringConsent.settingsURLString)
    }

    /// The status pill's words, one per state, and the card's spoken value begins with it.
    func testTheStatusPillNamesAllThreeStates() {
        XCTAssertEqual(InputMonitoringConsent(stage: .granted).statusLabel, "Granted")
        XCTAssertEqual(InputMonitoringConsent(stage: .requestable).statusLabel, "Not yet asked")
        XCTAssertEqual(InputMonitoringConsent(stage: .denied).statusLabel, "Not granted")

        let granted = InputMonitoringConsent(stage: .granted)
        XCTAssertTrue(granted.cardAccessibilityValue.hasPrefix("Granted."))
        XCTAssertEqual(granted.relaunchNote != nil, true, "a grant says a relaunch may be needed")
        XCTAssertNil(InputMonitoringConsent(stage: .requestable).relaunchNote)
    }

    /// Constructing the model does not touch the platform at all — the app never asks for
    /// (or checks) the consent at launch; the flow reads it when its step appears.
    func testConstructingTheModelDoesNotReadThePermission() {
        let access = FakeInputMonitoringAccess(current: .granted)

        _ = model(access: access)

        XCTAssertEqual(access.currentCalls, 0)
    }

    /// A refresh is a check, not a request: it reads the state and asks macOS nothing.
    func testRefreshingReadsTheLiveStateWithoutPrompting() {
        let access = FakeInputMonitoringAccess(current: .denied)
        let model = model(access: access)

        model.refreshAccess()

        XCTAssertEqual(model.access, .denied)
        XCTAssertEqual(model.consent.stage, .denied)
        XCTAssertEqual(access.currentCalls, 1)
        XCTAssertEqual(access.requestCalls, 0, "a read never raises the prompt")
    }

    /// Grant asks once and records the answer; a second click does not re-ask, which
    /// matters because a recorded denial would never re-prompt anyway.
    func testGrantingAsksOnceAndRecordsTheAnswer() {
        let access = FakeInputMonitoringAccess(current: .notDetermined, afterRequest: .granted)
        let model = model(access: access)
        model.refreshAccess()

        model.grant()
        model.grant()

        XCTAssertEqual(access.requestCalls, 1, "the request is made once")
        XCTAssertEqual(model.access, .granted)
        XCTAssertEqual(model.consent.stage, .granted)
        XCTAssertNil(model.consent.onboardingActionLabel, "a grant leaves nothing to ask")
    }

    /// A denial cannot be re-prompted, so Grant is not the action there: the model's
    /// grant is inert and the card offers System Settings instead.
    func testGrantingDoesNothingWhenTheStateIsDenied() {
        let access = FakeInputMonitoringAccess(current: .denied)
        let model = model(access: access)
        model.refreshAccess()

        model.grant()

        XCTAssertEqual(access.requestCalls, 0)
        XCTAssertEqual(model.consent.onboardingActionLabel, "Open System Settings")
    }

    // MARK: - The second permission

    /// Accessibility is its own card, with its own words: it is not Input Monitoring renamed.
    func testTheAccessibilityCardIsItsOwnConsent() {
        let accessibility = FakeAccessibilityAccess(current: .notDetermined)
        let model = model(accessibility: accessibility)

        model.refreshAccessibility()

        XCTAssertEqual(model.accessibilityConsent.stage, .requestable)
        XCTAssertEqual(model.accessibilityConsent.cardTitle, "Accessibility")
        XCTAssertTrue(model.accessibilityConsent.powers.contains("every keyboard on this Mac"))
        XCTAssertNotEqual(model.accessibilityConsent.powers, model.consent.powers)
        XCTAssertEqual(model.accessibilitySettingsURL?.absoluteString, AccessibilityConsent.settingsURLString)
    }

    /// Refreshing reads both consents without prompting either.
    func testRefreshingReadsAccessibilityWithoutPrompting() {
        let accessibility = FakeAccessibilityAccess(current: .denied)
        let model = model(accessibility: accessibility)

        model.refreshAccessibility()

        XCTAssertEqual(model.accessibility, .denied)
        XCTAssertEqual(model.accessibilityConsent.stage, .denied)
        XCTAssertEqual(accessibility.currentCallCount, 1)
        XCTAssertEqual(accessibility.requestCallCount, 0)
    }

    /// Grant asks once and records the answer; a second click does not re-ask.
    func testGrantingAccessibilityAsksOnceAndRecordsTheAnswer() {
        let accessibility = FakeAccessibilityAccess(current: .notDetermined, afterRequest: .granted)
        let model = model(accessibility: accessibility)
        model.refreshAccessibility()

        model.grantAccessibility()
        model.grantAccessibility()

        XCTAssertEqual(accessibility.requestCallCount, 1)
        XCTAssertEqual(model.accessibility, .granted)
        XCTAssertNil(model.accessibilityConsent.onboardingActionLabel)
    }

    /// A recorded refusal is System Settings' business, not a prompt's.
    func testGrantingAccessibilityDoesNothingWhenDenied() {
        let accessibility = FakeAccessibilityAccess(current: .denied)
        let model = model(accessibility: accessibility)
        model.refreshAccessibility()

        model.grantAccessibility()

        XCTAssertEqual(accessibility.requestCallCount, 0)
        XCTAssertEqual(model.accessibilityConsent.onboardingActionLabel, "Open System Settings")
    }

    /// Constructing either model touches neither platform consent.
    func testConstructingTheModelDoesNotReadAccessibility() {
        let accessibility = FakeAccessibilityAccess(current: .granted)

        _ = model(accessibility: accessibility)

        XCTAssertEqual(accessibility.currentCallCount, 0)
    }

    // MARK: - The launches

    /// `--ui-test-onboarding` presents the flow over a cleared store of its own; a Demo
    /// Mode launch never sees it; and the explicit skip flag hides it without starting a
    /// session (the launch the connect-screen tests make).
    func testTheOnboardingArgumentsDecideWhetherTheFlowAppears() {
        let requested = OnboardingModel.forLaunch(arguments: ["Tempered", UITestLaunch.onboardingArgument])
        XCTAssertTrue(requested.isPresented)
        XCTAssertTrue(requested.hasCompleted, "the launch records the show as it presents it")

        let demo = OnboardingModel.forLaunch(
            arguments: ["Tempered", UITestLaunch.demoArgument, DemoDeviceOption.temper.id]
        )
        XCTAssertFalse(demo.isPresented)

        let skipped = OnboardingModel.forLaunch(arguments: ["Tempered", UITestLaunch.skipOnboardingArgument])
        XCTAssertFalse(skipped.isPresented)
    }
}
