import AppKit
import SwiftUI

/// The accessibility names a grid's parts carry, built by the caller.
///
/// Both grids draw the same thing and each surface names its own: the Key Selector's squares
/// are `keyselector.option.0x04` under `keyselector.group.Letters` because UI tests have read
/// those names since the list, and a behaviour's are `picker.parameter.0.option.3` under
/// `picker.parameter.0.sheet.group.Command`. One value rather than four parameters, so a
/// caller cannot name its squares and forget its headings.
struct ChoiceGridIdentifiers<Item> {
    /// The grid itself.
    let grid: String

    /// One heading, by its title.
    let group: (String) -> String

    /// One square, by its item.
    let square: (Item) -> String
}

/// What a square reports about its own drawing, for the layout test that pins "a square's
/// label is one line tall".
///
/// The seam exists for the same reason `ProfileRowMeasurement` does: a hosted SwiftUI view
/// cannot be asked where it put one of its labels, and "this text wrapped" is a fact about
/// a laid-out view that no pure value can answer. `ChoiceGridSquare` reports it only when a
/// caller asks, so the app pays nothing for the test.
struct ChoiceGridSquareMeasurement: Equatable, Sendable {
    /// The square's own frame. A square is a square, so both sides are the same number.
    var square: CGSize

    /// The drawn size of the label inside it. Its height is the line's height, which must
    /// not change with the width the square is given.
    var label: CGSize
}

/// One square of a choice grid: a keycap with the item's short spelling on it, marked when
/// it is the value the parameter holds or the arrow cursor's.
///
/// It is a button — Tab-reachable, Space-activatable, and announced through the platform's
/// own button action — so nothing about the grid takes a pick out of VoiceOver's hands. The
/// label is `item.voiceOverName`, and the hint names the parameter the pick writes
/// (`item.actionHint(parameter:)`), because the detail line under the grid is a visual
/// affordance and a screen-reader user must not depend on it.
///
/// The square draws no rules of its own: whether it is live, and what a pick writes, are the
/// caller's answers. What is the view's own is how a selected and a cursored square look —
/// and that is one vocabulary for both grids: an accent ring for the cursor, the softer
/// accent for the value the parameter holds, a hover border for the square being described.
struct ChoiceGridSquare<Item: ChoiceGridItem>: View {
    /// The option this square is, drawn and identified by its caller.
    let item: Item

    /// The square's side, in points, from the grid's own metrics, so the label can be
    /// measured at exactly the width it is drawn at.
    let side: Double

    /// The parameter or binding the pick writes, as the keyboard names it (`Key Press`,
    /// `Command`): the hint says `Writes A to Key Press`, which is the sentence that lost its
    /// parameter name when the squares arrived.
    let parameterName: String

    /// Whether this is the value the parameter holds.
    let isCurrent: Bool

    /// Whether the arrow cursor has landed here.
    let isCursor: Bool

    /// Whether the pointer is over this square. The detail line under the grid is what says
    /// what the square is; the border is what says *which* square is being described.
    let isHovered: Bool

    /// The square's accessibility identifier, built by the caller so each surface names its
    /// own squares (`keyselector.option.0x04`, `picker.parameter.0.option.3`).
    let identifier: String

    /// Where a pick goes — the closure the caller's write path already had.
    let action: () -> Void

    /// The layout test's seam; `nil` in the app.
    var onMeasure: ((ChoiceGridSquareMeasurement) -> Void)?

    @Environment(\.temperTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(item.short)
                .temperTechnical(
                    size: TemperTypeScale.caption,
                    weight: isCurrent ? .semibold : .regular
                )
                // One line, never two: a keycap that wrapped would be taller than its
                // neighbours and would push the grid's rows out of step. A short spelling
                // too long for the square shrinks (`Play/Pause` is the longest in the
                // catalogue), because a truncated keycap is a keycode with its name cut off.
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                // Measured before the insets and the square's frame: the numbers a layout test
                // wants are the text's own, and a background attached after `.frame` would
                // report the frame instead — which is always one square, always one line, and
                // would miss both a wrap and a label too wide for its keycap.
                .background { labelMeasurement }
                .padding(.horizontal, 3)
                .frame(width: side, height: side)
                .background {
                    RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                        .fill(theme.color(.surfaceRaised))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                        .strokeBorder(
                            theme.color(
                                isCursor
                                    ? .accent
                                    : (isCurrent ? .accentMuted : (isHovered ? .borderHover : .border))
                            ),
                            lineWidth: isCursor || isCurrent ? 2 : TemperBorder.width
                        )
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(Text(item.voiceOverName))
        .accessibilityHint(Text(item.actionHint(parameter: parameterName)))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        // The tooltip for a pointer that lingers, and a supplement to the detail line
        // rather than the affordance itself: macOS tooltips arrive after a delay and
        // keyboard users never see one.
        .help(item.explanation)
    }

    /// The label's own geometry, reported only to a caller that asked for it.
    @ViewBuilder
    private var labelMeasurement: some View {
        if let onMeasure {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { onMeasure(ChoiceGridSquareMeasurement(square: square, label: proxy.size)) }
                    .onChange(of: proxy.size) { _, size in
                        onMeasure(ChoiceGridSquareMeasurement(square: square, label: size))
                    }
            }
        }
    }

