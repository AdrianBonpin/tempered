import Foundation

/// The Keyboard Test's **capture mode**, in the states the surface has to tell apart.
///
/// Capture is the optional half of the test: while it is on, an event tap in front of the
/// focused app stops keystrokes from reaching that app, so testing a key no longer types
/// into whatever is behind the window. It is scoped **in time** (the open test) because
/// macOS reports no per-device attribution for an event tap, so it cannot be scoped by
/// input device: while on, it holds back every keyboard on the Mac. The surface says that
/// plainly instead of implying otherwise (ADR 0007).
///
/// Five states are genuinely different, and each changes what the surface offers:
///
/// | state | what happened | what the surface offers |
/// | --- | --- | --- |
/// | `.unavailable` | the test is not watching a keyboard | nothing: capture is only for an open test |
/// | `.needsConsent` | Accessibility has not been asked for | the request, in context |
/// | `.ready` | the trust is there, capture is off | Start capture |
/// | `.capturing` | the tap is installed | Stop capture, and the escape chord |
/// | `.refused` | asking was refused | the System Settings path |
/// | `.failed` | macOS would not install the tap, or disabled it | why, and a retry |
///
/// Nothing here imports CoreGraphics or ApplicationServices: the machine is driven by events
/// a unit test can send, and the tap is behind `KeyboardEventTapDriving`
/// (`scripts/lint.sh` keeps that true).
enum KeyTestCaptureMode: Equatable, Sendable {
    /// Capture is not offered: the test is not watching a keyboard (yet), so there is nothing
    /// for it to capture *for*.
    case unavailable(reason: String)

    /// The tap needs Accessibility, and asking is what the surface offers.
    case needsConsent

    /// The trust is there and capture is off — the state a person turns it on from.
    case ready

    /// The tap is installed and swallowing keystrokes.
    case capturing

    /// The consent is off after a request: System Settings is the only route left.
    case refused(reason: String)

    /// macOS would not install the tap, or disabled it after installing it.
    case failed(reason: String)

    /// Whether keystrokes are being held back right now.
    var isCapturing: Bool { self == .capturing }
}

/// One thing that can happen to capture, as a value the pure machine folds.
///
/// The event names are the escape list made concrete: `stopRequested` is the visible Stop
/// button, `windowResigned` is focus loss, `observationEnded` is the test closing or the
/// session ending, `tapDisabledBySystem` is macOS's own timeout/user-input disable, and
/// `permissionRevoked` is Accessibility being turned off while capture runs. The always-passed
/// chord arrives as `stopRequested`, because the tap reports it *after* letting the event through.
enum KeyTestCaptureEvent: Equatable, Sendable {
    /// The silent pre-flight, or a later re-read, answered.
    case consentChecked(AccessibilityAccess)

    /// The request was raised. The answer still arrives as `.consentChecked`.
    case consentRequested

    /// The observer is now watching a keyboard: capture becomes offerable.
    case observationStarted

    /// The observation stopped (seized, failed, the test closed, the session ended).
    case observationEnded

    /// The person pressed the surface's start control. `windowIsFrontmost` is the guard the
    /// machine cannot observe for itself.
    case enableRequested(windowIsFrontmost: Bool)

    /// The tap was installed.
    case installSucceeded

    /// The tap could not be installed, in macOS's own words.
    case installFailed(reason: String)

    /// A person pressed Stop, or the always-passed chord released capture.
    case stopRequested

    /// The window lost focus. Keys must never be swallowed while another app is frontmost.
    case windowResigned

    /// macOS disabled the tap (`kCGEventTapDisabledByTimeout` / `ByUserInput`).
    case tapDisabledBySystem(reason: String)

    /// Accessibility was turned off while capture was on.
    case permissionRevoked
}

