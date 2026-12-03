import AppKit
import XCTest
@testable import Tempered

/// The pointer overlay's one promise it must never learn to break: **it cannot take a click**.
///
/// `PointerTrackingView` is an invisible view laid over a grid of buttons, so the squares
/// underneath it are the click targets. `NSView`'s own `hitTest(_:)` answers with the view
/// itself whenever the point is in its bounds — which, for this view, is the whole grid — so
/// the overlay has to override it to `nil`. Losing that override would not crash and would not
/// fail a rendering test: every square would simply stop responding to the pointer, and the
/// app would read as "the squares don't work" rather than as "the overlay swallowed them".
///
/// So the seam is pinned directly: the view answers `nil` for a point inside it, and a click
/// at that point resolves to whatever is *under* it in a real hierarchy. Both halves matter —
/// `nil` alone would also be satisfied by a view that answered `nil` everywhere and broke its
/// own tracking, and the hierarchy half is the user-visible claim.
@MainActor
final class PointerTrackingHitTestTests: XCTestCase {
    /// The overlay never claims a point, however central.
    func testTheOverlayNeverAnswersAHitTest() {
        let view = PointerTrackingView()
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)

        for point in [
            NSPoint(x: 0, y: 0),
            NSPoint(x: 200, y: 150), // dead centre, over a square
            NSPoint(x: 399, y: 299),
            NSPoint(x: -1, y: -1), // outside: still not a reason to answer
        ] {
            XCTAssertNil(
                view.hitTest(point),
                "the pointer overlay answered \(point) — it would swallow a click meant for a square"
            )
        }
    }

    /// In a hierarchy, a click over the overlay lands on the view beneath it — the grid's
    /// content — and not on the overlay at all.
    func testAClickThroughTheOverlayLandsOnWhatIsUnderIt() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let underneath = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let overlay = PointerTrackingView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        container.addSubview(underneath)
        container.addSubview(overlay)

        // AppKit's hit test in a window's content view walks the subviews in order and asks
        // each one; the overlay is the topmost, so this is the question a click really asks.
        XCTAssertTrue(container.hitTest(NSPoint(x: 200, y: 150)) === underneath)
    }

    /// The overlay is flipped so a point it *does* track speaks SwiftUI's top-left, y-down
    /// space. That is the other half of "it tracks without taking": a click it must ignore,
    /// coordinates it must read correctly.
    func testTheOverlaySpeaksSwiftUIsCoordinateSpace() {
        XCTAssertTrue(PointerTrackingView().isFlipped)
    }
}
