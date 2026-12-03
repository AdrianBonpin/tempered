import SwiftUI

/// What a square reports about its own drawing, for the layout test that pins "a square's
/// label is one line tall".
///
/// The seam exists for the same reason `ProfileRowMeasurement` does: a hosted SwiftUI view
/// cannot be asked where it put one of its labels, and "this text wrapped" is a fact about
/// a laid-out view that no pure value can answer. `KeySelectorSquare` reports it only when
/// a caller asks, so the app pays nothing for the test.
struct KeySelectorSquareMeasurement: Equatable, Sendable {
    /// The square's own frame. A keycap is a square, so both sides are the same number.
    var square: CGSize

    /// The drawn size of the label inside it. Its height is the line's height, which must
    /// not change with the width the square is given.
    var label: CGSize
}

/// One square of the Key Selector's grid: a keycap with the catalogue's short spelling on
/// it, marked when it is the binding's keycode or the arrow cursor's.
///
/// It is a button like the list's rows were — Tab-reachable, Space-activatable, and
/// announced through the platform's own button action — so nothing about the grid takes a
/// pick out of VoiceOver's hands. The label is `option.voiceOverName` (both spellings), and
/// the hint carries the key's note, because the detail line under the grid is a visual
/// affordance and a screen-reader user must not depend on it.
///
/// The square draws no rules of its own: whether it is live, and what a pick writes, are
/// the model's answers (`KeySelectorOption` is only ever built for a value the parameter
/// path admits). What is the view's own is how a selected and a cursored square look —
/// and that is the drawn keyboard's own vocabulary, so the two modes mark one keycode one
/// way: an accent ring for the cursor, the softer accent for the binding.
struct KeySelectorSquare: View {
    /// The keycode this square is, drawn and identified by the catalogue.
    let option: KeySelectorOption

    /// The square's side, in points: `KeySelectorGridMetrics.squareSide(fitting:columns:)`,
    /// so the label can be measured at exactly the width it is drawn at.
    let side: Double

    /// Whether this is the keycode the binding holds.
    let isCurrent: Bool

    /// Whether the arrow cursor has landed here.
    let isCursor: Bool

    /// Whether the pointer is over this square. The detail line under the grid is what
    /// says what the square is; the border is what says *which* square is being described.
    let isHovered: Bool

    /// Where a pick goes — the same closure the model's other rendering calls.
    let action: () -> Void

    /// The layout test's seam; `nil` in the app.
    var onMeasure: ((KeySelectorSquareMeasurement) -> Void)?

    @Environment(\.temperTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(option.short)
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
        .accessibilityIdentifier("keyselector.option.\(option.identifier)")
        .accessibilityLabel(Text(option.voiceOverName))
        .accessibilityHint(Text(option.actionHint))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        // The tooltip for a pointer that lingers, and a supplement to the detail line
        // rather than the affordance itself: macOS tooltips arrive after a delay and
        // keyboard users never see one.
        .help(option.explanation)
    }

    /// The label's own geometry, reported only to a caller that asked for it.
    @ViewBuilder
    private var labelMeasurement: some View {
        if let onMeasure {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { onMeasure(KeySelectorSquareMeasurement(square: square, label: proxy.size)) }
                    .onChange(of: proxy.size) { _, size in
                        onMeasure(KeySelectorSquareMeasurement(square: square, label: size))
                    }
            }
        }
    }

    /// The square's frame, in both directions — what the label was given and what the
    /// layout test compares a label's height against.
    private var square: CGSize { CGSize(width: side, height: side) }
}

/// The Key Selector's **List** view, drawn as a grid of keycap squares under the
/// catalogue's own headings.
///
/// ## Why a grid and not a list
///
/// A single column of 300-odd rows answers "what is this keycode called?" and makes a
/// person scroll to answer it. The catalogue's groups are short lists — 26 letters, 10
/// digits, a dozen editing keys — and a group that fits on three rows can be read at a
/// glance instead of scrolled through, which is what the owner asked for: "its individual
/// squares in the group". The scroller stays, because Media alone is a few hundred
/// keycodes, and the search is the faster way in for anyone who knows the name.
///
/// ## Hovering, focusing, and the explanation
///
/// The pointer over a square is tracked by `KeySelectorPointerOverlay` — an AppKit view with
/// no hit testing, because SwiftUI's `.onHover` stops delivering once the search field has
/// been typed into — and keyboard focus by `focusedSquare`. Either way the sheet draws the
/// answer under the grid: the short spelling, the plain one, the group, and the authored note
/// when the key has one (`KeySelectorOption.explanation`). Both routes are wired because a
/// tooltip is not an affordance: it is late, it is invisible to a keyboard, and most people
/// never wait for it. The square keeps `.help()` as well, so a person who does wait still
/// gets one.
///
/// Nothing here decides anything: what a square is, whether it is offered, and where the
/// cursor goes are all `KeySelectorOption`, `KeySelectorModel` and `KeySelectorGrid` — the
/// view is given a grid and a side and draws them.
struct KeySelectorGridView: View {
    /// The squares, chunked into rows of `columns` under the catalogue's headings.
    let grid: KeySelectorGrid

