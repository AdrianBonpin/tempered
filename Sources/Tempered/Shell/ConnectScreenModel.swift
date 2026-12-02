import Foundation

/// The connect screen's rows, in the order it renders them.
///
/// A value rather than a view's own line order, because the order *is* the
/// ticket: your keyboard first, Demo one click away underneath it, and a failed
/// link above both because it is the reason the person is looking at this screen
/// at all. `ConnectView` iterates `ConnectScreenLayout.sections` instead of
/// listing its subviews, so the two cannot disagree — and a unit test can assert
/// what no test can see without launching the app.
enum ConnectSection: String, CaseIterable, Sendable {
    /// The dropped or refused link of a **real** keyboard, with its Reconnect.
    /// Absent — an empty view — on a screen where nothing has failed.
    case linkFailure

    /// Bluetooth LE and USB serial: the keyboard the app exists for.
    case yourKeyboard

    /// The compact Demo Mode card (`DemoCard`).
    case demo
}

/// The order the connect screen renders its sections in.
enum ConnectScreenLayout {
    /// Top to bottom: the failure explanation (when there is one), the real
    /// transports, then Demo Mode.
    ///
    /// Demo used to come first, in a card tall enough to name all three personas;
    /// the app now leads with the hardware a person came to edit, and the demo is
    /// a single line and a button at the bottom.
    static func sections(hasLinkFailure: Bool) -> [ConnectSection] {
        hasLinkFailure ? [.linkFailure, .yourKeyboard, .demo] : [.yourKeyboard, .demo]
    }
}

/// What a start in flight is starting, as the connect screen has to say it.
///
/// The session already knows, and says it where it says everything else about a
/// start: `EditorSession.Phase.connecting` carries the `ConnectingDevice`, and
/// only a Demo Mode start carries `.demo`. This type is that fact in the connect
/// screen's vocabulary, so the Demo card can ask "is the **demo** starting?"
/// instead of "is anything starting?" — the owner's bug was the second question
/// being asked in the demo card's name, which made connecting a real keyboard
/// render "Starting Demo Mode…".
///
/// Two cases and no "unknown": a start names the device it is working on, so
/// there is nothing else a start could be.
enum SessionStart: Equatable, Sendable {
    /// Demo Mode's own start, against a Synthetic Device.
    case demo

    /// A real keyboard's start, over either transport. A keyboard is not a demo,
    /// whichever way it is reached.
    case keyboard

    /// The start the session is in, or `nil` when it is not starting one.
    ///
    /// One read of `phase`, and the only place the phase becomes this vocabulary:
    /// the Demo card, the transports' one-start-at-a-time rule and the scan button
    /// all ask this, so none of them can drift into a second reading of "busy".
    static func of(_ phase: EditorSession.Phase) -> SessionStart? {
        guard case .connecting(let device) = phase else { return nil }
        return device.isDemo ? .demo : .keyboard
    }
}

/// The compact Demo Mode card's state: one line of copy, one persona in a picker,
/// one button.
///
/// A value so the card's states are assertable without rendering it
/// (`ConnectScreenModelTests`), and so `ConnectView` cannot quietly reintroduce
/// the three-row persona list this ticket retired: the card is told which persona
/// is chosen and renders a picker over `DemoDeviceOption.all`, and nothing else on
/// the card names a persona.
struct DemoCard: Equatable, Sendable {
    /// The persona the picker is showing, by the id the picker tags its rows with,
    /// so the view's selection state is one `String` and the card cannot hold a
    /// persona the picker no longer offers.
    var selectionID: String = DemoDeviceOption.temper.id

    /// The persona `selectionID` names, and the one the button starts. An id the
    /// list no longer has falls back to the default persona rather than starting
    /// nothing: a picker always shows something, and the fallback is the Temper.
    var selection: DemoDeviceOption {
        options.first { $0.id == selectionID } ?? .temper
    }

    /// The start in flight, and what it is starting. `nil` is the card's resting
    /// state; a non-`nil` value makes both controls unusable, because the session
    /// runs one start at a time.
    var start: SessionStart?

    /// Whether **this card's own** start is in flight: the button says so, spins,
    /// and neither control is usable.
    ///
    /// Deliberately not "a session is starting": a keyboard's start is
    /// `start == .keyboard`, and it must not read as a demo start. That conflation
    /// is what made connecting to a real keyboard say "Starting Demo Mode…" while
    /// the keyboard connected perfectly well.
    var isStarting: Bool { start == .demo }

    /// Why a **Demo Mode** start failed, in the session's own words. `nil` when
    /// nothing failed — and when what failed was a real keyboard, which the banner
    /// at the top of the screen explains instead (`forSession`).
    var failure: String?

    /// The card's one line of copy.
    ///
    /// One sentence, and short enough to stay on one line at the screen's width,
    /// because what it has to say in the open is only that the session is
    /// synthetic and its banner is not dismissable. What each persona
    /// demonstrates stays reachable as the picker's tooltip
    /// (`DemoDeviceOption.detail`) rather than as three rows of text.
    static let copy = "A full editor session against a synthetic Temper, under a banner you cannot dismiss."

    /// The personas the picker offers, in the order it lists them — the screen's
    /// order, not a copy of it.
    var options: [DemoDeviceOption] { DemoDeviceOption.all }

    /// The one button's title, which is also the card's only progress statement.
    ///
    /// The keyboard case is why this is a `switch` and not a flag: while a real
    /// keyboard connects, the button says what is actually happening, so a disabled
    /// picker and button are explained instead of being greyed out under "Enter Demo
    /// Mode".
    var actionTitle: String {
        switch start {
        case .demo: "Starting Demo Mode…"
        case .keyboard: "Connecting to a keyboard…"
        case nil: "Enter Demo Mode"
        }
    }

    /// Whether the picker and the button can be used: one start at a time, the same
    /// rule the transports follow. A second start would abandon the first
    /// mid-handshake.
    var isEnabled: Bool { start == nil }

    /// The card a fresh connect screen shows: the Temper, nothing in flight, no
    /// failure to explain.
    static let `default` = DemoCard()

    /// The card a session's state produces.
    ///
    /// The split of responsibilities is the one the banner and the card have always
    /// had, stated in one place: a failure with a `reconnectTarget` is a real
    /// keyboard's link and belongs to `ConnectSection.linkFailure` at the top; a
    /// failure without one is a Demo start that never became a session, and the
    /// card that offered it explains it in place.
    static func forSession(
        selectionID: String,
        start: SessionStart?,
        failureMessage: String?,
        hasReconnectTarget: Bool
    ) -> DemoCard {
        DemoCard(
            selectionID: selectionID,
            start: start,
            failure: hasReconnectTarget ? nil : failureMessage
        )
    }

    // MARK: - The identifiers the UI suite finds the card by

    /// The identifiers `AppShellUITests` clicks and reads, pinned by a unit test so
    /// the view and the suite share one spelling (`TransportHelp` does the same for
    /// the transports' copy).
    static let eyebrowIdentifier = "connect.demo.eyebrow"
    static let copyIdentifier = "connect.demo.copy"
    static let pickerIdentifier = "connect.demo.persona"
    static let actionIdentifier = "connect.demo.start"
    static let errorIdentifier = "connect.demo.error"
}
