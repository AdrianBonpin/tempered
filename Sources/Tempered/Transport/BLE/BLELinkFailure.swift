import Foundation

/// What the radio itself is doing, in terms a session can act on.
///
/// CoreBluetooth reports this as `CBManagerState`; the transport layer converts at
/// its edge so that the connect screen's copy and the tests live in a type that
/// does not need a radio to exist.
enum BLEAvailability: Equatable, Sendable {
    /// The radio has not said yet. Treated as "not ready": nothing is scanned
    /// until it does.
    case unknown

    /// The radio is on and a scan can run.
    case ready

    /// Bluetooth is off, or the Mac is in a state where scanning cannot work.
    case poweredOff

    /// This app is not allowed to use Bluetooth — the user refused the prompt, or
    /// a policy denied it.
    case unauthorized

    /// This Mac has no Bluetooth LE radio CoreBluetooth can use.
    case unsupported

    /// The radio is restarting. Not an error: it resolves on its own.
    case resetting

    /// Whether a scan may be started right now.
    var canScan: Bool { self == .ready }

    /// One line for the connect screen, or `nil` when there is nothing wrong.
    var issue: String? {
        switch self {
        case .ready:
            nil
        case .unknown:
            "Waiting for Bluetooth to report its state."
        case .poweredOff:
            "Bluetooth is off. Turn it on in Control Centre, then scan again."
        case .unauthorized:
            "Tempered is not allowed to use Bluetooth. Allow it in System Settings › Privacy & Security › Bluetooth."
        case .unsupported:
            "This Mac has no Bluetooth LE radio, so a keyboard cannot be reached over the air."
        case .resetting:
            "Bluetooth is restarting. Scan again in a moment."
        }
    }
}

/// The failures a BLE link has that are worth telling apart.
///
/// `CoreBluetoothDriver` and `BLETransport` classify what the OS reported into
/// one of these; nothing above them matches on a `CBError` code or a string. The
/// ATT cases are the keyboard refusing the link itself, which is what an
/// unencrypted link to the Studio characteristic looks like.
enum BLEFailureCode: Equatable, Sendable {
    /// The peripheral is not connected (any more).
    case notConnected

    /// Connecting did not complete in time.
    case connectionTimeout

    /// The peer or the OS ended the link.
    case peerDisconnected

    /// Connecting failed outright.
    case connectionFailed

    /// The operation was cancelled — a scan stopped, a connect abandoned.
    case cancelled

    /// ATT: the attribute needs authentication (pairing) before it can be used.
    case insufficientAuthentication

    /// ATT: the link must be encrypted before the attribute can be used.
    case insufficientEncryption

    /// ATT: the link is encrypted, but with a key shorter than the attribute
    /// requires.
    case insufficientKeySize

    /// Anything else the OS reported. Kept distinct from "no error" so a failure
    /// is never silently turned into success.
    case other
}

/// Everything a real keyboard's link can fail with, typed.
///
/// Separate from `StudioError` because these happen *before* or *around* the RPC
/// conversation: the client never learns about them unless the transport dies,
/// and the connect screen has to explain them in its own words.
enum BLELinkError: Error, Equatable, Sendable {
    /// The radio cannot scan or connect at all.
    case radioUnavailable(BLEAvailability)

    /// No keyboard with that identifier is reachable — it went to sleep, went out
    /// of range, or was switched off between scanning and connecting.
    case keyboardUnreachable(name: String)

    /// The keyboard connected but does not expose the Studio characteristic. A
    /// keyboard in a non-Studio mode, or firmware without Studio enabled.
    case characteristicMissing(name: String)

    /// The link is refused until it is encrypted: the characteristic requires
    /// encryption (standard ZMK pairing) and this link is not.
    case encryptionRequired(name: String)

    /// The link was lost after it was up.
    case linkLost(name: String)

    /// A write was refused by the OS or the keyboard's ATT layer.
    case writeRefused(name: String, code: BLEFailureCode)

    /// Connecting failed for a classified reason.
    case connectFailed(name: String, code: BLEFailureCode)
}