    /// One square's side, from the width the sheet gave the grid.
    let squareSide: Double

    /// The keycode the binding holds, drawn marked.
    let current: UInt32

    /// The square the arrow keys last landed on, ringed; `nil` before the first arrow key.
    let cursor: UInt32?

    /// The square under the pointer, whose border says which square the detail line is
    /// describing.
    let hovered: UInt32?

    /// The square the pointer is over, or `nil` when it is over a gap or has left the grid —
    /// reported up to the sheet, which composes the detail line, so the composition is
    /// testable without a pointer.
    ///
    /// Tracked by `KeySelectorPointerOverlay` rather than by `.onHover`, which stops
    /// delivering the moment the search field is typed into (the overlay's own doc says how
    /// that was established and why it matters).
    let onPointer: (UInt32?) -> Void

    /// The square that took or lost keyboard focus, reported the same way and kept apart
    /// from the hover so neither can erase the other: leaving the grid says `nil`, which
    /// is a different fact from a pointer crossing from one square to the next.
    let onFocus: (UInt32?) -> Void

    /// Where a pick goes.
    let onPick: (UInt32) -> Void

    /// The layout test's seam, handed to every square; `nil` in the app.
    var onMeasure: ((KeySelectorSquareMeasurement) -> Void)?

    @Environment(\.temperTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where each square was drawn, in the grid content's own space — what the pointer
    /// overlay turns a point into a square with.
    @State private var frames = KeySelectorSquareFrames()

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
                            heading(section)
                            LazyVGrid(columns: columns, alignment: .leading, spacing: KeySelectorGridMetrics.gap) {
                                ForEach(section.options) { option in
                                    square(option)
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

                KeySelectorPointerOverlay(squareAt: square(at:), onSquare: onPointer)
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
            // who tabbed back to the search field is no longer being told about a key.
            onFocus(focused)
        }
        .accessibilityIdentifier("keyselector.grid")
        .accessibilityLabel(Text("Keycode grid"))
    }

    /// One column per square, all the same width: the sheet computed how many fit, so the
    /// grid's columns and the cursor's arithmetic cannot disagree.
    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: KeySelectorGridMetrics.gap),
            count: grid.columns
        )
    }

    private func heading(_ section: KeySelectorGrid.Section) -> some View {
        Text(section.title)
            .temperMicro()
            .tracking(0.6)
            .foregroundStyle(theme.color(.textMuted))
            .padding(.top, 6)
            .accessibilityIdentifier("keyselector.group.\(section.title)")
    }

    private func square(_ option: KeySelectorOption) -> some View {
        KeySelectorSquare(
            option: option,
            side: squareSide,
            isCurrent: option.value == current,
            isCursor: option.value == cursor,
            isHovered: option.value == hovered,
            action: { onPick(option.value) },
            onMeasure: onMeasure
        )
        .id(option.value)
        .focused($focusedSquare, equals: option.value)
        .background { frameRecorder(option.value) }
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
    private static let contentSpace = "keyselector.grid.content"

    /// The name of the scroll view's coordinate space — the one the pointer is reported in.
    private static let viewportSpace = "keyselector.grid.viewport"
}

// MARK: - Previews

#Preview("Grid") {
    KeySelectorGridView(
        grid: KeySelectorGrid(
            sections: KeySelectorModel(
                editor: .hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C),
                usageEncoding: .bare,
                modifierDisplay: .macOS
            ).sections,
            columns: 12
        ),
        squareSide: KeySelectorGridMetrics.squareSide(fitting: 784, columns: 12),
        current: 0x04,
        cursor: nil,
        hovered: nil,
        onPointer: { _ in },
        onFocus: { _ in },
        onPick: { _ in }
    )
    .padding(18)
    .frame(width: 820, height: 620)
    .temperTheme()
}
