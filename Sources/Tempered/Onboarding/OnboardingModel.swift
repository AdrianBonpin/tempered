import Foundation
import Observation

/// The first-run flow's state machine: which step is on screen, whether the flow has
/// been finished, and the live Input Monitoring consent its permission step shows.
///
/// It is a plain `@Observable` model over an injected `PreferenceStore`, for the same
/// reason `TemperedSettings` is: the step index survives a relaunch (macOS relaunches the
/// app when Input Monitoring is granted mid-flow), and a test that proves it must not
/// touch this Mac's preferences. The store is the *only* persisted state besides the
/// completion flag, and both keys are spelled out because the key is the persisted
/// contract a person can remove with `defaults delete`.
///
/// ## What it is
///
/// A screen, not a gate (ADR 0006):
///
/// - it appears once, and after Skip, Ready or Escape it records that it has been shown;
/// - it is re-openable from Settings, where the same model starts at Welcome again;
/// - nothing in the app is blocked by it, and leaving it never grants or denies anything
///   except by the one button on the permission card.
///
/// ## What it is not
///
/// It is not the Keyboard Test's observer. `grant()` calls the same platform request the
/// test's card calls (`InputMonitoringAccessService`), through the injectable
/// `InputMonitoringAccessChecking` seam, and starts no observation and seizes no device.
/// The permission's three states and every sentence live in `InputMonitoringConsent`, so
/// the flow and the in-context card cannot disagree.
@MainActor
@Observable
final class OnboardingModel {
    /// The key recording that the flow has been finished or skipped. A person can see the
    /// flow again with `defaults delete com.adrianbonpin.tempered onboarding.completed`.
    static let completedKey = "onboarding.completed"

    /// The key holding the step index, so a relaunch mid-flow resumes on the same step.
    static let stepKey = "onboarding.step"

    /// The UI-test suite used by `--ui-test-onboarding`, cleared as that launch starts.
    /// A flow that completes in a test must not record that on the Mac running it.
    static let uiTestSuite = "com.adrianbonpin.tempered.uitest.onboarding"

    /// The stored value that means "finished". A string rather than a `Bool` because
    /// `PreferenceStore` is one string seam, and a plist a person can read.
    static let completedValue = "true"

    private let store: any PreferenceStore
    private let accessChecker: any InputMonitoringAccessChecking
    private let accessibilityChecker: any AccessibilityAccessChecking

    /// The step on screen.
    private(set) var step: OnboardingStep

    /// Whether the flow has been finished or skipped — the flag that keeps it from
    /// reappearing on its own.
    private(set) var hasCompleted: Bool

    /// Whether the flow is on screen. The two hosts (`RootView` for the first run,
    /// `SettingsPane` when reopened) present from this one value.
    var isPresented = false

    /// macOS's last answer about Input Monitoring. Starts undecided and is refreshed when
    /// the flow appears, while it is visible, and when the app becomes active again.
    private(set) var access: InputMonitoringAccess = .notDetermined

    /// macOS's last answer about Accessibility — the second consent, and a separate decision
    /// from Input Monitoring (ADR 0007). Read and refreshed exactly the same way.
    private(set) var accessibility: AccessibilityAccess = .notDetermined

    init(
        store: any PreferenceStore = UserDefaultsPreferenceStore(defaults: .standard),
        accessChecker: any InputMonitoringAccessChecking = SystemInputMonitoringAccess(),
        accessibilityChecker: any AccessibilityAccessChecking = SystemAccessibilityAccess()
    ) {
        self.store = store
        self.accessChecker = accessChecker
        self.accessibilityChecker = accessibilityChecker
        step = OnboardingStep(persisted: store.string(forKey: Self.stepKey))
        hasCompleted = store.string(forKey: Self.completedKey) == Self.completedValue
    }

    // MARK: - Reading and asking

    /// The consent the card draws: the same type and the same sentences the Keyboard Test's
    /// in-context card uses.
    var consent: InputMonitoringConsent {
        InputMonitoringConsent(stage: InputMonitoringConsent.Stage(access))
    }

    /// The second consent's card, in the same shape and with its own sentences.
    var accessibilityConsent: AccessibilityConsent {
        AccessibilityConsent(stage: AccessibilityConsent.Stage(accessibility))
    }

    /// The System Settings pane, for the Input Monitoring card's action.
    var settingsURL: URL? {
        URL(string: InputMonitoringConsent.settingsURLString)
    }

    /// The System Settings pane, for the Accessibility card's action.
    var accessibilitySettingsURL: URL? {
        URL(string: AccessibilityConsent.settingsURLString)
    }

    /// Re-reads the platform's answer without prompting. Called on appearance, by the poll
    /// while the flow is on screen, and when the app becomes active — the person grants the
    /// permission in System Settings and comes back.
    func refreshAccess() {
        access = accessChecker.currentAccess()
    }