    /// The square's frame, in both directions — what the label was given and what the
    /// layout test compares a label's height against.
    private var square: CGSize { CGSize(width: side, height: side) }
}

/// A choice grid drawn as squares under their headings, with the pointer tracked by AppKit
/// rather than by SwiftUI's `.onHover`.
///
/// ## What it is for
///
/// Both grids in the app want the same thing: a set of values that reads at a glance instead
/// of a single column or a menu, with a line under it explaining whichever square a person
/// is pointing at, tabbed onto, or arrowed to.
///
/// - The **Key Selector** draws the keycode catalogue's groups this way. A group that fits on
///   three rows can be read instead of scrolled through, which is what its List view is for.
/// - A **behaviour parameter's enumeration** draws its closed set this way when the set is too
///   long for a menu (`BehaviourChoiceLayout`). A `&rgb_ug` command list is twelve effects and
///   a brightness control; a menu of twelve is a list nobody reads.
///
/// The squares' words differ — a keycap's short spelling versus a firmware command's authored
/// name — and nothing else does: one square, one row-chunking, one pointer, one detail line.
///
/// ## Hovering, focusing, and the explanation
///
/// The pointer over a square is tracked by `ChoiceGridPointerOverlay` — an AppKit view with no
/// hit testing, because SwiftUI's `.onHover` stops delivering once a sibling search field has
/// been typed into (the overlay's doc comment says how that was established) — and keyboard
/// focus by `focusedSquare`. Either way the sheet draws the answer under the grid. Both routes
/// are wired because a tooltip is not an affordance: it is late, it is invisible to a
/// keyboard, and most people never wait for it. The square keeps `.help()` as well, so a
/// person who does wait still gets one.
///
/// Nothing here decides anything: what a square is, whether it is offered, and where the
/// cursor goes are the caller's `ChoiceGrid` and its items — the view is given a grid and a
/// side and draws them.
struct ChoiceGridView<Item: ChoiceGridItem>: View {
    /// The squares, chunked into rows of `columns` under their headings.
    let grid: ChoiceGrid<Item>

    /// One square's side, from the width the sheet gave the grid.
    let squareSide: Double

    /// The name of the parameter or binding a pick writes, for each square's hint.
    let parameterName: String

    /// What the grid as a whole is announced as (`Keycode grid`, `Bluetooth options`): the
    /// heading a screen reader hears before the squares, which is where the behaviour's name
    /// belongs on a grid that draws no heading of its own.
    var gridLabel: String = "Grid of choices"

    /// The value the parameter holds, drawn marked.
    let current: UInt32

    /// The square the arrow keys last landed on, ringed; `nil` before the first arrow key.
    let cursor: UInt32?

    /// The square under the pointer, whose border says which square the detail line is
    /// describing.
    let hovered: UInt32?

    /// What the grid and its parts are named, built by the caller.
    let identifiers: ChoiceGridIdentifiers<Item>

    /// The square the pointer is over, or `nil` when it is over a gap or has left the grid —
    /// reported up to the sheet, which composes the detail line, so the composition is
    /// testable without a pointer.
    ///
    /// Tracked by `ChoiceGridPointerOverlay` rather than by `.onHover`, which stops
    /// delivering the moment a sibling search field is typed into (the overlay's own doc says
    /// how that was established and why it matters).
    let onPointer: (UInt32?) -> Void

    /// The square that took or lost keyboard focus, reported the same way and kept apart
    /// from the hover so neither can erase the other: leaving the grid says `nil`, which
    /// is a different fact from a pointer crossing from one square to the next.
    let onFocus: (UInt32?) -> Void

    /// Where a pick goes.
    let onPick: (UInt32) -> Void

    /// The layout test's seam, handed to every square; `nil` in the app.
    var onMeasure: ((ChoiceGridSquareMeasurement) -> Void)?

