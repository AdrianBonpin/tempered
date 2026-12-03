import SwiftUI

/// A behaviour parameter whose values are a **fixed choice**, edited by the control its size
/// deserves: a menu for a short set, and — for a set too long to read in a menu — the same
/// squares the Key Selector draws, in a sheet, each explaining itself in the line underneath.
///
/// It replaces the flat `Picker` these parameters had, in both places a binding's parameter is
/// edited: the Behaviour Picker's parameter area and the Combos route's form. There is no
/// second enumeration control and no route-specific one, and a pick goes through the caller's
/// existing parameter write — `KeymapModel.setParameter` in the editor (one undoable write,
/// no auto-advance) and `CombosModel.setParameter` in the Combos route (a draft change) — so
/// the grid and the menu are two drawings of one write path.
///
/// ## Why the long set is a sheet
///
/// The Behaviour Picker's panel is a fixed 196 points tall, deliberately: an editor whose
/// picker grew with its list would squeeze the canvas out of the window's minimum height. A
/// grid of `&rgb_ug`'s thirteen commands with its detail line does not fit in the room that
/// leaves, so the grid opens where the Key Selector's does — a picker-sized sheet — and the
/// control in the panel shows what the parameter currently holds, with the chevron that says
/// it opens something. That is the same shape the keycode control next to it already has.
struct BehaviourChoiceControl: View {
    /// The parameter's name, as the keyboard reported it (`Command`, `Output`), already
    /// resolved by the caller's `Value 2` fallback.
    let name: String

    /// The accessibility identifier the *control* carries, unchanged from the flat menu it
    /// replaces: `picker.parameter.<index>` / `combos.draft.parameter.<index>`.
    let identifier: String

    /// The parameter's closed set, from the metadata and `BehaviourChoiceNotes`.
    let choice: BehaviourChoice

    /// The value the parameter currently holds, in the device's own spelling.
    let value: UInt32

    /// The label column's width, so the two call sites keep their own alignment.
    var labelWidth: Double = 88

    /// Where a pick goes: the caller's existing parameter write.
    let onPick: (UInt32) -> Void

    @Environment(\.temperTheme) private var theme
    @State private var isGridOpen = false

    var body: some View {
        HStack(spacing: 8) {
            Text(name)
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .frame(width: labelWidth, alignment: .leading)

            switch choice.layout {
            case .menu:
                menu
            case .grid:
                gridButton
            }

            Spacer(minLength: 0)
        }
    }

