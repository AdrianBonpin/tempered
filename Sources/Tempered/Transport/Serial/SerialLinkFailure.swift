import Foundation

/// What one open of a port can go wrong with, classified.
///
/// `open(2)` and `read(2)` report `errno`; nothing above the adapter matches on a
/// number or a string. Kept separate from `SerialLinkError` for the same reason
/// `BLEFailureCode` is separate from `BLELinkError`: several errno values mean one
/// thing to a person, and a test cannot fabricate an `errno` from a real device.
enum SerialFailureCode: Equatable, Sendable {
    /// Another process holds the port open (`EBUSY`). macOS allows one exclusive
    /// tty per device node, so a terminal emulator left open is the usual cause.
    case deviceBusy

    /// The device node is gone (`ENOENT`, `ENXIO`, `ENODEV`): the cable was
    /// pulled between the listing and the click, or the device re-enumerated.
    case noSuchDevice

    /// The process may not open this node (`EACCES`, `EPERM`).
    case permissionDenied

    /// The node exists but is not a tty (`ENOTTY`, `EISDIR`).
    case notASerialDevice

    /// The call was interrupted by a signal (`EINTR`). Retryable, and retried.
    case interrupted

    /// The driver reported an I/O error (`EIO`). For a USB tty this is what a
    /// yanked cable looks like.
    case ioError

    /// Anything else the OS reported. Kept distinct from "no error" so a failure
    /// is never silently turned into success.
    case other
}

/// How a live port's read side ended.
///
/// A tty returns end-of-stream only when the device behind it is gone — a wired
/// port never reports EOF while it is attached — so the two cases below are
/// different evidence for the same conclusion, and the mapping that decides it is
/// pure and tested rather than buried in a read loop.
enum SerialLinkEnd: Equatable, Sendable {
    /// `read(2)` returned 0.
    case endOfStream

    /// `read(2)` returned −1 with this classification.
    case failed(SerialFailureCode)
}

/// Everything a USB serial link can fail with, typed.
///
/// Separate from `StudioError` because these happen *before* or *around* the RPC
/// conversation, exactly as `BLELinkError` does: the client learns only that its
/// transport died, while the connect screen has to explain the cable in its own
/// words.
enum SerialLinkError: Error, Equatable, Sendable {
    /// The port is not there any more: unplugged between listing and connecting,
    /// or the device node was removed.
    case portUnavailable(name: String)

    /// Another process already has the port open, or refuses to share it.
    case portBusy(name: String)

    /// The process may not open this port.
    case permissionDenied(name: String)

    /// Opening failed for any other classified reason.
    case openFailed(name: String, code: SerialFailureCode)

    /// The cable was pulled, or the device reset itself off the bus. Expected in
    /// normal use, not a bug.
    case unplugged(name: String)

    /// The link ended without the device leaving the bus: a driver error, or a
    /// write the port refused.
    case linkLost(name: String)

    /// A write was refused by the port.
    case writeFailed(name: String, code: SerialFailureCode)

    /// The IORegistry could not be enumerated at all, so no port could be listed.
    case enumerationFailed

    /// The port this failure is about, when it names one.
    var portName: String? {
        switch self {
        case .enumerationFailed: nil
        case .portUnavailable(let name): name
        case .portBusy(let name): name
        case .permissionDenied(let name): name
        case .openFailed(let name, _): name
        case .unplugged(let name): name
        case .linkLost(let name): name
        case .writeFailed(let name, _): name
        }
    }
}

/// The rules that turn what the OS reported into the typed errors above.
///
/// Pure and total: every code maps to exactly one error, so no failure falls
/// through to "nothing happened". These are the decisions a user sees, which is
/// why they are here and not in `IOKitSerialDriver` — a unit test can drive every
/// branch without a USB device, and the adapter is left with no judgement of its
/// own.
enum SerialFailureMapping {
    /// Classifies one `errno` value.
    static func code(forErrno value: Int32) -> SerialFailureCode {
        switch value {
        case EBUSY:
            .deviceBusy
        case ENOENT, ENXIO, ENODEV:
            .noSuchDevice
        case EACCES, EPERM:
            .permissionDenied
        case ENOTTY, EISDIR:
            .notASerialDevice
        case EINTR:
            .interrupted
        case EIO:
            .ioError
        default:
            .other
        }
    }

    /// The error for a refused `open(2)`.
    ///
    /// "Busy" and "gone" are the two a person can act on — close the other
    /// program, or plug the cable back in — so they get their own cases; the rest
    /// keep the classified code so the copy can still say something specific.
    static func openError(name: String, code: SerialFailureCode) -> SerialLinkError {
        switch code {
        case .deviceBusy:
            .portBusy(name: name)
        case .noSuchDevice:
            .portUnavailable(name: name)
        case .permissionDenied:
            .permissionDenied(name: name)
        case .notASerialDevice, .interrupted, .ioError, .other:
            .openFailed(name: name, code: code)
        }
    }