/// The pure capture state machine.
///
/// It is a `struct` on purpose, like `KeyTestState`: every transition is a `mutating func` a
/// test can call without a run loop, an event tap, or TCC, and the surface's words are a pure
/// function of it. The model owns the tap and the platform call; this value only decides what
/// they should do.
///
/// ## The two invariants it enforces
///
/// 1. **Nothing is installed while the window is not frontmost.** `enableRequested` carries
///    the frontmost answer and refuses to move to installing without it; `windowResigned`
///    always leaves the capturing state.
/// 2. **Every escape wins.** Any response that is not `installSucceeded` from a request to
///    stop — and every one of the five escape events — ends `capturing`. There is no event
///    that keeps capture on *and* ignores an escape.
struct KeyTestCaptureMachine: Equatable, Sendable {
    /// The state the surface draws.
    private(set) var mode: KeyTestCaptureMode = .unavailable(reason: KeyTestCaptureReason.notWatching)

    /// macOS's last Accessibility answer.
    private(set) var access: AccessibilityAccess = .notDetermined

    /// Whether the pre-flight has answered. Before it does, the surface says it is checking
    /// rather than offering a request that may be unnecessary.
    private(set) var hasCheckedAccess = false

    /// Whether this surface has asked. Kept so the copy can say "asked — waiting for macOS"
    /// instead of claiming the person refused before they had a chance to answer.
    private(set) var hasRequestedAccess = false

    /// Whether a tap install is in flight above this machine.
    private(set) var isInstalling = false

    /// Whether the window was frontmost when capture was last asked for.
    private(set) var isWindowFrontmost = false

    /// Whether the observer is watching a keyboard. Capture outside an observation is not
    /// offered, because there is nothing to capture for.
    private(set) var isObserving = false

    /// Whether the model should install the tap now. Set by `enableRequested` and cleared by
    /// the install's answer; the model reads it once per transition.
    var shouldInstallTap: Bool { isInstalling }

    /// Applies one event.
    mutating func apply(_ event: KeyTestCaptureEvent) {
        switch event {
        case .consentChecked(let access):
            applyConsent(access)

        case .consentRequested:
            hasRequestedAccess = true

        case .observationStarted:
            isObserving = true
            isInstalling = false
            guard !mode.isCapturing else { return }
            mode = modeForAccess()

        case .observationEnded:
            isObserving = false
            isInstalling = false
            isWindowFrontmost = false
            mode = .unavailable(reason: KeyTestCaptureReason.notWatching)

        case .enableRequested(let windowIsFrontmost):
            isWindowFrontmost = windowIsFrontmost
            requestInstall()

        case .installSucceeded:
            guard isInstalling else { return }
            isInstalling = false
            mode = .capturing

        case .installFailed(let reason):
            guard isInstalling else { return }
            isInstalling = false
            mode = .failed(reason: reason)

        case .stopRequested, .windowResigned:
            // `windowResigned` also records the focus loss, so a start pressed while the
            // window is not frontmost cannot install.
            if case .windowResigned = event { isWindowFrontmost = false }
            isInstalling = false
            guard isObserving else {
                mode = .unavailable(reason: KeyTestCaptureReason.notWatching)
                return
            }
            mode = modeForAccess()

        case .tapDisabledBySystem(let reason):
            isInstalling = false
            mode = .failed(reason: reason)

        case .permissionRevoked:
            access = .denied
            isInstalling = false
            mode = .refused(reason: KeyTestCaptureReason.revoked)
        }
    }

    // MARK: - The two transitions with guards

    private mutating func applyConsent(_ access: AccessibilityAccess) {
        self.access = access
        hasCheckedAccess = true
        guard isObserving, !mode.isCapturing else {
            // A capture that is already running keeps running while the answer is still
            // "granted"; a revocation arrives as `.permissionRevoked`, not as a check.
            if isObserving && mode.isCapturing && !access.allowsCapture {
                isInstalling = false
                mode = .refused(reason: KeyTestCaptureReason.revoked)
            }
            return
        }
        isInstalling = false
        mode = modeForAccess()
    }

    private mutating func requestInstall() {
        guard isObserving, isWindowFrontmost, !isInstalling else { return }
        guard access.allowsCapture else {
            mode = modeForAccess()
            return
        }
        switch mode {
        case .ready, .failed:
            // A failed install may be retried: the platform's reason is shown, and the
            // person may have fixed it (a stalled prompt, a TCC change).
            isInstalling = true

        case .unavailable, .needsConsent, .refused, .capturing:
            // Asking from any other state is not a way in: consent has to be granted first,
            // and a second start while capturing is not a second tap.
            break
        }
    }