/// The rule that turns a classified failure into the typed error above.
///
/// Pure and total: every `BLEFailureCode` maps to exactly one error, so no
/// failure can fall through to "nothing happened". Kept out of the adapter
/// because this is the decision a user sees, and decisions are tested here
/// instead of against a radio.
enum BLEFailureMapping {
    /// The error for a refusal the keyboard's ATT layer gave to a **write**.
    ///
    /// The three "insufficient" codes are the encryption requirement in its own
    /// words: the Studio characteristic is declared as requiring encryption, so a
    /// plain link is refused with one of them and the fix is a pairing, not a
    /// retry. Every other code is a link failure.
    static func writeError(name: String, code: BLEFailureCode) -> BLELinkError {
        switch code {
        case .insufficientAuthentication, .insufficientEncryption, .insufficientKeySize:
            .encryptionRequired(name: name)
        case .notConnected, .peerDisconnected, .connectionFailed, .connectionTimeout:
            .linkLost(name: name)
        case .cancelled, .other:
            .writeRefused(name: name, code: code)
        }
    }

    /// The error for a refusal during the connect handshake.
    static func connectError(name: String, code: BLEFailureCode) -> BLELinkError {
        switch code {
        case .connectionTimeout, .connectionFailed, .notConnected, .peerDisconnected:
            .keyboardUnreachable(name: name)
        case .insufficientAuthentication, .insufficientEncryption, .insufficientKeySize:
            .encryptionRequired(name: name)
        case .cancelled, .other:
            .connectFailed(name: name, code: code)
        }
    }

    /// The error for a link that ended after it was up.
    static func lossError(name: String, code: BLEFailureCode) -> BLELinkError {
        switch code {
        case .insufficientAuthentication, .insufficientEncryption, .insufficientKeySize:
            .encryptionRequired(name: name)
        default:
            .linkLost(name: name)
        }
    }
}

/// What the app offers after a BLE session ends.
///
/// The policy exists to make two requirements explicit, and to be provable
/// without a radio:
///
/// - **The app never silently reconnects.** Nothing in `BLEReconnectPolicy`
///   reconnects; it says what to *offer*, and every offer needs the user's click.
///   A session that came back on its own could put an edit on a keyboard the user
///   thinks is disconnected.
/// - **The app never hangs.** Every outcome is a terminal, visible state with an
///   action, including "there is nothing to offer" — which is still a sentence
///   rather than a spinner.
enum BLEReconnectPolicy {
    /// What the connect screen should say and offer.
    enum Offer: Equatable, Sendable {
        /// Offer a Reconnect button for this keyboard. A drop, or a keyboard that
        /// was asleep, is worth one more try — the link is not the problem.
        case reconnect(name: String)

        /// The link needs encrypting first. Retrying the same unencrypted connect
        /// would fail the same way, so the offer is the pairing the user has to do
        /// in System Settings.
        case pairFirst(name: String)

        /// The radio itself has to be fixed before any keyboard is reachable.
        case fixRadio(BLEAvailability)

        /// Nothing can be offered: the keyboard does not speak Studio, or the
        /// failure is one the app cannot describe.
        case nothingToOffer(BLELinkError)
    }

    /// The offer for a failure.
    static func offer(after error: BLELinkError) -> Offer {
        switch error {
        case .radioUnavailable(let availability):
            .fixRadio(availability)
        case .keyboardUnreachable(let name):
            .reconnect(name: name)
        case .linkLost(let name):
            .reconnect(name: name)
        case .connectFailed(let name, _):
            .reconnect(name: name)
        case .encryptionRequired(let name):
            .pairFirst(name: name)
        case .characteristicMissing:
            .nothingToOffer(error)
        case .writeRefused:
            .nothingToOffer(error)
        }
    }
}

extension BLELinkError {
    /// This failure in the user's terms.
    ///
    /// Each case says what the person can do, because a link that failed has almost
    /// always failed for a reason they control: the radio is off, the keyboard is
    /// asleep, or the pair needs renewing. It lives beside the error rather than in
    /// `EditorSession`, which used to hold it: the sentences are a property of the
    /// failure, and a copy about a BLE failure inside a session type was the only
    /// thing tying the two together.
    var userFacing: String {
        switch self {
        case .radioUnavailable(let availability):
            availability.issue ?? "Bluetooth is not available, so no keyboard can be reached."
        case .keyboardUnreachable(let name):
            "\(name) did not answer. Make sure it is switched on and in range, then try again."
        case .characteristicMissing(let name):
            """
            \(name) connected, but it is not serving ZMK Studio on this link. Check that Studio is \
            built into the keyboard's firmware and enabled.
            """
        case .encryptionRequired(let name):
            """
            \(name) refused the link because it is not encrypted. Pair the keyboard in \
            System Settings › Bluetooth, then connect again.
            """
        case .linkLost(let name):
            "The link to \(name) was lost before the session started. Try again."
        case .writeRefused(let name, _):
            "\(name) refused a request over Bluetooth. Try again."
        case .connectFailed(let name, _):
            "\(name) refused the connection. Try again."
        }
    }
}
