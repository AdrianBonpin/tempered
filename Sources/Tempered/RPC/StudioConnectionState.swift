/// The link's state, as the client's `Transport` reported it.
enum StudioConnectionState: Sendable, Equatable {
    /// The transport has not said `connected` yet. Requests are still allowed: a
    /// transport created by a completed handshake may never repeat it.
    case connecting

    /// The link is up.
    case connected

    /// The link is gone. Requests fail immediately with
    /// `StudioError.transportClosed`, and nothing in flight will be answered.
    case disconnected(TransportDisconnectReason)

    var isDisconnected: Bool {
        if case .disconnected = self { return true }
        return false
    }
}
