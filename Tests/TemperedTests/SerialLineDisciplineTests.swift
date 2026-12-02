import Darwin
import XCTest
@testable import Tempered

/// The tty line discipline: the one part of opening a serial port that fails
/// *silently* if it is wrong.
///
/// A port left in canonical mode buffers a Frame until a newline it never
/// contains, expands bytes on the way out and echoes them back — every one of
/// which corrupts a Framed protobuf conversation without an error anywhere. So
/// the rule is a pure function of the current attributes, and it is proven here
/// without a tty.
final class SerialLineDisciplineTests: XCTestCase {
    /// What macOS hands a freshly opened port: a cooked 8-bit tty, speed 115200.
    private func cookedTTY() -> termios {
        var attributes = termios()
        attributes.c_iflag = tcflag_t(ICRNL | IXON | BRKINT)
        attributes.c_oflag = tcflag_t(OPOST)
        attributes.c_lflag = tcflag_t(ICANON | ECHO | ECHOE | ISIG | IEXTEN)
        attributes.c_cflag = tcflag_t(CS8 | CREAD | CLOCAL | PARENB)
        attributes.c_ispeed = speed_t(115_200)
        attributes.c_ospeed = speed_t(115_200)
        withUnsafeMutableBytes(of: &attributes.c_cc) { bytes in
            bytes[Int(VMIN)] = 4
            bytes[Int(VTIME)] = 30
        }
        return attributes
    }

    func testRawModeClearsEverythingThatWouldMangleAFrame() {
        let raw = SerialLineDiscipline.raw(cookedTTY())

        XCTAssertEqual(raw.c_lflag & tcflag_t(ICANON), 0, "canonical mode buffers a Frame until a newline it never has")
        XCTAssertEqual(raw.c_lflag & tcflag_t(ECHO), 0, "echo would send the Frame back down the wire")
        XCTAssertEqual(raw.c_lflag & tcflag_t(ISIG), 0, "signal generation would turn a Frame byte into a signal")
        XCTAssertEqual(raw.c_oflag & tcflag_t(OPOST), 0, "output processing would expand bytes on the way out")
        XCTAssertEqual(raw.c_iflag & tcflag_t(ICRNL), 0)
        XCTAssertEqual(raw.c_iflag & tcflag_t(IXON), 0, "flow control would swallow bytes the protocol needs")
    }

    func testRawModeKeepsTheReceiverOnAndTheSpeedAsItWas() {
        let cooked = cookedTTY()
        let raw = SerialLineDiscipline.raw(cooked)

        XCTAssertEqual(raw.c_cflag & tcflag_t(CREAD), tcflag_t(CREAD), "no receiver, no reads")
        XCTAssertEqual(raw.c_cflag & tcflag_t(CLOCAL), tcflag_t(CLOCAL), "a USB port has no DCD to wait for")
        XCTAssertEqual(raw.c_cflag & tcflag_t(CSIZE), tcflag_t(CS8), "8 data bits, the only width a Frame fits in")
        XCTAssertEqual(raw.c_cflag & tcflag_t(PARENB), 0, "no parity: payload bytes are not text")
        XCTAssertEqual(raw.c_ispeed, cooked.c_ispeed, "the baud rate is CDC-ACM's business, not ours")
        XCTAssertEqual(raw.c_ospeed, cooked.c_ospeed)
    }

    func testRawModeReadsAsSoonAsThereIsAByte() {
        let raw = SerialLineDiscipline.raw(cookedTTY())

        withUnsafeBytes(of: raw.c_cc) { bytes in
            XCTAssertEqual(bytes[Int(VMIN)], 1, "one byte is enough to return")
            XCTAssertEqual(bytes[Int(VTIME)], 0, "no inter-byte timer: the frame layer waits, not the tty")
        }
    }

    func testRawModeIsRecognisableAsRawAndCookedModeIsNot() {
        XCTAssertTrue(SerialLineDiscipline.isRaw(SerialLineDiscipline.raw(cookedTTY())))
        XCTAssertFalse(
            SerialLineDiscipline.isRaw(cookedTTY()),
            "the check must be able to fail, or it proves nothing"
        )
    }

    /// Applying raw mode twice is the same as applying it once, so a reconnect
    /// that re-opens a port the app already configured is not a special case.
    func testRawModeIsIdempotent() {
        let once = SerialLineDiscipline.raw(cookedTTY())
        let twice = SerialLineDiscipline.raw(once)

        XCTAssertTrue(SerialLineDiscipline.isRaw(twice))
        XCTAssertEqual(twice.c_cflag, once.c_cflag)
        XCTAssertEqual(twice.c_lflag, once.c_lflag)
    }
}
