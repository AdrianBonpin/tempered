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

    /// How many lines the label may take. **One** for a keycap: every square in the Key Selector
    /// is the same side, so a label that wrapped would make its row taller than its neighbours and
    /// the column count the cursor's arithmetic is built on would stop describing the screen.
    /// **Two** for a behaviour's closed set, whose options are *words* (`Clear Selected Profile`,
    /// `Disconnect Profile`) rather than keycodes: a square wide enough to hold one of those on a
    /// single line would be a wall, and shrinking it to an eight-point label was the owner's
    /// complaint.
    var labelLines: Int = 1

    /// Where a pick goes — the closure the caller's write path already had.
    let action: () -> Void

    /// The layout test's seam; `nil` in the app.
    var onMeasure: ((ChoiceGridSquareMeasurement) -> Void)?

    @Environment(\.temperTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(item.short)
                .temperTechnical(
                    size: labelSize,
                    weight: isCurrent ? .semibold : .regular
                )
                // A keycap never wraps: it would be taller than its neighbours and would push
                // the grid's rows out of step. A short spelling too long for the square shrinks
                // (`Play/Pause` is the longest in the catalogue), because a truncated keycap is a
                // keycode with its name cut off. A *word* may take two lines — the square is
                // wide enough for two lines of it, and the alternative was an eight-point label
                // — but never three, never a cut word, and never past the square's border.
                .lineLimit(labelLines)
                .minimumScaleFactor(labelLines > 1 ? 0.8 : 0.6)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: labelLines > 1)
                // Measured before the insets and the square's frame: the numbers a layout test
                // wants are the text's own, and a background attached after `.frame` would
                // report the frame instead — which is always one square, always one line, and
                // would miss both a wrap and a label too wide for its keycap.
                .background { labelMeasurement }
                .padding(.horizontal, ChoiceGridMetrics.inset)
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

    /// The label's type size: the caption size for a keycap and for a word that fits, and the
    /// micro size for a word that does not — a long command name is set smaller deliberately
    /// rather than shrunk by the fitting rule to a size nobody can read.
    private var labelSize: Double {
        guard labelLines > 1 else { return TemperTypeScale.caption }
        return Self.twoLineSize(for: item.short, side: side)
    }

    /// The two-line label's type size at `side`, as a pure function so a layout test can ask what
    /// the app will draw without hosting a view: the caption size while the label's **longest
    /// word** fits the square's room at it, and the micro size when it does not.
    ///
    /// Space Mono's advance is about 0.6 em, so a word of `n` characters costs `0.6 × size × n`
    /// points. A word is what has to fit one line — the *label* may wrap between words — so this
    /// is the number that decides whether the smaller size is needed at all.
    static func twoLineSize(for text: String, side: Double) -> Double {
        let room = max(0, side - 2 * ChoiceGridMetrics.inset)
        let longestWord = text.split(separator: " ").map(\.count).max() ?? 0
        return Double(longestWord) * 0.6 * TemperTypeScale.caption <= room
            ? TemperTypeScale.caption
            : TemperTypeScale.micro
    }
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

    /// How many lines a square's label may take — one for a keycap grid, two for a behaviour's
    /// closed set of command names (`ChoiceGridSquare.labelLines`).
    var labelLines: Int = 1

    /// The layout test's seam, handed to every square; `nil` in the app.
    var onMeasure: ((ChoiceGridSquareMeasurement) -> Void)?

    @Environment(\.temperTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where each square was drawn and where the content sits inside the viewport — with the
    /// pointer's last position, so a hover that arrived before this geometry did is resolved
    /// when it arrives rather than dropped (`PointerOverContent`, whose own doc is the story).
    @State private var pointer = PointerOverContent()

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
                            LazyVGrid(columns: columns, alignment: .center, spacing: ChoiceGridMetrics.gap) {
                                ForEach(section.options) { item in
                                    square(item)
                                }
                            }
                            // The grid is exactly `columns` squares wide, so a set that balances
                            // into fewer columns than the width allows sits **centred** in it —
                            // air on both sides rather than a hole on the right. The headings
                            // keep their leading edge (they are siblings of this frame).
                            .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                    // The squares are measured in this space; `contentOrigin` is where it
                    // sits inside the viewport, which is the scroll offset by another name.
                    .coordinateSpace(name: Self.contentSpace)
                    .background { contentOriginRecorder }
                }

                ChoiceGridPointerOverlay(pointer: pointer, onSquare: onPointer)
            }
            .coordinateSpace(name: Self.viewportSpace)
            // The squares the grid is drawing are one of the facts a pointer position is read
            // against — a square the search dropped is not under the pointer — so the resolver
            // is told them, and re-asks its question when they change.
            .onAppear { pointer.show(visibleValues) }
            .onChange(of: visibleValues) { _, values in pointer.show(values) }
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

    /// One fixed-width column per square: the caller computed how many fit and how wide they are,
    /// so the grid's columns and the cursor's arithmetic cannot disagree, and a grid narrower than
    /// its container is the grid's own width (which is what lets it be centred) rather than a set
    /// of flexible cells that would spread the squares apart.
    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.fixed(squareSide), spacing: ChoiceGridMetrics.gap),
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
            labelLines: labelLines,
            action: { onPick(item.value) },
            onMeasure: onMeasure
        )
        .id(item.value)
        .focused($focusedSquare, equals: item.value)
        .background { frameRecorder(item.value) }
    }

    /// The values the grid is currently drawing, in the order it draws them.
    private var visibleValues: [UInt32] { grid.options.map(\.value) }

    /// Where this square was drawn, reported to the resolver the pointer is read against.
    /// Nothing is rendered: the value is read when a position has to be resolved, never in a
    /// body.
    private func frameRecorder(_ value: UInt32) -> some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(Self.contentSpace))
            Color.clear
                .onAppear { pointer.record(frame, for: value) }
                .onChange(of: frame) { _, landed in pointer.record(landed, for: value) }
        }
    }

    /// Where the content sits inside the scroll view, reported from inside the content: it is
    /// the scroll offset, by another name, and the one subtraction between a pointer position
    /// and a square's frame.
    private var contentOriginRecorder: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .named(Self.viewportSpace)).origin
            Color.clear
                .onAppear { pointer.moveContent(to: origin) }
                .onChange(of: origin) { _, landed in pointer.moveContent(to: landed) }
        }
    }

    /// The name of the grid content's coordinate space — the one the squares are measured in.
    private static var contentSpace: String { "choicegrid.grid.content" }

    /// The name of the scroll view's coordinate space — the one the pointer is reported in.
    private static var viewportSpace: String { "choicegrid.grid.viewport" }
}
