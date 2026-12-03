import AppKit
import SwiftUI
import XCTest
@testable import Tempered

/// A Profile row's layout, measured where it broke: inside the sidebar's own column width.
///
/// The sidebar is 190–280 points wide (`EditorShellView`'s
/// `.navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)`), and a row draws a colour
/// dot, an icon, a title and three verbs in what is left of it. With the verbs spelled out, the
/// width ran out and SwiftUI broke **Apply** mid-word — *App* over *ly* — which is what the owner
/// saw and what this file pins. A wrapped verb is not a style problem: a row that has to draw it
/// on two lines stops being a row, and the title beside it moves with the second line.
///
/// ## What is measured, and why it is measured across a sweep
///
/// A row is given less width than its column: the `.sidebar` list style insets both edges, and a
/// polish pass on that number would be a test that agrees with itself. So the sweep is every
/// width a row inside a 190–280-point column can be given — ten-point steps — and the reference is
/// the same row with room to spare (480 points):
///
/// - **The Apply control is one line tall**, and the same height it is at 480. A verb that has to
///   wrap changes height with the width it is given; one that cannot wrap does not. Before the fix
///   this control measured 70 points at 120, 42 at 150, 28 at 170 and 14 from 180 up.
/// - **The row is one line tall**, at every width, so a wrapped verb cannot hide behind a row that
///   grew to fit it (72 points at 120, 20 from 180 up, before the fix).
///
/// The row reports its own geometry because a hosted SwiftUI view cannot be asked where it put one
/// of its controls (`ProfileRowMeasurement`, reported through `onMeasure`; `KeyboardTestLayoutTests`
/// measures the Keyboard Test's panes the same way).
@MainActor
final class ProfileRowLayoutTests: XCTestCase {
    /// Every width a row inside the sidebar's 190–280-point column can be given: the column
    /// minus the list's insets is somewhere in here, whichever way the insets are drawn.
    private static let rowWidths: [CGFloat] = stride(from: 110, through: 280, by: 10).map { $0 }

    /// The sidebar's column widths, from `EditorShellView`, where the three verbs are the row's.
    private static let sidebarWidths: [CGFloat] = [190, 210, 280]

    /// A width with room for anything the row might draw: the reference a sidebar width must
    /// agree with.
    private static let roomyWidth: CGFloat = 480

    /// Half a point, which is what "the same drawing" means for a control with no borders.
    private static let slack: CGFloat = 0.5

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The defect in one test: the Apply verb is one line tall, and it is the *same* one line at
    /// every row width as it is in a row with room to spare.
    func testTheApplyVerbIsOneLineAtEverySidebarWidth() throws {
        let reference = try XCTUnwrap(
            measure(at: Self.roomyWidth).apply,
            "the row drew no Apply control at \(Self.roomyWidth) points, so there is nothing to compare against"
        )
        XCTAssertGreaterThan(reference.height, 0, "a control with no height is not a measurement")

        var wrapped: [String] = []
        for width in Self.rowWidths {
            let measured = measure(at: width)
            // Not drawn is not wrapped: at the narrowest width the row hands its three verbs to a
            // single `⋯` menu (`testTheNarrowestRowHandsItsVerbsToOneMenu`), which is the point.
            guard let apply = measured.apply else {
                if measured.overflow == nil { wrapped.append("\(width): no verbs at all") }
                continue
            }
            if abs(apply.height - reference.height) > Self.slack {
                wrapped.append("\(width): \(apply.height) tall")
            }
        }

        XCTAssertTrue(
            wrapped.isEmpty,
            """
            the Apply verb is \(reference.height) points tall in a \(Self.roomyWidth)-point row and \
            not that in \(wrapped.count) of the sidebar's widths — \(wrapped.joined(separator: ", ")) \
            — a verb that grows with the width it is given is a verb that wrapped, which is the one \
            thing a row must never do
            """
        )
    }

