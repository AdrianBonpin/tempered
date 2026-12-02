import AppKit
import SwiftUI
import XCTest
@testable import Tempered

/// The Keyboard Test route's layout, measured where it broke: inside a `NavigationSplitView`
/// whose detail pane it is.
///
/// The window it blanked was not a drawing bug. `NavigationSplitView` asks its detail column
/// how tall it would like to be — and how tall it *must* be, which it asks by proposing the
/// column a near-zero width — and it lays itself out around the answer. The Keyboard Test
/// route answered the first question with an unbounded height (a `Spacer` and a flexible
/// `GeometryReader` both do) and the second with thousands of points, because at that narrow
/// width its sentences wrap into a column that tall. The split view then measured
/// `{0, -2380}` by `{1512, 5873}` in a 1512 × 949 window: everything was drawn, thousands of
/// points above the window, and the window looked blank while the app was perfectly alive.
///
/// This is the seam that can see it. The route is deliberately absent from Demo Mode, so
/// XCUITest cannot open it and no pure test can lay a view out; what is left is to host the
/// real split view in an `NSHostingView` and ask it how big it wants to be. Before the fix
/// that answer was a fitting height of 5771 points for an 800-point pane.
@MainActor
final class KeyboardTestLayoutTests: XCTestCase {
    /// The pane the split view is given, and the ceiling a healthy answer stays under: a
    /// column that asks for more than its own pane is the defect, whatever the number.
    private static let pane = CGSize(width: 1200, height: 800)

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The split view the route lives in fits the pane it is given.
    func testTheKeyboardTestRouteDoesNotInflateTheSplitViewItIsDrawnIn() {
        let host = NSHostingView(
            rootView: NavigationSplitView {
                // The sidebar's shape, not its content: what the detail column is measured
                // against is a split view with two columns, as the editor shell has.
                List { Text("Session") }
            } detail: {
                KeyboardTestView(session: EditorSession())
                    .temperTheme()
            }
        )

        // The frame and the layout pass are what make the split view measure its columns at
        // all: a host with no frame answers nothing, and a host that has not laid out is
        // still holding the size it was born with.
        host.frame = NSRect(origin: .zero, size: Self.pane)
        host.layoutSubtreeIfNeeded()

        let fitting = host.fittingSize
        XCTAssertTrue(
            fitting.height.isFinite,
            "the split view asked for \(fitting.height) points of height — a proposal of infinity reached the route's rows"
        )
        XCTAssertLessThanOrEqual(
            fitting.height,
            Self.pane.height,
            """
            the split view wants to be \(fitting.height) points tall inside a \
            \(Self.pane.height)-point pane, so its detail column is asking for height that \
            does not exist and the window will be laid out around it; the Keyboard Test \
            route's column must fit the pane (`BoundedHeight`, and the minimum width its \
            copy is measured at)
            """
        )
    }

    /// The same answer when the route is measured on its own: the height it asks for is the
    /// height of its own rows, not a proposal echoed back.
    func testTheRouteAsksForTheHeightOfItsOwnRows() {
        let host = NSHostingView(rootView: KeyboardTestView(session: EditorSession()).temperTheme())
        host.frame = NSRect(origin: .zero, size: Self.pane)
        host.layoutSubtreeIfNeeded()

        let fitting = host.fittingSize
        XCTAssertTrue(fitting.height.isFinite)
        XCTAssertLessThanOrEqual(
            fitting.height,
            Self.pane.height,
            "the route alone asked for \(fitting.height) points of height in a \(Self.pane.height)-point pane"
        )
        XCTAssertGreaterThan(
            fitting.height,
            0,
            "the status card and the footer are always on screen, so the route's own height is never zero"
        )
    }
}
