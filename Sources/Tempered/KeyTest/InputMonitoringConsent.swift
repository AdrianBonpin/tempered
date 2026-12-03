import Foundation

/// What macOS says about this process's **Input Monitoring** access, in the three
/// states the surface has to tell apart.
///
/// Input Monitoring (`kTCCServiceListenEvent`) is a *user consent*, not an
/// entitlement: Tempered has no entitlement for it, and nothing in the app requests
/// input permission at launch (AGENTS.md, ADR 0004). The three states map onto the
/// three things a surface can do, which is why they are separate cases rather than a
/// bool:
///
/// | state | what it means | what the surface offers |
/// | --- | --- | --- |
/// | `.notDetermined` | nobody has asked, or the answer was reset | the request itself, in context |
/// | `.granted` | the consent is on | the test |
/// | `.denied` | the person (or an earlier decline) said no | a path to System Settings |
///
/// The numbers are IOKit's `IOHIDAccessType` (`kIOHIDAccessTypeGranted = 0`,
/// `denied = 1`, `unknown = 2`). They are written here, in the pure layer, so the
/// mapping is a decision with a test rather than a constant buried in the driver —
/// and so this file imports no IOKit, which is what lets every consent decision be
/// proven without a keyboard.
enum InputMonitoringAccess: Equatable, Sendable {
    /// The consent is on: HID observations will be delivered.
    case granted

    /// The consent is off. Asking again does not re-prompt; System Settings does.
    case denied

    /// Nobody has answered yet — the state in which a request is what asks.
    case notDetermined

    /// The state from IOKit's `IOHIDAccessType` raw value.
    init(accessType: Int) {
        switch accessType {
        case 0: self = .granted
        case 1: self = .denied
        default: self = .notDetermined
        }
    }

    /// Whether the observer can deliver input at all.
    var allowsObservation: Bool { self == .granted }
}

/// What the surface shows about Input Monitoring, decided from a **pre-flight** check.
///
/// The rule the spec and ADR 0004 fix: consent is requested *only when the test opens*,
/// pre-flighted, with a path to System Settings — never at launch. So the plan is built
/// from an answer that never prompts (`IOHIDCheckAccess`), and it says which of three
/// things happens next:
///
/// - `.granted` — nothing to ask; the test starts.
/// - `.requestable` — the request is the prompt, and it is made now, because the person
///   just asked for the test and consent in context is consent they can understand.
/// - `.denied` — a request would not re-prompt on modern macOS, so the path is System
///   Settings' Input Monitoring pane, named exactly, with the sentence that says what
///   changed since.
///
/// Every sentence lives here rather than in the view, for the reason the rest of the app
/// gives: a consent prompt is a state a unit test can pin.
struct InputMonitoringConsent: Equatable, Sendable {
    /// The three states a pre-flight answer can put the surface in.
    enum Stage: String, Equatable, Sendable {
        /// Already allowed: no prompt, no Settings trip.
        case granted

        /// Not yet decided: the request is shown, in context, right now.
        case requestable

        /// Refused: a request will not re-prompt, so the surface offers the pane.
        case denied

        /// What `InputMonitoringAccess` means for the surface.
        init(_ access: InputMonitoringAccess) {
            switch access {
            case .granted: self = .granted
            case .denied: self = .denied
            case .notDetermined: self = .requestable
            }
        }
    }

    let stage: Stage

    /// Whether the consent is on — the card's tint, and the only state with nothing to ask.
    var isGranted: Bool { stage == .granted }

    /// Whether opening the test has to ask macOS first.
    var needsRequest: Bool { stage == .requestable }

    /// Whether the only route left is System Settings.
    var needsSettings: Bool { stage == .denied }

    /// Where the pane is. The URL form opens System Settings › Privacy & Security ›
    /// Input Monitoring directly, which is the "path to System Settings" the ticket
    /// asks for — a name the person has to hunt for in twelve panes is not a path.
    static let settingsURLString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"

