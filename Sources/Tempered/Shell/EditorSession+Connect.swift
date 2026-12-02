// MARK: - Connecting a keyboard

/// The two hardware links the connect screen can start, each one call into the
/// session's single connect sequence (`EditorSession.start`).
///
/// A file of its own because it is the connect screen's API: the one place the
/// shell names a transport. The transport-specific knowledge — what to say about a
/// cable, whether an encryption refusal is fatal, how many attempts a link gets —
/// lives in `SessionAttempt` and the two link-error types, and the handshake itself
/// is the session's (`EditorSession.start`), which is why both bodies below reduce
/// to one call and `EditorSession.swift` never has to know which cable it is
/// talking about.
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
