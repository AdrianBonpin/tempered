import Foundation

/// The three steps of the first-run flow, as data.
///
/// The flow is a small state machine, not a pile of view branches: the steps are an
/// enum with a stable raw value, and the view switches on a step it was handed. That is
/// what lets the whole flow — advance, back, skip — be unit-tested without a window, and
/// it is why a fourth step would be a decision rather than a new `if` in a body.
///
/// Nothing about a step is persisted. The flow appears at most once per install
/// (`OnboardingModel.presentOnFirstRun`) and never resumes across launches, so there is no
/// stored index to decode — which is also why there is no lenient `init(persisted:)` here
/// any more: a value nothing reads cannot go stale.
///
/// Three, not four: Tempered has one permission and one preference, so a "pick your
/// features" step would be theatre. Welcome explains the app, Input Monitoring offers
/// the permission the Keyboard Test needs, and Ready hands back to the connect screen
/// the flow is covering.
enum OnboardingStep: Int, CaseIterable, Identifiable, Sendable {
    /// What Tempered is, and the three promises that matter on a first run.
    case welcome = 0

    /// The one permission, with its live state and a way out of a recorded denial.
    case inputMonitoring = 1

    /// The two things the connect screen offers, and the end of the flow.
    case ready = 2

    var id: Int { rawValue }

    /// The step's title, which is also its heading for VoiceOver.
    var title: String {
        switch self {
        case .welcome: "Welcome to Tempered"
        case .inputMonitoring: "Input Monitoring"
        case .ready: "You're ready"
        }
    }

    /// One line under the title: the step explaining itself before its content does.
    var subtitle: String {
        switch self {
        case .welcome:
            "A native macOS client for ZMK Studio. Edit keymaps, combos and behaviours over Bluetooth or USB."
        case .inputMonitoring:
            "One permission, and it is only for the Keyboard Test."
        case .ready:
            "Connect a keyboard to start editing, or explore with Demo Mode. You can reopen this setup from Settings."
        }
    }

    /// The SF Symbol on the step's header tile, or `nil` for the step whose tile is the
    /// app's own icon (Welcome carries the icon and the name, as the design asks).
    var symbol: String? {
        switch self {
        case .welcome: nil
        case .inputMonitoring: "hand.raised"
        case .ready: "checkmark.seal"
        }
    }

    /// How the flow numbers itself, for the page dots and for VoiceOver's "Step N of 3".
    var number: Int { rawValue + 1 }

    /// How many steps the flow has, from the one list rather than a literal per surface.
    static var count: Int { allCases.count }
}