    /// What the surface should say for the current trust, in the context of an observation.
    private func modeForAccess() -> KeyTestCaptureMode {
        guard isObserving else { return .unavailable(reason: KeyTestCaptureReason.notWatching) }
        switch access {
        case .granted: return .ready
        case .notDetermined: return .needsConsent
        case .denied: return .refused(reason: KeyTestCaptureReason.denied)
        }
    }
}

/// The fixed sentences the machine uses for reasons it decides itself. The surface's copy
/// turns each into a paragraph; keeping the reasons here means two states cannot disagree
/// about *why* capture is off.
enum KeyTestCaptureReason {
    /// No observation, so capture has nothing to capture for.
    static let notWatching = "The test is not watching a keyboard."

    /// Accessibility was never granted.
    static let denied = "Accessibility is off for Tempered."

    /// Accessibility was turned off while capture was running.
    static let revoked = "Accessibility was turned off while capture was on."
}

/// The always-passed chord, named once for the surface and for the tap.
///
/// macOS has no chord the system guarantees to an app, so Tempered fixes one and honours it
/// itself: the tap lets ⌃⌥⌘⎋ through, reports it, and the machine stops capture. It is stated
/// on the surface, because a person must be able to release capture without typing.
enum KeyTestCaptureChord {
    /// Control-Option-Command-Escape.
    static let display = "⌃⌥⌘⎋"

    /// The chord in words, for VoiceOver — the glyphs alone do not say which keys.
    static let spoken = "Control-Option-Command-Escape"
}

/// What capture is doing and offers, built from the machine.
///
/// Two facts are stated together and never conflated: **which keyboard is being tested**, and
/// that capture is **global while it is on** — every keyboard on this Mac, not only that one.
/// The copy is here rather than in the view so a unit test reads exactly what a person will.
///
/// Each state carries three lengths of the same answer, because the surface shows all three:
///
/// - `statusLabel` is the header's pill — two or three words (`Capture off`, `Capturing`);
/// - `headline` and `detail` are the state in a sentence, in **About this test**;
/// - `scope` is the limit that is true in every state, and never dropped: what capture does to
///   every keyboard on this Mac, and the escapes that need no click.
struct KeyTestCaptureSurface: Equatable, Sendable {
    /// What the state is, for a test and for the surface's accessibility identifier.
    let mode: KeyTestCaptureMode

    /// The header's pill: the state in two or three words.
    let statusLabel: String

    /// The state's headline sentence, for **About this test**.
    let headline: String

    /// The state's own paragraph, under the headline.
    let detail: String

    /// The one limit that holds in every state, naming the keyboard being tested: capture is
    /// global while it is on, and `⌃⌥⌘⎋` is never swallowed.
    let scope: String

    /// The one action this state offers, when it offers one.
    let action: KeyTestCaptureAction?

    /// Whether the tap is swallowing keys right now, for the surface's pill and value.
    let isCapturing: Bool

    /// Whether this is a consent state at all — the pill is then the thing to notice, not a
    /// neutral "off".
    var needsConsent: Bool {
        if case .needsConsent = mode { return true }
        return false
    }

