import Foundation

/// What a permission card needs from either consent, so the first-run flow and the Settings
/// pane draw Input Monitoring and Accessibility with one card rather than two that drift.
///
/// Both conformances are below; the sentences stay in the two consent types, where each has a
/// test.
protocol PermissionConsentCopy: Sendable {
    /// Whether the consent is on. The card's tint follows this.
    var isGranted: Bool { get }
    /// The status pill.
    var statusLabel: String { get }
    /// The permission's name, for the card's label.
    var cardTitle: String { get }
    /// What the permission powers.
    var powers: String { get }
    /// What happens without it.
    var withoutIt: String { get }
    /// The flow's one action, or `nil` when granted.
    var onboardingActionLabel: String? { get }
    /// Whether that action is the System Settings path rather than the request.
    var needsSettings: Bool { get }
    /// The relaunch note after a grant.
    var relaunchNote: String? { get }
    /// The whole card as one spoken value.
    var cardAccessibilityValue: String { get }
}

/// Both consents' conformances. The sentences and the three-state mapping stay in
/// `InputMonitoringConsent` and `AccessibilityConsent`; this file only says that the two values
/// have the same *shape*, so the first-run flow and the Settings pane can render either one
/// without a copy of the card per permission. A second card implementation is how the two
/// routes to one permission start disagreeing (ADR 0006), and it is the same defect one
/// permission later.
extension InputMonitoringConsent: PermissionConsentCopy {
    /// The permission's name, as the card's label and the step's subject.
    var cardTitle: String { "Input Monitoring" }
}

extension AccessibilityConsent: PermissionConsentCopy {
    /// The permission's name, as the card's label and the step's subject.
    var cardTitle: String { "Accessibility" }
}