    /// Re-reads Accessibility without prompting, alongside Input Monitoring.
    func refreshAccessibility() {
        accessibility = accessibilityChecker.currentAccess()
    }

    /// Polls while the flow is visible, so a change made in System Settings shows up within
    /// about two seconds. Cancelled with the view's `.task` when the flow goes away.
    func watchAccess(interval: Duration = .milliseconds(1500)) async {
        refreshAccess()
        refreshAccessibility()
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            if Task.isCancelled { break }
            refreshAccess()
            refreshAccessibility()
        }
    }

    /// The card's one action: ask macOS, when asking is still the thing that works.
    ///
    /// Guarded on `needsRequest` so a stale click cannot re-ask after a denial (macOS would
    /// stay silent) or after a grant (there is nothing to ask). It starts no observation:
    /// the Keyboard Test remains the only observer.
    func grant() {
        guard consent.needsRequest else { return }
        access = accessChecker.requestAccess()
    }

    /// The Accessibility card's one action: ask macOS, when asking is still the thing that
    /// works. Guarded for the same reasons as `grant()`; it starts no capture.
    func grantAccessibility() {
        guard accessibilityConsent.needsRequest else { return }
        accessibility = accessibilityChecker.requestAccess()
    }

    // MARK: - Moving through the flow

    /// Whether the Back button does anything. Welcome is the first step.
    var canGoBack: Bool { step != OnboardingStep.allCases.first }

    /// The primary button's title: Continue until the flow has nothing left to continue to.
    var primaryTitle: String { step == .ready ? "Done" : "Continue" }

    /// One step forward. From the last step the primary button finishes the flow, which is
    /// what "Done" means.
    func advance() {
        guard let next = OnboardingStep(rawValue: step.rawValue + 1) else {
            finish()
            return
        }
        step = next
        persistStep()
    }

    /// One step back, clamped at Welcome.
    func back() {
        guard let previous = OnboardingStep(rawValue: step.rawValue - 1) else { return }
        step = previous
        persistStep()
    }

    /// Ends the flow: Skip, Escape, or the last step's Done. Records that it has been shown
    /// so it never appears on its own again.
    func finish() {
        markComplete()
        isPresented = false
    }

    /// The sheet's `onDismiss`: a dismissal by any route is still a finished flow. Kept
    /// separate from `finish()` so an already-recorded completion is not rewritten.
    func dismissed() {
        if !hasCompleted { markComplete() }
        isPresented = false
    }

    /// Re-opens the flow from Settings at Welcome. The completion flag is untouched — the
    /// flow was already finished — but the step index starts over so the way back is the
    /// whole explanation, not the screen the person happened to leave.
    func present() {
        step = .welcome
        persistStep()
        isPresented = true
    }

    // MARK: - Persistence

    private func persistStep() {
        store.set(String(step.rawValue), forKey: Self.stepKey)
    }

    private func markComplete() {
        hasCompleted = true
        store.set(Self.completedValue, forKey: Self.completedKey)
        step = .welcome
        persistStep()
    }

    // MARK: - The launches

    /// The model a launch uses.
    ///
    /// An ordinary launch reads and writes the app's own preferences and shows the flow
    /// only when it has not been completed. A UI-test launch either suppresses it (Demo
    /// Mode, or the explicit skip flag) or asks for it with a cleared store of its own
    /// (`--ui-test-onboarding`).
    static func forLaunch(arguments: [String] = ProcessInfo.processInfo.arguments) -> OnboardingModel {
        let model = OnboardingModel(store: launchStore(arguments: arguments))
        model.isPresented = !UITestLaunch.suppressesOnboarding(arguments: arguments) && !model.hasCompleted
        return model
    }

    /// The model Settings re-opens: the app's own store, nothing presented until the
    /// section's button asks, and no completion flag read as a reason to refuse. Settings
    /// is the way back, so it must work whether or not the first run was finished.
    static func reopened() -> OnboardingModel {
        OnboardingModel(store: UserDefaultsPreferenceStore(defaults: .standard))
    }

    /// The store this launch reads: the app's own, or a cleared suite for the UI test that
    /// asked to see the flow. It fails closed (an in-memory store) if the suite cannot be
    /// created, rather than writing a test's completion into this Mac's preferences.
    private static func launchStore(arguments: [String]) -> any PreferenceStore {
        guard UITestLaunch.onboardingRequested(arguments: arguments) else {
            return UserDefaultsPreferenceStore(defaults: .standard)
        }
        guard let defaults = UserDefaults(suiteName: uiTestSuite) else {
            return InMemoryPreferenceStore()
        }
        defaults.removePersistentDomain(forName: uiTestSuite)
        return UserDefaultsPreferenceStore(defaults: defaults)
    }
}
