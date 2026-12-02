// MARK: - Connecting a keyboard

/// The two hardware links the connect screen can start, each one call into the
/// session's single connect sequence (`EditorSession.start`).
///
/// A file of its own because these are the methods that change for a transport
/// reason: what to say about a cable, whether an encryption refusal is fatal, how
/// many attempts a link gets. Everything else about them — the handshake, the
/// capabilities, the phase, the failure copy's shape — is the session's, and moving
/// the transport-specific part here (`SessionAttempt`) is what keeps
/// `EditorSession.swift` from having to know which cable it is talking about.
extension EditorSession {
    /// Connects to a keyboard the BLE section found, then runs the same handshake
    /// a demo session does.
    ///
    /// One attempt, no retry: a refusal is reported with what to do about it
    /// (`BLEReconnectPolicy`), and trying again is the user's click.
    func connectBLE(_ keyboard: BLEKeyboard) async {
        await start(.bluetooth(keyboard))
    }

    /// Connects to a port the serial section listed, then runs the same handshake
    /// a demo session and a BLE keyboard do.
    ///
    /// One attempt, no retry: an unplugged cable or a port another program holds
    /// is reported with what to do about it (`SerialReconnectPolicy`), and trying
    /// again is the user's click.
    func connectSerial(_ port: SerialPort) async {
        await start(.serial(port))
    }
}