    /// The pane's name in words, for the sentence and for VoiceOver.
    static let settingsPath = "System Settings › Privacy & Security › Input Monitoring"

    /// The card's headline.
    var headline: String {
        switch stage {
        case .granted: "Input Monitoring is allowed"
        case .requestable: "The Keyboard Test needs Input Monitoring"
        case .denied: "Input Monitoring is off for Tempered"
        }
    }

    /// The paragraph under it — what is asked for, and what is *not* done with it.
    var detail: String {
        switch stage {
        case .granted:
            "macOS delivers the keystrokes of the keyboard being tested to Tempered. They are matched against your keymap on this Mac and nothing is recorded or sent anywhere."
        case .requestable:
            """
            macOS only lets an app watch keystrokes with your permission, so Tempered asks now — \
            when you open the test — and never at launch. Nothing is recorded or sent: the test \
            reads which keys are down and lights up the keycap bound to them.
            """
        case .denied:
            """
            macOS has this permission off for Tempered, and asking again will not re-prompt. Turn \
            Tempered on in \(Self.settingsPath), then come back and open the test again.
            """
        }
    }

    /// The button's label, or `nil` when there is nothing left to do here.
    var actionLabel: String? {
        switch stage {
        case .granted: nil
        case .requestable: "Allow Input Monitoring"
        case .denied: "Open System Settings"
        }
    }

    /// The URL the action opens, or `nil` when the action is the request itself.
    var actionURLString: String? { stage == .denied ? Self.settingsURLString : nil }

    /// What VoiceOver reads for the consent card: the state, then the whole paragraph.
    var accessibilityValue: String {
        "\(headline). \(detail)"
    }

    // MARK: - The first-run flow's words

    /// The status pill's text, in the three states the surface must tell apart.
    ///
    /// It is deliberately shorter than `headline`: the pill sits on a card whose label
    /// already says what the permission is, so the pill is the *answer* rather than the
    /// question. Both live here so the first-run flow and the Keyboard Test cannot call
    /// one state two things.
    var statusLabel: String {
        switch stage {
        case .granted: "Granted"
        case .requestable: "Not yet asked"
        case .denied: "Not granted"
        }
    }

    /// The first-run flow's action label, or `nil` when the card has nothing left to do.
    ///
    /// The action is the same one `actionLabel` names — the request, or the only route a
    /// refusal leaves — and the difference is only its length on a compact card. It is
    /// here rather than in the flow's view so both routes to one grant read their wording
    /// from this file (ADR 0006).
    var onboardingActionLabel: String? {
        switch stage {
        case .granted: nil
        case .requestable: "Grant"
        case .denied: "Open System Settings"
        }
    }

    /// What the permission powers, in one sentence. This is the card's "used by" line.
    var powers: String {
        "Used by the Keyboard Test: macOS delivers the keystrokes of the keyboard you are testing, and the matching keycap lights up."
    }

    /// What happens without it, in one sentence — the honest degradation the rest of the
    /// app already promises.
    var withoutIt: String {
        "Everything else still works without it — editing, Profiles and Demo Mode. The Keyboard Test says the permission is off instead of watching nothing."
    }

    /// The relaunch note, once the grant lands.
    ///
    /// macOS can require a new process for a changed Input Monitoring decision to take
    /// effect, and the mid-flow relaunch is exactly why the flow's step index is
    /// persisted. Saying it on the card is cheaper than letting a person wonder why the
    /// Keyboard Test still reports the old answer.
    var relaunchNote: String? {
        stage == .granted
            ? "Input Monitoring takes effect for a new launch. Quit and reopen Tempered before you open the Keyboard Test."
            : nil
    }

    /// The card's spoken value: the status pill first, then what the permission is for
    /// and what happens without it. One string, so the card is one stop for VoiceOver and
    /// the status cannot be read apart from the sentence that explains it.
    var cardAccessibilityValue: String {
        "\(statusLabel). \(powers) \(withoutIt)"
    }
}
