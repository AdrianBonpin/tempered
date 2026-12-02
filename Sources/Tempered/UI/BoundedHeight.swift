import CoreGraphics
import SwiftUI

/// A box that hands its content a **bounded** proposal, whatever it is itself proposed.
///
/// `NavigationSplitView` asks its detail column how tall it would like to be by proposing it
/// an *unbounded* height, and it honours the answer as the column's height. So a route whose
/// content answers that question with the proposal itself — a `Spacer`, a `GeometryReader` or
/// a flexible `maxHeight` all do — makes the split view lay the whole window out around a
/// column thousands of points tall. The Keyboard Test route once did exactly that: in a
/// 1512 × 949 window its detail column measured `{0, -2380}` by `{1512, 5873}`, and the
/// machine it was reported from measured `{0, -4273}` by `{1512, 9614}`. Everything was drawn
/// thousands of points above the window, so the window looked blank while the app was alive.
///
/// This is the fix at the route's own edge rather than at every greedy construct inside it:
/// the content never sees an unbounded height, so nothing in it has to know about the
/// possibility. Given a definite height the content gets exactly that height and the route
/// still fills its pane; given an unbounded, absent or empty one it gets zero, and the route
/// asks for the height of the rows it can lay out — a small, honest number.
///
/// The two-valued answer is `BoundedHeightRule`, arithmetic rather than a view because a
/// layout like this is invisible in a drawn result: `BoundedHeightRuleTests` pins the
/// arithmetic, and `KeyboardTestLayoutTests` hosts the real split view and measures it.
struct BoundedHeight<Content: View>: View {
    /// The narrowest width the content is measured at, used whenever the proposal does not
    /// carry a usable one — the split view's minimum-size question proposes zero, and its
    /// ideal-size question proposes infinity. Both answers are wrong in different directions:
    /// at zero width every sentence wraps into a column thousands of points tall, and at an
    /// unbounded one every sentence takes its whole length on one line. The floor is the
    /// width the route is actually drawn at.
    var minimumWidth: Double

    @ViewBuilder var content: Content

    var body: some View {
        _BoundedHeightLayout(minimumWidth: minimumWidth) { content }
    }
}

private struct _BoundedHeightLayout: Layout {
    let minimumWidth: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let bounded = ProposedViewSize(
            width: BoundedHeightRule.width(
                forProposal: proposal.width.map { Double($0) },
                floor: minimumWidth
            ),
            height: BoundedHeightRule.height(forProposal: proposal.height.map { Double($0) })
        )

        // Measured against the bounded proposal, not the one this container was given: the
        // answer has to be a size the content can actually be drawn at.
        return subviews.first?.sizeThatFits(bounded) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // `bounds` are already bounded — that is this container's whole job — so the content
        // is offered exactly them, and any `GeometryReader` inside (the Keyboard Test's
        // canvas) sees a definite size rather than an infinite one.
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// What a route asks for, given what it was proposed.
enum BoundedHeightRule {
    /// The height to hand the content: the proposal when it is a real height, and **zero**
    /// when it is unbounded, absent, negative or not a number.
    ///
    /// Passing an infinite proposal through is the defect this rule exists to prevent; a
    /// negative or NaN one has no drawing at all, so zero is the honest answer to both.
    static func height(forProposal height: Double?) -> Double {
        guard let height, height.isFinite, height > 0 else { return 0 }
        return height
    }

    /// The same rule across the other axis: a usable width is passed through, and an
    /// unbounded or empty one becomes `floor` — the narrowest the route is drawn at — rather
    /// than zero (which would wrap every sentence into the same blank window turned ninety
    /// degrees) or infinity (which would ask for each sentence on one unbounded line).
    static func width(forProposal width: Double?, floor: Double) -> Double {
        guard let width, width.isFinite, width > 0 else { return floor }
        return width
    }
}
