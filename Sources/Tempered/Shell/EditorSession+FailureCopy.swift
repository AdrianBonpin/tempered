// MARK: - Failure copy

/// A failed start, in the user's terms.
///
/// A file of its own because the words are a different reason to change from the
/// state machine that shows them: `StudioError+Copy.swift` owns what the app says
/// about a protocol refusal, the two transports' link errors own what they say about
/// a cable or a radio, and this is the one place that decides which of them is being
/// looked at.
extension EditorSession {
    /// A failed start, in the user's terms. The typed error stays the source of
    /// truth; `StudioError.userFacing(.sessionStart)` chooses the sentence, and the
    /// two transport failures choose their own (`BLELinkError.userFacing`,
    /// `SerialLinkError.userFacing`), because a link that failed before a session
    /// existed is not a Studio error at all.
    nonisolated static func describe(_ error: any Error) -> String {
        if let ble = error as? BLELinkError {
            return ble.userFacing
        }
        if let serial = error as? SerialLinkError {
            return serial.userFacing
        }
        guard let error = error as? StudioError else {
            return "The session could not start. Try again."
        }
        return error.userFacing(.sessionStart)
    }
}

extension BLELinkError {
    /// The keyboard a failure names, when it names one — for copy that has no
    /// other way to know which keyboard it is talking about.
    var keyboardName: String? {
        switch self {
        case .radioUnavailable, .characteristicMissing: nil
        case .keyboardUnreachable(let name): name
        case .encryptionRequired(let name): name
        case .linkLost(let name): name
        case .writeRefused(let name, _): name
        case .connectFailed(let name, _): name
        }
    }
}
