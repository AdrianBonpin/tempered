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
/// `PointerOverContent` subtracts it, which is what keeps a scrolled grid naming the square
/// the pointer is over.
///
/// The view reports **positions** into `PointerOverContent` and never answers `nil` for a
/// square itself, because whether a position is over a square is a question only the geometry
/// can answer — and that geometry arrives later than the pointer does.
struct ChoiceGridPointerOverlay: NSViewRepresentable {
    /// The pointer's position and the geometry it is read against — the grid's own object,
    /// shared with the view beneath this overlay.
    let pointer: PointerOverContent

    /// Told which square the pointer is over, whenever that changes.
    let onSquare: (UInt32?) -> Void

    func makeNSView(context: Context) -> PointerTrackingView {
        let view = PointerTrackingView()
        view.pointer = pointer
        pointer.onChange = onSquare
        return view
    }

    func updateNSView(_ view: PointerTrackingView, context: Context) {
        view.pointer = pointer
        pointer.onChange = onSquare
    }

    static func dismantleNSView(_ view: PointerTrackingView, coordinator: ()) {
        view.stop()
        view.pointer = nil
    }
}

/// The `NSView` behind `ChoiceGridPointerOverlay`: a monitor for mouse moves plus a tracking
/// area for entering and leaving, and no drawing at all.
final class PointerTrackingView: NSView {
    /// Where the pointer's position is reported to. The view keeps no state of its own: the
    /// last position, the geometry it is read against, and what was last reported all live in
    /// `PointerOverContent`, because all three have to be re-read together when the geometry
    /// changes.
    var pointer: PointerOverContent?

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
        pointer?.move(to: nil)
    }

    /// Stops listening. Called when the overlay goes away, and again before it starts, so a
    /// monitor is never installed twice.
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func pointerMoved(_ event: NSEvent) {
        guard let window, event.window === window else {
            pointer?.move(to: nil)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else {
            pointer?.move(to: nil)
            return
        }
        pointer?.move(to: point)
    }
}

/// The pointer's position **and** the geometry it is read against: one object, because
/// resolving a position is one question asked of both.
///
/// ## Why the position and the geometry are kept together
///
/// They arrive from different places on different schedules — the position from the overlay's
/// mouse monitor, the geometry from three `GeometryReader`s inside the grid (one per square
/// for its frame, one on the content for the scroll offset, and the grid's own list of drawn
/// squares) — and in no fixed order. Resolution used to happen **only** on a mouse move, so a
/// pointer that landed before any of that geometry existed was answered "no square" and never
/// asked again: the detail line stayed on its resting text while the pointer sat on a square.
/// That is the shape of the flake it caused — the behaviour-choice flow waiting 30 s for a
/// line that was never going to change, failing once in three full-suite runs, passing alone,
/// and passing on a re-run.
///
/// So the last known position is held here and re-resolved whenever the geometry changes: a
/// frame recorded, the content origin moved, or the set of drawn squares changed. A hover that
/// arrived too early is honoured as soon as the grid can answer, without waiting for the
/// pointer to twitch.
///
/// The one thing that is *not* re-resolved is a position that has not changed either: a move
/// that stays inside one square is one report, not sixty a second, because `settle` reports
/// only a change of square.
@MainActor
final class PointerOverContent {
    /// Where each square was drawn, in the **content's** space — which does not move when the
    /// grid scrolls, only when the content is laid out again.
    private var frames: [UInt32: CGRect] = [:]

    /// Where the content's top-left sits inside the viewport, which is the scroll offset by
    /// another name: a position is reported in the viewport's space and a frame is measured in
    /// the content's, so the two are one subtraction apart.
    private var contentOrigin: CGPoint = .zero

    /// The squares the grid is drawing, in the order it draws them. A square a search dropped
    /// is not under the pointer even if its old frame still says it is.
    private var visible: [UInt32] = []

    /// The pointer's last known position, in the **viewport's** space (top-left origin, y
    /// down), or `nil` when it is not over the grid at all.
    private(set) var point: CGPoint?

    /// The square last reported, so a move inside one square does not re-render the sheet.
    private var reported: UInt32?

    /// Told which square the pointer is over, whenever that changes — and told when it stops
    /// being over one, so a stale highlight cannot outlive it.
    var onChange: ((UInt32?) -> Void)?

    /// The square the pointer is over, as the geometry stands **now**.
    ///
    /// `nil` when there is no position, no frame for any drawn square, or the point falls in a
    /// gap between them — three answers a caller must not have to tell apart, because all
    /// three mean "no square to describe".
    var square: UInt32? {
        guard let point else { return nil }
        let content = CGPoint(x: point.x - contentOrigin.x, y: point.y - contentOrigin.y)
        for value in visible {
            if let frame = frames[value], frame.contains(content) {
                return value
            }
        }
        return nil
    }

    /// Records where a square was drawn, in the content's space, and re-asks the question —
    /// this is the arrival that used to be dropped.
    func record(_ frame: CGRect, for value: UInt32) {
        guard frames[value] != frame else { return }
        frames[value] = frame
        settle()
    }

    /// Records where the content sits inside the viewport: the scroll offset, by another name.
    /// A scrolled grid names a different square at the same position, so the question is asked
    /// again.
    func moveContent(to origin: CGPoint) {
        guard contentOrigin != origin else { return }
        contentOrigin = origin
        settle()
    }

    /// Records the squares the grid is currently drawing — one more fact that decides what is
    /// under the pointer, and so one more reason to re-ask.
    func show(_ values: [UInt32]) {
        guard visible != values else { return }
        visible = values
        settle()
    }

    /// The pointer moved to `point` (viewport space), or left the grid (`nil`).
    func move(to point: CGPoint?) {
        self.point = point
        settle()
    }

    /// Resolves the last known position against the geometry as it stands and reports it when
    /// the answer changed.
    private func settle() {
        let square = square
        guard square != reported else { return }
        reported = square
        onChange?(square)
    }
}
