import XCTest
@testable import Tempered

/// The rule behind `BoundedHeight`, as arithmetic a test can hold.
///
/// `BoundedHeight` exists because of one measured failure: the detail column of a
/// `NavigationSplitView` is asked how tall it would like to be, and the Keyboard Test route
/// answered with thousands of points (`{0, -2380}` by `{1512, 5873}` in a 1512 × 949 window),
/// so the split view laid the whole window out around that answer and drew none of it — a
/// blank window whose whole hierarchy was present, thousands of points above it.
///
/// The rule is two-valued and this is it: a definite proposal is the size, and an unbounded,
/// absent, negative or non-numeric one is zero. `KeyboardTestLayoutTests` proves the route
/// inside a real split view; these cases pin the arithmetic that makes that true, so a
/// "simplification" of the rule fails here before it blanks a window.
final class BoundedHeightRuleTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The proposal the defect came through: SwiftUI's *unbounded* height, which is not a
    /// height at all and must never be passed on as one.
    func testAnUnboundedProposalAsksForNoHeight() {
        XCTAssertEqual(
            BoundedHeightRule.height(forProposal: .infinity),
            0,
            "an unbounded height passed through is what inflated the split view"
        )
    }

    /// No proposal at all is the same answer, for the same reason.
    func testNoProposalAsksForNoHeight() {
        XCTAssertEqual(BoundedHeightRule.height(forProposal: nil), 0)
    }

    /// Neither of the two values that are not a size either.
    func testAnUnusableProposalAsksForNoHeight() {
        XCTAssertEqual(BoundedHeightRule.height(forProposal: .nan), 0)
        XCTAssertEqual(BoundedHeightRule.height(forProposal: 0), 0)
        XCTAssertEqual(BoundedHeightRule.height(forProposal: -400), 0)
    }

    /// A real height is the height — this box fills its pane rather than hugging its content.
    func testADefiniteProposalIsTheHeight() {
        XCTAssertEqual(BoundedHeightRule.height(forProposal: 852), 852)
        XCTAssertEqual(BoundedHeightRule.height(forProposal: 0.5), 0.5)
    }

    /// An unbounded or unusable width becomes the route's declared floor rather than zero:
    /// at zero width every sentence in the route wraps into a column thousands of points
    /// tall, which is the same blank window turned ninety degrees. The same measurement that
    /// found the height also found this: at the route's own 114-point minimum width its copy
    /// claimed a 1941-point *minimum* height, and a split view honours its column's minimum.
    func testAnUnboundedWidthFallsBackToTheDeclaredFloor() {
        XCTAssertEqual(BoundedHeightRule.width(forProposal: .infinity, floor: 360), 360)
        XCTAssertEqual(BoundedHeightRule.width(forProposal: nil, floor: 360), 360)
        XCTAssertEqual(BoundedHeightRule.width(forProposal: .nan, floor: 360), 360)
        XCTAssertEqual(BoundedHeightRule.width(forProposal: 0, floor: 360), 360)
        XCTAssertEqual(BoundedHeightRule.width(forProposal: -10, floor: 360), 360)
    }

    /// A width the pane really has is passed through, narrower than the floor included: the
    /// floor is what the route is *measured* at when it is told nothing, not a minimum the
    /// window is forced to.
    func testADefiniteWidthIsPassedThrough() {
        XCTAssertEqual(BoundedHeightRule.width(forProposal: 1029, floor: 360), 1029)
        XCTAssertEqual(BoundedHeightRule.width(forProposal: 120, floor: 360), 120)
    }
}
