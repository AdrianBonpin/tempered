import AppKit
import XCTest
@testable import Tempered

/// The pointer over a choice grid, resolved against geometry that arrives **later** than the
/// pointer does.
///
/// The defect this pins was a hover that was *dropped*, not one that was misread. Resolution
/// happened only on a mouse move, and the geometry a position is read against — each square's
/// frame, the content's origin (the scroll offset), the list of squares being drawn — is
/// measured by `GeometryReader`s and therefore arrives after the sheet is on screen. A pointer
/// that landed on a square first was answered "no square" and never asked again: the detail
/// line stayed on its resting text while the pointer sat on a square, which is how the
/// behaviour-choice flow came to wait 30 s, fail once in three full-suite runs, pass isolated,
/// and pass on a re-run.
///
/// The four tests below are the four arrival orders that used to lose the answer — frames,
/// origin, drawn set — plus the rule that keeps it from becoming a re-render storm.
@MainActor
final class PointerOverContentTests: XCTestCase {
    /// Two squares of a grid, in the **content's** space: `1` at the origin, `2` beside it.
    private let first = CGRect(x: 0, y: 0, width: 40, height: 40)
    private let second = CGRect(x: 44, y: 0, width: 40, height: 40)

    /// A resolver, its grid, and every square it has reported, in order.
    @MainActor
    private final class Recorder {
        let pointer = PointerOverContent()
        private(set) var reports: [UInt32?] = []

        init() {
            pointer.onChange = { [weak self] value in self?.reports.append(value) }
        }
    }

    // MARK: - The dropped hover

    /// The case the flake was: the pointer lands before any square has been measured, and the
    /// hover is honoured when the frames arrive — without a second mouse move.
    func testAPointSetBeforeTheFramesExistResolvesOnceTheyArrive() {
        let recorder = Recorder()
        recorder.pointer.show([1, 2])

        // The pointer is over where square 1 will be drawn, and nothing has been measured.
        recorder.pointer.move(to: CGPoint(x: 20, y: 20))
        XCTAssertNil(recorder.pointer.square, "no frame has arrived, so there is no square to name")
        XCTAssertEqual(recorder.reports, [], "and there is nothing to report: the answer has not changed")

        // The square's frame arrives. This is the arrival the old code ignored.
        recorder.pointer.record(first, for: 1)

        XCTAssertEqual(recorder.pointer.square, 1)
        XCTAssertEqual(recorder.reports, [1], "the hover that arrived too early is honoured when the grid can answer")
    }

    /// The same for the scroll offset: a position is read in the viewport's space and a frame
    /// is drawn in the content's, so the origin arriving moves the content under a pointer
    /// that has not moved at all.
    func testTheContentOriginReResolvesAStationaryPointer() {
        let recorder = Recorder()
        recorder.pointer.show([1, 2])
        recorder.pointer.record(first, for: 1)
        recorder.pointer.record(second, for: 2)

        recorder.pointer.move(to: CGPoint(x: 20, y: 20))
        XCTAssertEqual(recorder.pointer.square, 1)

        // The content is scrolled 44 points to the left, so the point at 20 now sits over
        // square 2 (whose frame begins at 44). Nothing about the pointer changed.
        recorder.pointer.moveContent(to: CGPoint(x: -44, y: 0))

        XCTAssertEqual(recorder.pointer.square, 2, "the offset is subtracted, and re-subtracted when it arrives")
        XCTAssertEqual(recorder.reports, [1, 2])
    }

    /// A square the grid stops drawing — a search dropped it — is no longer under the pointer,
    /// even though its frame is still recorded, and the change re-resolves the point.
    func testASquareTheGridStopsDrawingIsNoLongerUnderThePointer() {
        let recorder = Recorder()
        recorder.pointer.show([1, 2])
        recorder.pointer.record(first, for: 1)
        recorder.pointer.record(second, for: 2)
        recorder.pointer.move(to: CGPoint(x: 20, y: 20))
        XCTAssertEqual(recorder.pointer.square, 1)

        recorder.pointer.show([2])

        XCTAssertNil(recorder.pointer.square, "a dropped square is not under the pointer")
        XCTAssertEqual(recorder.reports, [1, nil], "the report follows, so no stale highlight outlives the square")
    }

    /// Re-resolving on every geometry change must not turn a stationary pointer into a
    /// stream of reports: a move inside one square, and a frame re-recorded unchanged, are
    /// both silent.
    func testAMoveInsideOneSquareIsReportedOnce() {
        let recorder = Recorder()
        recorder.pointer.show([1, 2])
        recorder.pointer.record(first, for: 1)

        recorder.pointer.move(to: CGPoint(x: 2, y: 2))
        recorder.pointer.move(to: CGPoint(x: 30, y: 30))
        recorder.pointer.record(first, for: 1)

        XCTAssertEqual(recorder.reports, [1], "one square, one report")
    }

    // MARK: - The gap

    /// A point in a gap between squares, or with no position at all, answers `nil` — the
    /// overlay reports "not over a square" rather than keeping the last one.
    func testAGapAndAnAbsentPointerBothAnswerNothing() {
        let recorder = Recorder()
        recorder.pointer.show([1, 2])
        recorder.pointer.record(first, for: 1)
        recorder.pointer.record(second, for: 2)

        recorder.pointer.move(to: CGPoint(x: 42, y: 20))
        XCTAssertNil(recorder.pointer.square, "x = 42 is the 4-point gap between the two squares")

        recorder.pointer.move(to: CGPoint(x: 20, y: 20))
        XCTAssertEqual(recorder.pointer.square, 1)

        recorder.pointer.move(to: nil)
        XCTAssertNil(recorder.pointer.square, "the pointer left the grid")
        XCTAssertEqual(recorder.reports, [1, nil])
    }

    /// The overlay still cannot be hit-tested with a resolver behind it, and it is still
    /// flipped: both are what `PointerTrackingHitTestTests` pins on the view, restated here
    /// because the view is the thing that now reports positions into this object rather than
    /// squares of its own.
    func testTheViewThatReportsPositionsStillTakesNothing() {
        let view = PointerTrackingView()
        view.pointer = PointerOverContent()
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)

        XCTAssertNil(view.hitTest(NSPoint(x: 200, y: 150)))
        XCTAssertTrue(view.isFlipped)
    }
}
