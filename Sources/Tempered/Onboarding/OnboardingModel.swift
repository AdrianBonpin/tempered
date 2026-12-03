import Foundation
import Observation

/// The first-run flow's state machine: which step is on screen, whether the flow has
/// been shown, and the live Input Monitoring and Accessibility consents its two
/// permission steps show.
///
/// It is a plain `@Observable` model over an injected `PreferenceStore`, for the same
/// reason `TemperedSettings` is: a test that proves the flow must not touch this Mac's
/// preferences. There is exactly **one** persisted key — the flag saying the flow has been
/// shown — and it is spelled out here because it is the persisted contract a person can
/// remove with `defaults delete`.
///
/// ## What it is
///
/// A screen, not a gate (ADR 0006):
///
/// - it appears **at most once per install**: the flag is written when the flow is
///   *presented*, not when it is dismissed, so every way out (Skip, Escape, Ready's action,
///   or quitting the app mid-flow) ends it for good and no launch resumes it;
/// - it is re-openable from Settings, where the same model starts at Welcome again and the
///   completion is neither cleared nor rewritten;
/// - nothing in the app is blocked by it, and leaving it never grants or denies anything
///   except by the one button on each permission card.
///
/// ## What it is not
///
/// It is not the Keyboard Test's observer. `grant()` calls the same platform request the
/// test's card calls (`InputMonitoringAccessService`), through the injectable
/// `InputMonitoringAccessChecking` seam, and starts no observation and seizes no device.
/// The permission's three states and every sentence live in `InputMonitoringConsent`, so
/// the flow and the in-context card cannot disagree.
///
/// The second consent is the same shape and a separate decision (ADR 0007):
/// `grantAccessibility()` asks macOS for Accessibility through
/// `AccessibilityAccessChecking`, starts no capture, and every sentence it shows lives in
/// `AccessibilityConsent`. Two consents, two steps — watching a keyboard is not the same
/// as holding its keys back from other apps.
@MainActor
@Observable
final class OnboardingModel {
    /// The key recording that the flow has been **shown**. Written the moment it is
    /// presented, which is what makes it appear at most once per install. A person can see
    /// the flow again with `defaults delete com.adrianbonpin.tempered onboarding.completed`
    /// or, without leaving the app, from Settings › Permissions › Open Setup.
    static let completedKey = "onboarding.completed"

    /// The UI-test suite used by `--ui-test-onboarding`, cleared as that launch starts.
    /// A flow that completes in a test must not record that on the Mac running it.
    static let uiTestSuite = "com.adrianbonpin.tempered.uitest.onboarding"

    /// The stored value that means "finished". A string rather than a `Bool` because
    /// `PreferenceStore` is one string seam, and a plist a person can read.
    static let completedValue = "true"

    private let store: any PreferenceStore
    private let accessChecker: any InputMonitoringAccessChecking
    private let accessibilityChecker: any AccessibilityAccessChecking

    /// The step on screen. It starts at Welcome on every presentation and is *not*
    /// persisted: the flow never resumes across launches, so there is no stored index for a
    /// relaunch to read.
    private(set) var step: OnboardingStep

    /// Whether the flow has been shown — the flag that keeps it from reappearing on its own.
    /// It is written at presentation, so "shown" is what it means, not "finished".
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
        step = .welcome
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
    }

    /// One step back, clamped at Welcome.
    func back() {
        guard let previous = OnboardingStep(rawValue: step.rawValue - 1) else { return }
        step = previous
    }

    /// Presents the flow on a launch whose store says it has not been shown, and records
    /// that it has been — **at this moment**, not when it is dismissed.
    ///
    /// That ordering is the whole "at most once per install" rule: a person who quits on
    /// step 2, or whose Mac restarts mid-flow, has still seen it, and the next launch does
    /// not show it again. It returns whether it presented anything, which is what the
    /// launch reads; a store that already recorded the show is left alone.
    @discardableResult
    func presentOnFirstRun() -> Bool {
        guard !hasCompleted else { return false }
        hasCompleted = true
        store.set(Self.completedValue, forKey: Self.completedKey)
        isPresented = true
        return true
    }

    /// Ends the flow: Skip, Escape, or the last step's Done. Nothing is recorded here — it
    /// was recorded when the flow was presented — so any exit from any step, at any time, is
    /// the same exit as far as the flag is concerned.
    func finish() {
        close()
    }

    /// The sheet's `onDismiss`: the flow left the screen by some route of its own. Kept
    /// separate from `finish()` because a dismissal SwiftUI performs is not a grant, a
    /// denial, a completion or a Skip, and this must never write the flag a second time.
    func dismissed() {
        close()
    }

    /// Takes the flow off screen and puts it back at the start, so the next presentation —
    /// from Settings, or on an install whose flag was removed — never opens on the step the
    /// last one happened to end on.
    private func close() {
        isPresented = false
        step = .welcome
    }

    /// Re-opens the flow from Settings, at Welcome.
    ///
    /// The way back is deliberate, and it must leave the app exactly as onboarded as it
    /// found it: the completion flag is neither cleared nor rewritten, and the step index
    /// starts over so the return trip is the whole explanation rather than the screen the
    /// person happened to leave.
    func present() {
        step = .welcome
        isPresented = true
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
        // A launch that suppressed the flow (Demo Mode, or the explicit skip flag) must not
        // record a show it never made: a UI test would otherwise consume the first run of the
        // Mac it runs on.
        if !UITestLaunch.suppressesOnboarding(arguments: arguments) {
            model.presentOnFirstRun()
        }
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