    /// The short set: the menu these parameters always had, with the known commands named
    /// instead of numbered where the app can name them.
    private var menu: some View {
        Picker(name, selection: binding) {
            ForEach(choice.options) { option in
                Text(option.short).tag(option.value)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.small)
        .tint(theme.color(.accent))
        .frame(maxWidth: 220)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(Text(name))
        // A menu cannot explain an option, so the current one's sentence is the tooltip.
        .help(choice.restingExplanation(for: value))
    }

    /// The long set: what the parameter holds, and the chevron that opens its grid.
    private var gridButton: some View {
        Button {
            isGridOpen = true
        } label: {
            HStack(spacing: 6) {
                Text(choice.option(for: value)?.short ?? "\(value)")
                    .temperTechnical(size: TemperTypeScale.caption, weight: .medium)
                    .foregroundStyle(theme.color(.text))
                    .lineLimit(1)

                Spacer(minLength: 0)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(width: 220, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                    .fill(theme.color(.surfaceRaised))
            }
            .overlay {
                RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                    .strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(choice.option(for: value)?.short ?? "\(value)"))
        .accessibilityHint(
            Text("Opens a grid of the \(choice.options.count) options this keyboard reports for \(choice.behaviourName)")
        )
        .help("Choose a \(name.lowercased()) — opens a grid of squares that explain themselves")
        .sheet(isPresented: $isGridOpen) {
            BehaviourChoiceSheet(
                choice: choice,
                identifier: identifier,
                current: value
            ) { picked in
                isGridOpen = false
                onPick(picked)
            }
        }
    }

    private var binding: Binding<UInt32> {
        Binding(
            get: { value },
            set: { onPick($0) }
        )
    }
}

/// The grid of squares a long `BehaviourChoice` opens: the same squares, pointer tracking and
/// detail line as the Key Selector's List view, for a behaviour parameter's closed set.
///
/// What it adds to the shared grid is only the chrome a sheet needs: the parameter and
/// behaviour in the header, the value the parameter currently holds, a count, and the key
/// hints. Everything about a square — its word, its explanation, its accessibility label and
/// hint — is `BehaviourChoiceOption`'s, and every pick calls the caller's one write path.
///
/// ## Keyboard
///
/// The sheet itself takes focus on open, so ↑ ↓ ← → move the cursor and Return picks it
/// without a click; Tab reaches each square, whose description the detail line then shows
/// (`FOCUS`), and Space or Return activates the focused square through the platform's own
/// button action. Escape closes it (`behaviourchoice.close`, the sheet's cancel action).
/// Nothing is written until a square is activated — closing the sheet writes nothing, exactly
/// as closing the Key Selector writes nothing.
struct BehaviourChoiceSheet: View {
    /// The parameter's closed set.
    let choice: BehaviourChoice

    /// The control's identifier, so the squares it opens are named under it:
    /// `picker.parameter.0.option.3`.
    let identifier: String

    /// The value the parameter holds, marked in the grid and named in the header.
    let current: UInt32

    /// Where a pick goes — the caller's parameter write.
    let onPick: (UInt32) -> Void

    @Environment(\.temperTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    /// The square the arrow keys have landed on. `nil` until the first arrow key, so Return
    /// picks the value the parameter holds rather than a square nobody moved to.
    @State private var cursor: UInt32?

    /// The square the pointer is over, if any — the first thing the detail line describes.
    @State private var hovered: UInt32?

    /// The square that holds keyboard focus, if any: Tab through the grid explains what it
    /// lands on.
    @State private var focused: UInt32?

    /// How many squares a row holds at the width the sheet gives the grid, for **this** set —
    /// the count is balanced against the number of options, so six commands are three columns of
    /// two rather than one row of six. The arrow keys need it too — ↓ is "the square one row down,
    /// same column" — so the sheet holds the number the geometry pass measured, seeded with the
    /// answer for the sheet's own width so the first frame is already the grid a person sees.
    @State private var columns: Int

    init(choice: BehaviourChoice, identifier: String, current: UInt32, onPick: @escaping (UInt32) -> Void) {
        self.choice = choice
        self.identifier = identifier
        self.current = current
        self.onPick = onPick
        _columns = State(
            initialValue: BehaviourChoiceGridMetrics.columns(
                fitting: BehaviourChoiceGridMetrics.width - 36,
                optionCount: choice.options.count
            )
        )
    }

    /// Guards the one pick a sheet is for: a Return that is both a button's activation and
    /// the container's key handler must still write one value.
    @State private var hasPicked = false

    /// Whether the sheet's own container has focus, so the arrow keys it handles arrive
    /// without anyone having to click a square first.
    @FocusState private var isContainerFocused: Bool

    /// What this sheet's own elements are named by: the control's identifier plus `.sheet`,
    /// so the sheet and the control it was opened from do not answer to one name.
    private var prefix: String { "\(identifier).sheet" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            TemperRule()
            grid
            ChoiceGridDetailLine(detail: detail, identifier: "\(prefix).detail")
            footer
        }
        .padding(18)
        .frame(
            width: BehaviourChoiceGridMetrics.width,
            height: BehaviourChoiceGridMetrics.sheetSize(forOptionCount: choice.options.count).height
        )
        .background(theme.color(.surface))
        .focusable()
        .focusEffectDisabled()
        .focused($isContainerFocused)
        .onAppear { isContainerFocused = true }
        // Key events rise from the focused square (after a Tab) or from this container; the
        // four arrows and Return are handled here so they work from both.
        .onKeyPress(.downArrow) { moveCursor(.down); return .handled }
        .onKeyPress(.upArrow) { moveCursor(.up); return .handled }
        .onKeyPress(.leftArrow) { moveCursor(.left); return .handled }
        .onKeyPress(.rightArrow) { moveCursor(.right); return .handled }
        .onKeyPress(.return) { pick(cursor ?? focused ?? current); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(prefix)
        .accessibilityLabel(Text("\(choice.behaviourName) \(choice.parameterName) options"))
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("BEHAVIOUR OPTIONS")
                .temperMicro()
                .tracking(0.8)
                .foregroundStyle(theme.color(.accentMuted))
                .accessibilityIdentifier("\(prefix).title")

            Text(choice.behaviourName)
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .foregroundStyle(theme.color(.text))
                .accessibilityIdentifier("\(prefix).behaviour")

            Text(choice.parameterName)
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("\(prefix).parameter")

            Text("currently")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))

            Text(choice.option(for: current)?.short ?? "\(current)")
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("\(prefix).current")

            Spacer(minLength: 8)

            Button("Close") {
                dismiss()
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("\(prefix).close")
            .accessibilityLabel(Text("Close the \(choice.parameterName) options"))
            .help("Close without writing anything (Esc)")
        }
    }

    // MARK: - The grid

    private var grid: some View {
        GeometryReader { proxy in
            let columns = BehaviourChoiceGridMetrics.columns(
                fitting: proxy.size.width,
                optionCount: choice.options.count
            )
            let side = BehaviourChoiceGridMetrics.squareSide(fitting: proxy.size.width, columns: columns)

            ChoiceGridView(
                grid: choice.grid(columns: columns),
                squareSide: side,
                parameterName: choice.parameterName,
                gridLabel: "\(choice.behaviourName) options",
                current: current,
                cursor: cursor,
                hovered: hovered,
                identifiers: ChoiceGridIdentifiers(
                    grid: "\(prefix).grid",
                    group: { "\(prefix).group.\($0)" },
                    square: { "\(identifier).option.\($0.value)" }
                ),
                onPointer: { hovered = $0 },
                onFocus: { focused = $0 },
                onPick: { pick($0) },
                // A command name is a word, not a keycap: it may take two lines rather than being
                // shrunk until it fits one (`ChoiceGridSquare.labelLines`).
                labelLines: 2
            )
            .onAppear { self.columns = columns }
            .onChange(of: columns) { _, measured in self.columns = measured }
        }
    }

    /// What the line under the grid says: the pointer first, then keyboard focus, then the
    /// arrow cursor, and the value the parameter holds when nothing has claimed the line.
    /// Four states, one height — resolved by the shared grid.
    private var detail: ChoiceGridDetail {
        choice.grid(columns: columns).detail(
            hovered: hovered,
            focused: focused,
            cursor: cursor,
            resting: choice.restingExplanation(for: current)
        )
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(choice.options.count) options")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("\(prefix).count")

            Spacer(minLength: 8)

            Text("↑ ↓ ← → to move · Return to pick · hover a square to read it")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("\(prefix).hint")
        }
    }

    // MARK: - Keyboard and the pick

    /// One arrow key, answered by the shared grid rather than by this view: ↓ is the square
    /// one row down in the same column, ←/→ are reading order, and the ends hold rather than
    /// wrapping.
    private func moveCursor(_ direction: ChoiceGridDirection) {
        guard let landed = choice.grid(columns: columns).value(moving: direction, from: cursor) else {
            return
        }
        cursor = landed
    }

    private func pick(_ value: UInt32) {
        guard !hasPicked else { return }
        hasPicked = true
        onPick(value)
        dismiss()
    }
}

// MARK: - Previews

#Preview("Choice grid") {
    let choice = BehaviourParameterEditor.enumeration(
        options: [
            BehaviourParameterOption(value: 0, label: "0"),
            BehaviourParameterOption(value: 1, label: "1"),
            BehaviourParameterOption(value: 2, label: "2"),
            BehaviourParameterOption(value: 3, label: "3"),
            BehaviourParameterOption(value: 4, label: "4"),
            BehaviourParameterOption(value: 5, label: "5"),
        ]
    ).choice(behaviourName: "Bluetooth", parameterName: "Command")!

    return BehaviourChoiceSheet(
        choice: choice,
        identifier: "preview.parameter.0",
        current: 1
    ) { _ in }
    .temperTheme()
}
