import AppKit
import SwiftUI

/// The pointer over the choice grid, tracked by AppKit rather than by SwiftUI's
/// `.onHover`.
///
/// ## Why this is not `.onHover`
///
/// `.onHover` is the obvious modifier and it works — until someone types in the sheet's
/// search field. After the first keystroke the whole sheet stops receiving hover events:
/// the gesture that was inside the pointer's square never fires again, a fresh tracking area
/// on the sheet's own root never fires either, and the state stays "outside" for the life of
/// the window, through a mode switch and a window resize. The events themselves are still
/// there — an `NSEvent` local monitor sees every mouse move, before and after typing — so the
/// loss is SwiftUI's hover machinery, not the pointer. `.onContinuousHover`, a grid rebuild
/// (`.id`), and `acceptsMouseMovedEvents` were each tried and none of them restored it.
///
/// The explanation line is the grid's primary affordance, and the case where it
/// matters most is exactly the one that broke: search for a keycode, then read what the
/// squares mean. So the pointer is tracked where the events are — a plain `NSView` with a
/// local monitor for mouse moves — and the sheet is told which square is under it.
///
/// ## What it is, and what it is not
///
/// It is an invisible view laid over the grid's **viewport** (not its content: a background
/// of a `ScrollView` is given no frame to speak of, and one on lazy content is laid out
/// lazily — both were tried, and the first left the overlay zero-sized and the second covered
/// only the first screenful). It has **no hit testing** (`hitTest` returns `nil`), so it
/// cannot take a click, a drag or a scroll away from the grid beneath it. It draws nothing.
/// It reports a square's value only when the pointer is inside its bounds and inside that
/// square's frame, and `nil` when the pointer leaves the window — so a stale highlight cannot
/// outlive the pointer being over the grid.
///
/// Its own coordinate space is flipped (top-left origin, y down) so it speaks SwiftUI's, and
/// the squares' frames are measured in the content's space: `ChoiceGridView` reports
/// where the content sits inside the viewport (the scroll offset, by another name) and
/// subtracts it, which is what keeps a scrolled grid naming the square the pointer is over.
struct ChoiceGridPointerOverlay: NSViewRepresentable {
    /// Which square is at a point in this view's coordinate space (top-left origin, y down,
    /// the grid content's own space), or `nil` for a gap between squares.
    let squareAt: (CGPoint) -> UInt32?

    /// Told which square the pointer is over, whenever that changes.
    let onSquare: (UInt32?) -> Void

    func makeNSView(context: Context) -> PointerTrackingView {
        let view = PointerTrackingView()
        view.squareAt = squareAt
        view.onSquare = onSquare
        return view
    }

    func updateNSView(_ view: PointerTrackingView, context: Context) {
        view.squareAt = squareAt
        view.onSquare = onSquare
    }

    static func dismantleNSView(_ view: PointerTrackingView, coordinator: ()) {
        view.stop()
    }
}

/// The `NSView` behind `ChoiceGridPointerOverlay`: a monitor for mouse moves plus a tracking
/// area for entering and leaving, and no drawing at all.
final class PointerTrackingView: NSView {
    var squareAt: ((CGPoint) -> UInt32?)?
    var onSquare: ((UInt32?) -> Void)?

    /// The last square reported, so a move that stays inside one square does not re-render the
    /// sheet sixty times a second.
    private var reported: UInt32?

    private var monitor: Any?
    private var tracking: NSTrackingArea?

    /// AppKit's default is a bottom-left origin; the grid's frames are measured in SwiftUI's
    /// top-left, y-down space, so this view's is the same.
    override var isFlipped: Bool { true }

    /// The overlay is invisible and must never stand between the pointer and a square.
    ///
    /// Both grids' squares are buttons drawn underneath this view, so a `hitTest` that
    /// answered with `self` (or with a subview) would swallow the click that was meant for
    /// the square, and a grid whose every square is unclickable is the whole affordance
    /// gone. It is `nil` unconditionally, and `PointerTrackingHitTestTests` pins it:
    /// `NSView`'s default would otherwise inherit the view's own frame as a hit target, and
    /// a later refactor could give it one without anything failing.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.pointerMoved(event)
            return event
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        // Moving into the grid is always a move, so the monitor sees it; this is for leaving,
        // which AppKit reports without one.
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseExited(with event: NSEvent) {
        report(nil)
    }

    /// Stops listening. Called when the overlay goes away, and again before it starts, so a
    /// monitor is never installed twice.
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func pointerMoved(_ event: NSEvent) {
        guard let window, event.window === window else {
            report(nil)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else {
            report(nil)
            return
        }
        report(squareAt?(point))
    }

    private func report(_ value: UInt32?) {
        guard value != reported else { return }
        reported = value
        onSquare?(value)
    }
}

/// Where the squares were drawn, so a point can be turned into one without asking SwiftUI to
/// hit-test a button.
///
/// The frames are measured in the **grid content's** coordinate space, which does not move
/// when the grid scrolls — only when the content is laid out again — so a frame recorded
/// before a scroll is still the right frame after it. A square that has never been laid out
/// has no frame and cannot be reported: it is not on screen, so the pointer cannot be over
/// it.
@MainActor
final class ChoiceGridSquareFrames {
    private var frames: [UInt32: CGRect] = [:]

    func record(_ frame: CGRect, for value: UInt32) {
        frames[value] = frame
    }


    /// The square at `point`, looking only at the squares the grid is currently drawing — a
    /// square the search dropped is not under the pointer even if its old frame says it is.
    func square(at point: CGPoint, among visible: [UInt32]) -> UInt32? {
        for value in visible {
            if let frame = frames[value], frame.contains(point) {
                return value
            }
        }
        return nil
    }
}