    /// What a person sees when a verb wraps: the row grows a second line. The row's own height is
    /// the row's to keep, whatever width it is given.
    func testTheRowIsOneLineTallAtEverySidebarWidth() throws {
        let reference = try XCTUnwrap(
            measure(at: Self.roomyWidth).rowHeight,
            "the row reported no height at \(Self.roomyWidth) points"
        )
        XCTAssertGreaterThan(reference, 0, "a row with no height is not a measurement")

        var grown: [String] = []
        for width in Self.rowWidths {
            guard let height = measure(at: width).rowHeight else {
                grown.append("\(width): no height reported")
                continue
            }
            if abs(height - reference) > Self.slack {
                grown.append("\(width): \(height) tall")
            }
        }

        XCTAssertTrue(
            grown.isEmpty,
            """
            the row is \(reference) points tall in a \(Self.roomyWidth)-point row and not that in \
            \(grown.count) of the sidebar's widths — \(grown.joined(separator: ", ")) — a row that \
            grows when it is narrowed has drawn one of its verbs on two lines
            """
        )
    }

    /// The fallback, pinned: at a width where three glyphs cannot fit, the row draws **one** `⋯`
    /// menu instead of squeezing the verbs — and at the sidebar's own widths it draws the three,
    /// so the fallback has not quietly become the normal case.
    func testTheNarrowestRowHandsItsVerbsToOneMenu() throws {
        let narrow = measure(at: 110)
        XCTAssertNil(narrow.apply, "three verbs were drawn in a 110-point row, which is the squeezing this row is not allowed to do")
        XCTAssertNotNil(narrow.overflow, "110 points drew neither the verbs nor the `⋯` that stands in for them")

        for width in Self.rowWidths where width >= 190 {
            let measured = measure(at: width)
            XCTAssertNotNil(measured.apply, "the row fell back to a `⋯` menu at \(width) points, where it has room for three glyphs")
            XCTAssertNil(measured.overflow, "the row drew both its verbs and the fallback at \(width) points")
        }
    }

    /// At rest the row is quiet: no verbs drawn at all, only the dot, the icon and the title. What
    /// a row shows when the pointer is over it is `ProfileRowReveal`'s business, and it is pinned
    /// by `ProfileRowRevealTests`; what this test says is that "not revealed" really draws nothing
    /// rather than drawing something the pointer merely makes visible.
    func testARestingRowDrawsNoVerbs() {
        for width in Self.sidebarWidths {
            let resting = measure(at: width, revealed: false)
            XCTAssertNil(resting.apply, "an untouched row drew its Apply verb at \(width) points")
            XCTAssertNil(resting.overflow, "an untouched row drew a `⋯` menu at \(width) points")
            XCTAssertGreaterThan(resting.rowHeight ?? 0, 0, "the row still has to draw its title at \(width) points")
        }
    }

    // MARK: - Measuring the real row

    /// What the row reported about one hosting.
    private struct Measured {
        var apply: CGSize?
        var overflow: CGSize?
        var rowHeight: CGFloat?
    }

    /// The row at `width`, laid out, and asked what it drew. A row starts at rest in the app; the
    /// layout tests start it revealed, because a hosted row never receives a pointer and the
    /// no-wrap rule is about the row carrying its verbs.
    private func measure(at width: CGFloat, revealed: Bool = true) -> Measured {
        var measured = Measured()
        let row = ProfileRowView(
            profile: Self.profile,
            session: EditorSession(),
            profiles: Self.model,
            applying: ProfileApplyModel(),
            availability: ProfileApplyAvailability(hasKeyboard: true, isLocked: false, isBusy: false),
            onApply: { _ in },
            onExport: { _ in },
            onMeasure: { report in
                if let apply = report.apply { measured.apply = apply }
                if let overflow = report.overflow { measured.overflow = overflow }
                if let height = report.rowHeight { measured.rowHeight = height }
            },
            startsRevealed: revealed
        )

        // A host lays out synchronously, but these values are reported from inside a geometry
        // pass, which is one step behind: lay out, let the run loop deliver that pass, lay out
        // again so a size that changed is reported at its settled value
        // (`KeyboardTestLayoutTests` measures the same way).
        let host = NSHostingView(
            rootView: row
                .temperTheme()
                .frame(width: width)
        )
        host.frame = NSRect(origin: .zero, size: CGSize(width: width, height: 240))
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        return measured
    }

    // MARK: - Fixtures

    /// A row's title as the keyboard names it, and long enough that the title is the part that
    /// has to give way: the verbs must never be what compresses.
    private static let profile = ProfileFixtures.profile(title: "RanTemper")

    /// A model over an in-memory store: the row reads `isExporting` and nothing else, and no test
    /// bundle touches the filesystem (`scripts/lint.sh`).
    private static let model = ProfilesModel(store: ProfileStore.injected(InMemoryProfileStoreFiles()))
}
