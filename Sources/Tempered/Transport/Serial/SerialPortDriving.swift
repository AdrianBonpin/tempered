import Foundation

/// The serial ports, as the connect model needs them.
///
/// Everything the real IOKit layer does — walking the registry, reading the
/// device properties, opening the tty, putting it in raw mode, reading and
/// writing bytes — is behind this small protocol, and every *decision* built on
/// top of it (which nodes are CDC-ACM ports, what a port is called, how a failure
/// reads, what to offer next) lives in types that never see IOKit. The real
/// conformance is `IOKitSerialDriver`; tests substitute a fake that reports the
/// same descriptions without a USB device.
@MainActor
protocol SerialPortDriving: AnyObject {
    /// What the driver learned — a listing's answer, or a live link's death.
    var events: AsyncStream<SerialDriverEvent> { get }

    /// Asks the OS for its serial nodes. The answer is a snapshot, reported as
    /// `.candidates`, and it is **unfiltered**: the driver states the facts the
    /// registry holds and `SerialPortList` decides which of them are CDC-ACM
    /// ports.
    ///
    /// A query rather than a stream, so the caller repeats it: a port appears
    /// when a cable is plugged in and disappears when it is pulled, and IOKit
    /// publishes no notification for either.
    func listPorts()

    /// Opens a port the listing offered and returns its `Transport`, ready to
    /// carry Frames.
    func connect(to port: SerialPort) async throws -> any Transport

    /// Releases every link this driver opened. Called when the app has no
    /// further use for the ports.
    func stop()
}

/// One thing the serial driver told the app.
enum SerialDriverEvent: Equatable, Sendable {
    /// Every serial node the registry held at the moment it was asked, with the
    /// facts needed to filter and name them. Unfiltered on purpose (see
    /// `SerialPortDriving.listPorts()`); `SerialPortList` folds this into rows.
    case candidates([SerialPortDescription])

    /// The registry could not be enumerated at all, so no port could be listed.
    case enumerationFailed(SerialLinkError)

    /// A live link ended and reported why — a pulled cable, a driver error. The
    /// session owns the decision to report the drop and offer a reconnect;
    /// nothing here reconnects.
    case linkFailed(SerialLinkError)
}

/// What `EditorSession` needs from a serial link, and nothing more: a port the
/// user picked, turned into a `Transport`.
///
/// This is the seam that lets the serial connect flow — handshake, capability
/// probes, link loss, reconnect — be proven in unit tests, exactly as
/// `BLEKeyboardLinking` does for the radio. `SerialPortDiscovery` conforms; a test
/// can drive the whole flow through a fake driver behind it.
@MainActor
protocol SerialPortLinking: AnyObject {
    func connect(to port: SerialPort) async throws -> any Transport
}
