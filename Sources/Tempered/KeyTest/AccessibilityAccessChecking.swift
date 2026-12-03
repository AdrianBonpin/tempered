import Foundation

/// The Accessibility consent, as a seam the Keyboard Test and the first-run flow can be
/// tested through.
///
/// The two calls macOS owns — the silent pre-flight and the request that may raise the
/// prompt — are behind this protocol, so `KeyboardTestModel` and `OnboardingModel` decide
/// *when* to ask without touching ApplicationServices. The app's conformance is
/// `SystemAccessibilityAccess`, which forwards to the one service that makes the platform
/// calls (`AccessibilityAccessService`); a test substitutes a fake that answers the same way.
///
/// The three states and every sentence stay in `AccessibilityAccess` /
/// `AccessibilityConsent`: this type only reports and asks, it decides nothing.
protocol AccessibilityAccessChecking: Sendable {
    /// What macOS says right now, without prompting.
    func currentAccess() -> AccessibilityAccess

    /// Asks macOS for Accessibility, showing the system prompt if it still will, and
    /// returns the answer it gave.
    @discardableResult
    func requestAccess() -> AccessibilityAccess
}

/// The app's conformance: ApplicationServices through the one shared service.
///
/// It remembers, for this process only, whether the prompt has been raised. `AXIsProcessTrusted`
/// is a bare trust bit, so without that memory an untrusted app could not tell "not yet
/// asked" from "asked and refused" — and the surface would either offer a prompt macOS will
/// not show, or send a person to System Settings before they had ever been asked. Nothing is
/// persisted: a new launch is a fresh chance to ask, which is the truth about a consent TCC
/// does not expose.
final class SystemAccessibilityAccess: AccessibilityAccessChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var hasAsked = false

    func currentAccess() -> AccessibilityAccess {
        lock.lock()
        let asked = hasAsked
        lock.unlock()
        return AccessibilityAccess(isTrusted: AccessibilityAccessService.isTrusted(), hasAsked: asked)
    }

    @discardableResult
    func requestAccess() -> AccessibilityAccess {
        lock.lock()
        hasAsked = true
        lock.unlock()
        let trusted = AccessibilityAccessService.request()
        return AccessibilityAccess(isTrusted: trusted, hasAsked: true)
    }
}
