/// The keyboard a session's link reaches — or the one a Reconnect button would
/// reach.
///
/// Named per transport rather than flattened to a name, because everything a drop
/// needs to say depends on which cable to talk about: a BLE keyboard that left
/// range and a USB keyboard whose cable came out are different sentences, and
/// reconnecting one is a different call from reconnecting the other.
enum SessionLink: Equatable, Sendable {
    /// A keyboard over Bluetooth LE.
    case bluetooth(BLEKeyboard)

    /// A keyboard over USB CDC-ACM serial.
    case serial(SerialPort)

    /// What the link is to, for the "Connecting to …" and drop copy.
    var name: String {
        switch self {
        case .bluetooth(let keyboard): keyboard.name
        case .serial(let port): port.name
        }
    }
}

extension SessionLink {
    /// What a **dropped link** says, in the user's terms.
    ///
    /// This is the one place the drop copy is written, and it takes `nil` because a
    /// session that lost its link has nothing left to identify it by: `link` is
    /// cleared as the session ends, and Demo Mode never had one. Which sentence is
    /// shown is decided by **which link died**, because that is the difference a
    /// person needs: a radio that left range and a cable that came out need the same
    /// action and a different explanation. The transport is not consulted for it — a
    /// dropped link's own error can arrive on a second stream after the session has
    /// already ended, so the copy is written from the one fact that is certain
    /// (`link`), and the typed reason stays in `discovery.lastError` /
    /// `serialPorts.lastError`.
    ///
    /// - Parameters:
    ///   - link: The link that died, or `nil` for a session that had none.
    ///   - name: What to call the keyboard.
    ///   - encryptionRequired: Whether the radio's last failure was a link that could
    ///     not be encrypted, which is a pairing problem rather than a range one.
    static func reconnectionMessage(
        for link: SessionLink?,
        name: String,
        encryptionRequired: Bool
    ) -> String {
        switch link {
        case .bluetooth?:
            if encryptionRequired {
                """
                The link to \(name) ended because it could not be encrypted. Pair the keyboard again \
                in System Settings › Bluetooth, then reconnect.
                """
            } else {
                "The link to \(name) was lost. Reconnect to keep editing — \(reconnectPolicy)"
            }

        case .serial?:
            """
            The cable to \(name) was disconnected, or the port went away. Reconnect to keep \
            editing — \(reconnectPolicy)
            """

        case nil:
            "The link to \(name) was lost. Reconnect to keep editing — \(reconnectPolicy)"
        }
    }

    /// The half of the dropped-link copy that every link shares: what Tempered
    /// does **not** do, and why. One string rather than three, because it is a
    /// policy about not reconnecting behind the user's back, and three copies of a
    /// policy are three policies waiting to disagree. Each branch keeps the
    /// sentence that says *which* link died, and this is the sentence that says
    /// what happens next.
    private static let reconnectPolicy = """
        Tempered will not reconnect on its own, because an edit written to a keyboard \
        you think is disconnected is worse than a session that stops.
        """
}
