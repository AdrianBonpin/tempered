import Foundation

/// The Input Monitoring consent, as a seam the first-run flow can be tested through.
///
/// The flow needs two things from macOS — the current answer (without prompting) and,
/// when the person asks for it, the request itself. Putting them behind this protocol
/// keeps `OnboardingModel` free of IOKit, so every step and every button mapping is a
/// unit test with a fake, while the app's conformance is the same platform call the
/// Keyboard Test uses (`InputMonitoringAccessService`), not a second copy.
///
/// The three states, the sentences and the action labels stay in
/// `InputMonitoringAccess` / `InputMonitoringConsent`: this type only reports and asks,
/// it decides nothing.
protocol InputMonitoringAccessChecking: Sendable {
    /// What macOS says right now. Must not prompt.
    func currentAccess() -> InputMonitoringAccess

    /// Asks macOS for the consent, and returns the answer it gave.
    @discardableResult
    func requestAccess() -> InputMonitoringAccess
}

/// The app's conformance: IOKit through the one shared service.
struct SystemInputMonitoringAccess: InputMonitoringAccessChecking {
    func currentAccess() -> InputMonitoringAccess {
        InputMonitoringAccessService.current()
    }

    @discardableResult
    func requestAccess() -> InputMonitoringAccess {
        InputMonitoringAccessService.request()
    }
}