    @Environment(\.temperTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where each square was drawn, in the grid content's own space — what the pointer
    /// overlay turns a point into a square with.
    @State private var frames = ChoiceGridSquareFrames()

    /// Where the content's top-left is inside the scroll view, which is also the scroll
    /// offset: the pointer is reported in the scroll view's own space, and a square's frame
    /// is measured in the content's, so the two are one subtraction apart.
    @State private var contentOrigin: CGPoint = .zero

    /// Which square has keyboard focus, so Tab through the grid explains what it lands on
    /// — the keyboard route to the same sentence the pointer gets.
    @FocusState private var focusedSquare: UInt32?

    var body: some View {
        ScrollViewReader { proxy in
            // The overlay is a sibling of the scroll view rather than a background of it: a
            // background of a `ScrollView` is given no frame to speak of, and a background of
            // its *content* is laid out lazily (it covered only the first screenful). Here
            // both children are the same rectangle — the grid's viewport — so a pointer
            // position and a square's frame are the same two numbers, less the scroll offset.
            ZStack {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(grid.sections) { section in
                            if !section.title.isEmpty {
                                heading(section)
                            }
                            LazyVGrid(columns: columns, alignment: .leading, spacing: Self.gap) {
                                ForEach(section.options) { item in
                                    square(item)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                    // The squares are measured in this space; `contentOrigin` is where it
                    // sits inside the viewport, which is the scroll offset by another name.
                    .coordinateSpace(name: Self.contentSpace)
                    .background { contentOriginRecorder }
                }

                ChoiceGridPointerOverlay(squareAt: square(at:), onSquare: onPointer)
            }
            .coordinateSpace(name: Self.viewportSpace)
            // A cursor that moved off screen is not a visible cursor: the grid follows it,
            // exactly as the list did, so ↓/Return never picks a square nobody can see.
            .onChange(of: cursor) { _, landed in
                guard let landed else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) {
                    proxy.scrollTo(landed, anchor: .center)
                }
            }
        }
        .onChange(of: focusedSquare) { _, focused in
            // Leaving the grid says `nil` rather than keeping the last square: a person
            // who tabbed away is no longer being told about one of them.
            onFocus(focused)
        }
        .accessibilityIdentifier(identifiers.grid)
        .accessibilityLabel(Text(gridLabel))
    }

    /// The gap between neighbouring squares, and between rows — the one number both grids
    /// draw with, so a sheet's column arithmetic and its squares agree.
    static var gap: Double { 6 }

    /// One column per square, all the same width: the sheet computed how many fit, so the
    /// grid's columns and the cursor's arithmetic cannot disagree.
    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: Self.gap),
            count: grid.columns
        )
    }

    private func heading(_ section: ChoiceGridSection<Item>) -> some View {
        Text(section.title)
            .temperMicro()
            .tracking(0.6)
            .foregroundStyle(theme.color(.textMuted))
            .padding(.top, 6)
            .accessibilityIdentifier(identifiers.group(section.title))
    }

    private func square(_ item: Item) -> some View {
        ChoiceGridSquare(
            item: item,
            side: squareSide,
            parameterName: parameterName,
            isCurrent: item.value == current,
            isCursor: item.value == cursor,
            isHovered: item.value == hovered,
            identifier: identifiers.square(item),
            action: { onPick(item.value) },
            onMeasure: onMeasure
        )
        .id(item.value)
        .focused($focusedSquare, equals: item.value)
        .background { frameRecorder(item.value) }
    }

    /// Where this square was drawn, reported to the frames the pointer overlay hit-tests.
    /// Nothing is rendered: the value is read on a mouse move, never in a body.
    private func frameRecorder(_ value: UInt32) -> some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(Self.contentSpace))
            Color.clear
                .onAppear { frames.record(frame, for: value) }
                .onChange(of: frame) { _, landed in frames.record(landed, for: value) }
        }
    }

    /// The square under a point in the scroll view's space: the content's origin is the one
    /// subtraction between the pointer and the frames.
    private func square(at point: CGPoint) -> UInt32? {
        let content = CGPoint(x: point.x - contentOrigin.x, y: point.y - contentOrigin.y)
        return frames.square(at: content, among: grid.options.map(\.value))
    }

    /// Where the content sits inside the scroll view, reported from inside the content: it is
    /// the scroll offset, by another name.
    private var contentOriginRecorder: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .named(Self.viewportSpace)).origin
            Color.clear
                .onAppear { contentOrigin = origin }
                .onChange(of: origin) { _, landed in contentOrigin = landed }
        }
    }

    /// The name of the grid content's coordinate space — the one the squares are measured in.
    private static var contentSpace: String { "choicegrid.grid.content" }

    /// The name of the scroll view's coordinate space — the one the pointer is reported in.
    private static var viewportSpace: String { "choicegrid.grid.viewport" }
}
