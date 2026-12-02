import Foundation

/// One attempt to reach a keyboard, as the connect screen asked for it.
///
/// The three ways a session can start — Demo Mode's Synthetic Device, a BLE
/// keyboard, a USB serial port — differ in exactly two things: what
/// `ConnectingDevice` names while the handshake runs, and how the link underneath
/// is opened and closed. Everything after that is one sequence
/// (`EditorSession.begin`), which is why this is a value type describing an
/// attempt rather than three copies of a connect method: the transport-specific
/// knowledge lives here, in one place, and the session's state machine never
/// branches on transport.
///
/// One attempt, no retry, for every case: a refusal is reported with what to do
/// about it (`BLEReconnectPolicy`, `SerialReconnectPolicy`), and trying again is
/// the user's click.
@MainActor
enum SessionAttempt {
    /// Demo Mode against a Synthetic Device.
    case demo(DemoDeviceOption)

    /// A keyboard the BLE section found.
    case bluetooth(BLEKeyboard)

    /// A port the serial section listed.
    case serial(SerialPort)

    /// What the "Connecting to …" copy names while the handshake runs.
    var connectingDevice: EditorSession.ConnectingDevice {
        switch self {
        case .demo(let option): .demo(option)
        case .bluetooth(let keyboard): .bluetooth(keyboard)
        case .serial(let port): .serial(port)
        }
    }

    /// The keyboard this attempt reaches, `nil` for a demo session. Its presence
    /// is what makes a failure offer a Reconnect.
    var link: SessionLink? {
        switch self {
        case .demo: nil
        case .bluetooth(let keyboard): .bluetooth(keyboard)
        case .serial(let port): .serial(port)
        }
    }

    /// The demo persona, `nil` for a hardware keyboard. Its presence is what makes
    /// the demo banner mandatory.
    var demo: DemoDeviceOption? {
        if case .demo(let option) = self { return option }
        return nil
    }

    /// A link once it is open: the transport to talk over, how to end it, and — for
    /// Demo Mode — the in-process session that owns it.
    struct Opened {
        /// The transport the client will speak over.
        let transport: any Transport

        /// How to end the link, for a transport that stays open when the client is
        /// dropped (a BLE peripheral is still connected until it is told not to
        /// be). A demo session's link is ended by dropping the synthetic session,
        /// and this closes that door twice rather than leaving one of them open.
        let close: @Sendable () -> Void

        /// The synthetic device session, when this is Demo Mode. Kept for the
        /// session's life: dropping it closes the link.
        let synthetic: SyntheticDeviceSession?

        /// Where this link's Battery Service instances are read, when the link has a
        /// channel for them.
        ///
        /// A Bluetooth link does — its `BLETransport` is the peripheral's delegate for
        /// the session's whole life, so reading battery is one more thing that delegate
        /// does, on the link that already exists. A USB serial link has no Battery
        /// Service at all, and a Synthetic Device must not pretend to have a battery, so
        /// both are `nil` and the Session section names the absence
        /// (`BatterySession`/`BatteryReport`).
        let battery: (any BatteryReadingSource)?
    }

    /// Opens the link this attempt names, through the discovery that owns the
    /// transport.
    ///
    /// The BLE link is opened by `discovery`, which is the only part of this that
    /// knows CoreBluetooth exists; the serial link by `serialPorts`, the only part
    /// that knows IOKit and the tty. There is no analogue of BLE's encryption
    /// requirement on a wire, but the port a user picked is the port that is
    /// opened: the protocol cannot recognise a keyboard from a CDC-ACM node, so
    /// nothing here second-guesses the choice.
    func open(
        discovery: BLEKeyboardDiscovery,
        serialPorts: SerialPortDiscovery
    ) async throws -> Opened {
        switch self {
        case .demo(let option):
            let synthetic = SyntheticDeviceSession(persona: option.persona)
            return Opened(
                transport: synthetic.clientTransport,
                close: { synthetic.disconnect() },
                synthetic: synthetic,
                battery: nil
            )

        case .bluetooth(let keyboard):
            let transport = try await discovery.connect(to: keyboard)
            let live = transport
            return Opened(
                transport: transport,
                close: { (live as? BLETransport)?.close() },
                synthetic: nil,
                // The same cast the teardown above makes, and for the same shape of
                // reason: what a link can do besides carry Frames is a capability of
                // the link, and only a BLE link has a battery channel. A transport that
                // is not a `BLETransport` simply has none, which reads as the honest
                // absence rather than as a failed read.
                battery: transport as? any BatteryReadingSource
            )

        case .serial(let port):
            let transport = try await serialPorts.connect(to: port)
            let live = transport
            return Opened(
                transport: transport,
                close: { (live as? SerialTransport)?.close() },
                synthetic: nil,
                battery: nil
            )
        }
    }
}
