import Foundation

/// What macOS says about this process's **Accessibility** access, in the three states the
/// surfaces have to tell apart.
///
/// Accessibility is a *user consent*, not an entitlement: Tempered has none
/// (`Signing/Tempered.entitlements` stays empty), and nothing in the app asks for it at
/// launch (ADR 0006, ADR 0007). It is the second consent the Keyboard Test needs, and it is
/// distinct from Input Monitoring:
///
/// | consent | what it lets Tempered do | what it powers |
/// | --- | --- | --- |
/// | Input Monitoring | *read* the keyboard's keystrokes | the canvas lighting up |
/// | Accessibility | *hold* keystrokes back from the focused app | capture, so the test types into nothing |
///
/// macOS exposes a trust bit rather than a tri-state answer (`AXIsProcessTrusted` is a
/// `Bool`), so the third state comes from what this process has already asked: an untrusted
/// app that has not asked yet can still ask, and one that has asked has nothing left but
/// System Settings, because macOS does not re-prompt. That distinction is passed in
/// explicitly rather than inferred, so the mapping is a decision with a test.
enum AccessibilityAccess: Equatable, Sendable {
    /// The consent is on: an event tap may be installed.
    case granted

    /// The consent is off after asking, and macOS will not ask again. System Settings does.
    case denied

    /// Nothing has been asked yet — the state in which the request is the thing that asks.
    case notDetermined

    /// The state from the trust bit and whether this process has asked.
    ///
    /// - Parameters:
    ///   - isTrusted: `AXIsProcessTrusted()` — macOS's whole answer.
    ///   - hasAsked: whether this process has already raised the Accessibility prompt.
    init(isTrusted: Bool, hasAsked: Bool) {
        if isTrusted {
            self = .granted
        } else if hasAsked {
            self = .denied
        } else {
            self = .notDetermined
        }
    }

    /// Whether an event tap can be installed.
    var allowsCapture: Bool { self == .granted }
}

/// What a surface shows about Accessibility, decided from a **pre-flight** check — the same
/// three states Input Monitoring has, with its own words.
///
/// The rule the spec and ADR 0007 fix: consent is requested only because a person opened a
/// surface that explains it, pre-flighted, with a path to System Settings — never at launch.
/// The sentences live here rather than in a view so a consent prompt is a state a unit test
/// can pin, and so the Keyboard Test and the first-run flow cannot call one state two things.
struct AccessibilityConsent: Equatable, Sendable {
    /// The three states a pre-flight answer can put a surface in.
    enum Stage: String, Equatable, Sendable {
        /// Already allowed: no prompt, no Settings trip.
        case granted

        /// Not yet asked: the request is shown, in context, right now.
        case requestable

        /// Refused: a request will not re-prompt, so the surface offers the pane.
        case denied

        /// What `AccessibilityAccess` means for a surface.
        init(_ access: AccessibilityAccess) {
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

    /// Whether the surface has to ask macOS first.
    var needsRequest: Bool { stage == .requestable }

    /// Whether the only route left is System Settings.
    var needsSettings: Bool { stage == .denied }

    /// Where the pane is. The URL form opens System Settings › Privacy & Security ›
    /// Accessibility directly, which is the "path to System Settings" the ticket asks for.
    static let settingsURLString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

    /// The pane's name in words, for the sentence and for VoiceOver.
    static let settingsPath = "System Settings › Privacy & Security › Accessibility"

    /// The card's headline.
    var headline: String {
        switch stage {
        case .granted: "Accessibility is allowed"
        case .requestable: "The Keyboard Test can hold keys back"
        case .denied: "Accessibility is off for Tempered"
        }
    }

    /// The paragraph under it — what is asked for, and what is *not* done with it.
    var detail: String {
        switch stage {
        case .granted:
            """
            Tempered may stop keystrokes before they reach the app behind the Keyboard Test window. Capture is \
            off until you start it, and it stops whenever the test is not open.
            """
        case .requestable:
            """
            macOS only lets an app hold a keystroke back with Accessibility. It is a different permission from \
            Input Monitoring: Input Monitoring lets the test watch the keyboard, and Accessibility lets it stop \
            those keys from typing into the app behind the window. Tempered asks now — when you open the test — \
            and never at launch.
            """
        case .denied:
            """
            macOS has this permission off for Tempered, and asking again will not re-prompt. Turn Tempered on \
            in \(Self.settingsPath), then start capture again.
            """
        }
    }

    /// The button's label, or `nil` when there is nothing left to do here.
    var actionLabel: String? {
        switch stage {
        case .granted: nil
        case .requestable: "Allow Accessibility"
        case .denied: "Open System Settings"
        }
    }

    /// The URL the action opens, or `nil` when the action is the request itself.
    var actionURLString: String? { stage == .denied ? Self.settingsURLString : nil }

    /// What VoiceOver reads for the consent card: the state, then the whole paragraph.
    var accessibilityValue: String {
        "\(headline). \(detail)"
    }

    // MARK: - The first-run flow's and Settings pane's words

    /// The status pill's text, in the three states the surface must tell apart.
    var statusLabel: String {
        switch stage {
        case .granted: "Granted"
        case .requestable: "Not yet asked"
        case .denied: "Not granted"
        }
    }

    /// The flow's action label: the request, or the only route a refusal leaves.
    var onboardingActionLabel: String? {
        switch stage {
        case .granted: nil
        case .requestable: "Grant"
        case .denied: "Open System Settings"
        }
    }

    /// What the permission powers, in one sentence — the card's "used by" line. It says
    /// **global** and **not only the tested keyboard**, because a person meets that fact
    /// here first.
    var powers: String {
        """
        Used by the Keyboard Test to capture keys: while capture is on, keystrokes are stopped before they \
        reach the app behind the window — for every keyboard on this Mac, not only the one being tested.
        """
    }

    /// What happens without it, in one sentence — the honest degradation.
    var withoutIt: String {
        """
        Everything else still works without it — editing, Profiles and Demo Mode — and the Keyboard Test \
        still lights every key you press. Without Accessibility the test cannot hold those keys back, so \
        they still type into the app behind the window.
        """
    }

    /// The relaunch note, once the grant lands. macOS can require a new process for a changed
    /// Accessibility decision to take effect, which is why the flow says so rather than letting
    /// a person wonder why capture still refuses.
    var relaunchNote: String? {
        stage == .granted
            ? "Accessibility can take effect for a new launch. If capture still reports it off, quit and reopen Tempered."
            : nil
    }

    /// The card's spoken value: the status pill first, then what the permission is for and
    /// what happens without it.
    var cardAccessibilityValue: String {
        "\(statusLabel). \(powers) \(withoutIt)"
    }
}