    /// The surface for a machine, with the keyboard being tested named in the scope sentence.
    static func make(machine: KeyTestCaptureMachine, deviceName: String?) -> KeyTestCaptureSurface {
        let tested = deviceName ?? "this keyboard"
        let scope = """
        Capture, while it is on, holds keystrokes back from every app on this Mac — for every keyboard, not \
        only \(tested), because macOS reports no per-keyboard attribution for an event tap. \
        \(KeyTestCaptureChord.display) is never swallowed, and capture stops when you leave this window.
        """

        switch machine.mode {
        case .unavailable(let reason):
            return KeyTestCaptureSurface(
                mode: machine.mode,
                statusLabel: "Capture off",
                headline: "Capture is unavailable",
                detail: """
                \(reason) Capture holds keystrokes back from the app behind this window, so it is only offered \
                while the test is watching a keyboard. Keys still reach that app until it is.
                """,
                scope: scope,
                action: nil,
                isCapturing: false
            )

        case .needsConsent:
            guard machine.hasCheckedAccess else {
                return KeyTestCaptureSurface(
                    mode: machine.mode,
                    statusLabel: "Checking Accessibility",
                    headline: "Checking Accessibility",
                    detail: "Tempered is asking macOS whether it may hold keys back. Nothing is captured until you allow it.",
                    scope: scope,
                    action: nil,
                    isCapturing: false
                )
            }
            let consent = AccessibilityConsent(stage: .requestable)
            let asked = machine.hasRequestedAccess
            return KeyTestCaptureSurface(
                mode: machine.mode,
                statusLabel: asked ? "Waiting for macOS" : "Needs Accessibility",
                headline: asked ? "Waiting for macOS" : "Keys still reach the app behind this window",
                detail: asked
                    ? "Answer the Accessibility prompt macOS showed. Capture can start once Tempered is allowed. Keys still reach the app behind this window until then."
                    : consent.detail,
                scope: scope,
                action: asked ? .openAccessibilitySettings : .requestAccessibility,
                isCapturing: false
            )

        case .ready where machine.isInstalling:
            return KeyTestCaptureSurface(
                mode: machine.mode,
                statusLabel: "Starting capture",
                headline: "Starting capture",
                detail: "macOS is installing the event tap that holds keys back. Nothing is swallowed until it is in place.",
                scope: scope,
                action: nil,
                isCapturing: false
            )

        case .ready:
            return KeyTestCaptureSurface(
                mode: machine.mode,
                statusLabel: "Capture off",
                headline: "Capture is off",
                detail: "Keys still type into the app behind this window. Capture stops them before they get there.",
                scope: scope,
                action: .startCapture,
                isCapturing: false
            )

        case .capturing:
            return KeyTestCaptureSurface(
                mode: machine.mode,
                statusLabel: "Capturing",
                headline: "Capturing keys — every keyboard on this Mac",
                detail: """
                Tempered is testing \(tested). The canvas above still lights every press, because the observer \
                reads upstream of the tap. Stop capture, or switch to another app, and keys reach it again.
                """,
                scope: scope,
                action: .stopCapture,
                isCapturing: true
            )

        case .refused(let reason):
            return KeyTestCaptureSurface(
                mode: machine.mode,
                statusLabel: "Accessibility off",
                headline: AccessibilityConsent(stage: .denied).headline,
                detail: """
                \(reason) Asking macOS again will not re-prompt, so turn Tempered on in \
                \(AccessibilityConsent.settingsPath), then start capture again. Keys still reach the app behind \
                this window until then.
                """,
                scope: scope,
                action: .openAccessibilitySettings,
                isCapturing: false
            )

        case .failed(let reason):
            return KeyTestCaptureSurface(
                mode: machine.mode,
                statusLabel: "Capture failed",
                headline: "Capture could not start",
                detail: """
                macOS did not install the event tap: \(reason) Keys still reach the app behind this window. If \
                Accessibility is on for Tempered, try again; otherwise open System Settings and allow it.
                """,
                scope: scope,
                action: .startCapture,
                isCapturing: false
            )
        }
    }

    /// The state and its excuse as one spoken value.
    var accessibilityValue: String { "\(headline). \(detail)" }
}

/// The one thing the capture bar offers, when it offers anything.
enum KeyTestCaptureAction: Equatable, Sendable {
    /// Ask macOS for Accessibility. Only offered where the consent is in context.
    case requestAccessibility

    /// Open System Settings' Accessibility pane.
    case openAccessibilitySettings

    /// Install the tap and begin holding keys back.
    case startCapture

    /// Stop holding keys back. The escape that needs no typing.
    case stopCapture

    /// The button's label — the action, so VoiceOver reads what a click will do.
    var label: String {
        switch self {
        case .requestAccessibility: "Allow Accessibility"
        case .openAccessibilitySettings: "Open System Settings"
        case .startCapture: "Start capture"
        case .stopCapture: "Stop capture"
        }
    }
}
