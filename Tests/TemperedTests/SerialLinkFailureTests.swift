import XCTest
@testable import Tempered

/// What a USB serial failure means — the rules that turn an `errno`, an
/// end-of-stream or a refused write into the typed error the connect screen
/// explains, and into what the app offers next.
///
/// These are the decisions a person sees when a cable misbehaves, so they are
/// proven here rather than against a real port: a unit test cannot make `open(2)`
/// return `EBUSY` on demand, and it should not try (AGENTS.md: no test reads the
/// checkout or the filesystem at run time).
final class SerialLinkFailureTests: XCTestCase {
    // MARK: - What the OS reported

    func testEveryErrnoTheAdapterCanSeeHasATypedMeaning() {
        XCTAssertEqual(SerialFailureMapping.code(forErrno: EBUSY), .deviceBusy)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: ENOENT), .noSuchDevice)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: ENXIO), .noSuchDevice)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: ENODEV), .noSuchDevice)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: EACCES), .permissionDenied)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: EPERM), .permissionDenied)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: ENOTTY), .notASerialDevice)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: EISDIR), .notASerialDevice)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: EINTR), .interrupted)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: EIO), .ioError)
        XCTAssertEqual(SerialFailureMapping.code(forErrno: EINVAL), .other)
    }

    /// Nothing falls through to "no error": every code maps to exactly one error.
    func testEveryFailureCodeMapsToAnError() {
        let codes: [SerialFailureCode] = [
            .deviceBusy, .noSuchDevice, .permissionDenied, .notASerialDevice,
            .interrupted, .ioError, .other,
        ]
        for code in codes {
            XCTAssertNotNil(SerialFailureMapping.openError(name: "RanTemper", code: code).portName)
            XCTAssertNotNil(SerialFailureMapping.writeError(name: "RanTemper", code: code).portName)
        }
        XCTAssertNotNil(SerialFailureMapping.lossError(name: "RanTemper", end: .endOfStream).portName)
    }

    // MARK: - Opening a port that is busy, absent, or not ours

    func testABusyPortSaysAnotherProgramHasIt() {
        let error = SerialFailureMapping.openError(name: "RanTemper", code: .deviceBusy)

        XCTAssertEqual(error, .portBusy(name: "RanTemper"))
        let copy = EditorSession.describeSerial(error)
        XCTAssertTrue(copy.contains("another program"), copy)
        XCTAssertEqual(SerialReconnectPolicy.offer(after: error), .chooseAnotherPort)
    }

    func testAnAbsentPortSaysItIsGoneAndPointsAtTheList() {
        let error = SerialFailureMapping.openError(name: "RanTemper", code: .noSuchDevice)

        XCTAssertEqual(error, .portUnavailable(name: "RanTemper"))
        let copy = EditorSession.describeSerial(error)
        XCTAssertTrue(copy.contains("not connected any more"), copy)
        XCTAssertTrue(copy.contains("refresh the list"), copy)
        XCTAssertEqual(SerialReconnectPolicy.offer(after: error), .chooseAnotherPort)
    }

    func testARefusedPermissionNamesThePortAndOffersNoRetry() {
        let error = SerialFailureMapping.openError(name: "RanTemper", code: .permissionDenied)

        XCTAssertEqual(error, .permissionDenied(name: "RanTemper"))
        XCTAssertTrue(EditorSession.describeSerial(error).contains("not allowed to open"), "the copy must say what to fix")
        XCTAssertEqual(SerialReconnectPolicy.offer(after: error), .fixPermission(name: "RanTemper"))
    }

    func testAnOpenFailureKeepsItsClassifiedCode() {
        XCTAssertEqual(
            SerialFailureMapping.openError(name: "RanTemper", code: .ioError),
            .openFailed(name: "RanTemper", code: .ioError)
        )
        XCTAssertEqual(
            SerialReconnectPolicy.offer(after: .openFailed(name: "RanTemper", code: .ioError)),
            .chooseAnotherPort
        )
    }

    // MARK: - An unplug becomes the drop everybody recognises

    /// End-of-stream on a tty means the device behind it is gone: a wired port
    /// never reports EOF while it is attached.
    func testAnEndOfStreamIsAnUnplug() {
        let error = SerialFailureMapping.lossError(name: "RanTemper", end: .endOfStream)

        XCTAssertEqual(error, .unplugged(name: "RanTemper"))
        XCTAssertEqual(SerialReconnectPolicy.offer(after: error), .reconnect(name: "RanTemper"))
    }

    /// `EIO` is what a yanked USB cable returns from `read(2)`, and `ENXIO` is
    /// what the node reports once the driver has torn it down.
    func testTheErrnosAYankedCableProducesAreUnplugs() {
        for code in [SerialFailureCode.ioError, .noSuchDevice] {
            XCTAssertEqual(
                SerialFailureMapping.lossError(name: "RanTemper", end: .failed(code)),
                .unplugged(name: "RanTemper"),
                "\(code) on a live link is the cable"
            )
        }
    }

    /// A failure with the device still attached is a link loss, not an unplug —
    /// the same visible drop, but the copy does not blame the cable.
    func testAFailureWithTheDeviceStillAttachedIsALinkLoss() {
        XCTAssertEqual(
            SerialFailureMapping.lossError(name: "RanTemper", end: .failed(.other)),
            .linkLost(name: "RanTemper")
        )
        XCTAssertEqual(
            SerialReconnectPolicy.offer(after: .linkLost(name: "RanTemper")),
            .reconnect(name: "RanTemper")
        )
    }

    func testARefusedWriteIsTyped() {
        XCTAssertEqual(
            SerialFailureMapping.writeError(name: "RanTemper", code: .ioError),
            .unplugged(name: "RanTemper")
        )
        XCTAssertEqual(
            SerialFailureMapping.writeError(name: "RanTemper", code: .other),
            .writeFailed(name: "RanTemper", code: .other)
        )
        XCTAssertEqual(
            SerialReconnectPolicy.offer(after: .writeFailed(name: "RanTemper", code: .other)),
            .reconnect(name: "RanTemper")
        )
    }

    // MARK: - The registry could not be read

    func testAnUnreadableRegistryOffersNothingAndSaysSo() {
        let error = SerialLinkError.enumerationFailed

        XCTAssertNil(error.portName)
        XCTAssertEqual(SerialReconnectPolicy.offer(after: error), .nothingToOffer(error))
        XCTAssertTrue(
            EditorSession.describeSerial(error).contains("could not read the list"),
            EditorSession.describeSerial(error)
        )
    }
}