    /// The error for a link whose read side ended.
    ///
    /// An end-of-stream, `ENOENT`/`ENXIO`/`ENODEV` and `EIO` are all the same
    /// event on a wired link — the device left the bus — so they become
    /// `.unplugged`, which the reconnect policy treats as "plug it back in and
    /// reconnect". Everything else is `.linkLost`: a driver fault with the device
    /// still attached.
    static func lossError(name: String, end: SerialLinkEnd) -> SerialLinkError {
        switch end {
        case .endOfStream:
            .unplugged(name: name)
        case .failed(let code):
            switch code {
            case .noSuchDevice, .ioError:
                .unplugged(name: name)
            case .deviceBusy, .permissionDenied, .notASerialDevice, .interrupted, .other:
                .linkLost(name: name)
            }
        }
    }

    /// The error for a refused write on a live link.
    ///
    /// A write that fails with a "gone" code is the cable; anything else is a
    /// port that stopped accepting bytes, which is a link failure too — the
    /// session cannot continue either way, and the difference is only the
    /// sentence.
    static func writeError(name: String, code: SerialFailureCode) -> SerialLinkError {
        switch code {
        case .noSuchDevice, .ioError:
            .unplugged(name: name)
        case .deviceBusy, .permissionDenied, .notASerialDevice, .interrupted, .other:
            .writeFailed(name: name, code: code)
        }
    }
}

/// What the connect screen offers after a serial attempt ends.
///
/// The same two requirements the BLE policy states, and for the same reasons:
///
/// - **The app never reconnects on its own.** Nothing here reconnects; it says
///   what to *offer*, and every offer needs the user's click. A session that came
///   back by itself could put an edit on a keyboard the user believes is
///   disconnected.
/// - **The app never hangs.** Every outcome is a terminal, visible state with an
///   action — including "there is nothing on offer", which is still a sentence
///   rather than a spinner.
enum SerialReconnectPolicy {
    /// What the connect screen should say and offer.
    enum Offer: Equatable, Sendable {
        /// Offer a Reconnect button for this port: the cable is worth one more
        /// try, because the link was not the problem — the device was asleep, or
        /// the cable came out.
        case reconnect(name: String)

        /// The port has to be freed or replaced first: it is gone, or another
        /// program has it. Retrying the same port would fail the same way, so the
        /// offer is the list of ports.
        case chooseAnotherPort

        /// The process has to be allowed to open the port first.
        case fixPermission(name: String)

        /// Nothing can be offered: the IORegistry could not be read, or the
        /// failure is one this app cannot describe.
        case nothingToOffer(SerialLinkError)
    }

    /// The offer for a failure.
    static func offer(after error: SerialLinkError) -> Offer {
        switch error {
        case .unplugged(let name):
            .reconnect(name: name)
        case .linkLost(let name):
            .reconnect(name: name)
        case .writeFailed(let name, _):
            .reconnect(name: name)
        case .portUnavailable:
            .chooseAnotherPort
        case .portBusy:
            .chooseAnotherPort
        case .openFailed:
            .chooseAnotherPort
        case .permissionDenied(let name):
            .fixPermission(name: name)
        case .enumerationFailed:
            .nothingToOffer(error)
        }
    }
}

extension SerialLinkError {
    /// This failure in the user's terms.
    ///
    /// Each case names the thing the person controls: the cable, the other program
    /// holding the port, or the port itself. There is no pairing to renew and no range
    /// to close — the device is on the end of a wire, so a failure is almost always the
    /// wire or a program that already has it. Beside the error rather than in
    /// `EditorSession`, for the same reason `BLELinkError.userFacing` is: the copy is a
    /// property of the failure.
    var userFacing: String {
        switch self {
        case .portUnavailable(let name):
            "\(name) is not connected any more. Plug the cable back in, then refresh the list."
        case .portBusy(let name):
            """
            \(name) is open in another program. Quit whatever is using it — often a terminal \
            emulator, or another editor — then try again.
            """
        case .permissionDenied(let name):
            "Tempered is not allowed to open \(name). Check the port's permissions, then try again."
        case .openFailed(let name, _):
            "\(name) could not be opened. Unplug the cable, plug it back in, then try again."
        case .unplugged(let name):
            "The cable to \(name) was disconnected before the session started. Plug it back in and try again."
        case .linkLost(let name):
            "The link to \(name) was lost before the session started. Unplug the cable and plug it back in, then try again."
        case .writeFailed(let name, _):
            "\(name) refused a request. Unplug the cable and plug it back in, then try again."
        case .enumerationFailed:
            "Tempered could not read the list of serial devices from macOS. Try Refresh, then reconnect the cable."
        }
    }
}
