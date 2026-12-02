import Foundation
import SwiftUI

/// The control a **keycode** parameter is edited with — the one way to pick a
/// keycode in the app.
///
/// It replaces the flat `.menu` picker that used to sit in this position, in both
/// places a binding's parameter is edited: the Behaviour Picker's parameter area and
/// the Combos route's binding form. There is no second keycode control, and no route
/// has its own: a click here opens `KeySelectorSheet`, the portfolio of the catalogue,
/// and a pick writes through the parameter path the caller was already using
/// (`KeymapModel.setParameter` in the editor, `CombosModel.setParameter` in the
/// Combos route) — so it is one undoable write in the editor and a draft change in
/// the form that owns one.
///
/// The control shows what the parameter currently holds, under the catalogue's name,
/// and the chevron is the modal it opens. Everything else about the parameter's
/// editor — the bounds, the spelling — comes from the same `BehaviourParameterEditor`
/// the flat menu took, so the modal cannot offer a value the write path would refuse.
struct KeycodeParameterControl: View {
    /// The parameter's own name, as the keyboard reported it (`Key`, `Modifiers`).
    let name: String

    /// The accessibility identifier the *control* carries, unchanged from the flat
    /// menu it replaces: `picker.parameter.<index>` / `combos.draft.parameter.<index>`.
    let identifier: String

    /// The keycode the binding currently holds, in the device's own spelling.
    let value: UInt32

    /// The parameter's editor: the domain the modal is drawn inside.
    let editor: BehaviourParameterEditor

    /// How this device spells a usage (see `HIDUsageEncoding`).
    let usageEncoding: HIDUsageEncoding

    /// Which convention a modifier is drawn in — the document's (`ModifierDisplay`),
    /// from the same place the keycap behind this control reads it. The control and the
    /// modal it opens both take it from here, so the two cannot spell one key two ways.
    let modifierDisplay: ModifierDisplay

    /// The label column's width, so the two call sites keep their own alignment.
    var labelWidth: Double = 88

    /// Where a pick goes: the caller's existing parameter write.
    let onPick: (UInt32) -> Void

    @Environment(\.temperTheme) private var theme
    @State private var isSelectorOpen = false

    var body: some View {
        HStack(spacing: 8) {
            Text(name)
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .frame(width: labelWidth, alignment: .leading)

            Button {
                isSelectorOpen = true
            } label: {
                HStack(spacing: 6) {
                    Text(HIDUsageName.label(value, display: modifierDisplay))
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
            .accessibilityValue(Text(HIDUsageName.label(value, display: modifierDisplay)))
            .accessibilityHint(Text("Opens the Key Selector to choose a keycode"))
            .help("Choose a keycode — opens the Key Selector")

            Spacer(minLength: 0)
        }
        .sheet(isPresented: $isSelectorOpen) {
            KeySelectorSheet(
                name: name,
                model: KeySelectorModel(
                    editor: editor,
                    usageEncoding: usageEncoding,
                    modifierDisplay: modifierDisplay
                ),
                current: value
            ) { picked in
                isSelectorOpen = false
                onPick(picked)
            }
        }
    }
}

/// The Key Selector: the modal that chooses a single keycode.
///
/// Glossary: **Key Selector** — the modal that chooses a single keycode, fed by the
/// complete ZMK keycode catalogue. _Avoid_ "keycode palette" (QMK's flat model), and
/// do not confuse it with the **Behaviour Picker**, the bottom panel where a key's
/// behaviour and parameters are chosen.
///
/// ## What it draws
///
/// Two view modes over one catalogue, one search and one write path, switched by the
/// List/Keyboard toggle in the header (the choice is `KeySelectorModel.mode`, so it
/// survives every redraw the search causes and both modes read the same offered
/// values):
///
/// - **List** — the catalogue's own headings (Letters / Digits / … / Media / Power /
///   Language), each with the rows this parameter admits.
/// - **Keyboard** — a drawn HID keyboard (`KeySelectorKeyboardView`) where a keycode
///   is found by its place. Its geometry is authored data, and the board says so.
///
/// A search field narrows both: `cmd` finds LGUI and `play` finds the transport keys,
/// under every convention, because the search is `KeycodeCatalogue.Entry.matches(_:)`
/// — the catalogue's own short spellings, plain spellings and every alias it carries.
/// It matches those words even when the row is drawn `⌘`, because what a key *is* is
/// not a preference. The rows themselves are drawn in the document's
/// `ModifierDisplay`, so a row reading `⌘` sits beside a keycap reading `⌘` rather
/// than a row reading `LGUI`. The state is `KeySelectorModel`'s, not this view's: the
/// offering, the search and the view mode are one value the sheet owns, which is what
/// lets ticket 10's drawn keyboard be a second rendering of it rather than a second
/// modal with its own copy of the catalogue.
///
/// ## Keyboard and VoiceOver
///
/// The modal opens with the caret in the search field: typing is how a keycode is
/// found, and Return picks the first match. ↓/↑ move a cursor through the matches
/// (from the search field or from the list), Return picks the cursor, and every row is
/// a button — so Tab-reachability, Space, and VoiceOver's "press" all work through the
/// platform's own button action. Each row announces both of its spellings (`LGUI, Left
/// GUI`), the toggle is two buttons that say which mode is showing, and Escape closes
/// the sheet (`keyselector.close`, the sheet's cancel action).
struct KeySelectorSheet: View {
    /// The parameter's own name, so the header says what the choice is for.
    let name: String

    /// The keycode the binding holds, marked in the list and named in the header.
    let current: UInt32

    /// Where a pick goes — the caller's parameter write.
    let onPick: (UInt32) -> Void

    @Environment(\.temperTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var model: KeySelectorModel

    /// The row ↓/↑ has landed on. `nil` until the first arrow key, so a search's first
    /// match is what Return picks rather than a cursor the user never moved.
    @State private var cursor: UInt32?

    /// Guards the one pick a sheet is for: a Return that is both the search field's
    /// submit and the container's key handler must still write one keycode.
    @State private var hasPicked = false

    /// The caret starts in the search field: typing is how a keycode is found, and the
    /// arrow keys are handled by the container, so moving the cursor never costs the
    /// typing that follows it.
    @FocusState private var isSearchFocused: Bool

    /// VoiceOver's focus, taken to the search field on open for the same reason.
    @AccessibilityFocusState private var isSearchFieldAccessibilityFocused: Bool

    init(name: String, model: KeySelectorModel, current: UInt32, onPick: @escaping (UInt32) -> Void) {
        self.name = name
        self.current = current
        self.onPick = onPick
        _model = State(initialValue: model)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            searchField
            TemperRule()

            switch model.mode {
            case .list:
                list
            case .keyboard:
                KeySelectorKeyboardView(
                    model: model,
                    current: current,
                    cursor: cursor,
                    onPick: { pick($0) }
                )
                // The board is a fixed size and the sheet is taller than it, so the
                // slack goes below it: a centred board would float away from the
                // search field that filters it.
                Spacer(minLength: 0)
            }

            footer
        }
        .padding(18)
        // Each mode sizes to what it draws: the drawn board is wider than the list and
        // shorter, and a sheet that kept one size would either clip keys or leave a
        // hand's width of empty panel under them.
        .frame(
            width: model.mode == .keyboard ? 700 : 560,
            height: model.mode == .keyboard ? 420 : 560
        )
        .background(theme.color(.surface))
        .onAppear {
            isSearchFocused = true
            isSearchFieldAccessibilityFocused = true
        }
        // Key events rise from whatever has focus. The search field consumes the keys
        // it needs (letters, Return → `onSubmit`), and the two that move the cursor and
        // the one that picks bubble here — so they work from the search field, from the
        // list, and from the drawn board alike.
        .onKeyPress(.downArrow) { moveCursor(by: 1); return .handled }
        .onKeyPress(.upArrow) { moveCursor(by: -1); return .handled }
        .onKeyPress(.return) { pickCursorOrFirstMatch(); return .handled }
        .onChange(of: model.query) { _, _ in
            // A search is a different list: the cursor it had landed on is gone.
            cursor = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keyselector")
        .accessibilityLabel(Text("Key Selector"))
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if model.isEmpty {
                        noMatch
                    } else {
                        ForEach(model.sections) { section in
                            heading(section)
                            ForEach(section.options) { option in
                                optionRow(option)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }
            .onChange(of: cursor) { _, landed in
                guard let landed else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(landed, anchor: .center)
                }
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("KEY SELECTOR")
                .temperMicro()
                .tracking(0.8)
                .foregroundStyle(theme.color(.accentMuted))
                .accessibilityIdentifier("keyselector.title")

            Text(name)
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .foregroundStyle(theme.color(.text))
                .accessibilityIdentifier("keyselector.parameter")

            Text("currently")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))

            Text(HIDUsageName.label(current, display: model.modifierDisplay))
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("keyselector.current")

            Spacer(minLength: 8)

            // Which view is showing, as the model's value rather than this view's, and
            // the control that changes it: two buttons, so each mode is Tab-reachable,
            // Space-activatable and announced as "List view"/"Keyboard view" with the
            // current one marked selected. The old static chip is gone — a label that
            // says which mode is showing but cannot change it was the seam ticket 10
            // needed to fill.
            HStack(spacing: 1) {
                ForEach(KeySelectorViewMode.allCases, id: \.self) { mode in
                    modeButton(mode)
                }
            }
            .padding(1)
            .background { Capsule().fill(theme.color(.surfaceRaised)) }
            .overlay {
                Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("keyselector.mode")
            .accessibilityLabel(Text("View mode"))

            Button("Close") {
                dismiss()
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("keyselector.close")
            .accessibilityLabel(Text("Close the Key Selector"))
            .help("Close the Key Selector (Esc) — nothing is written")
        }
    }

    /// One half of the List/Keyboard toggle.
    private func modeButton(_ mode: KeySelectorViewMode) -> some View {
        let isShowing = model.mode == mode

        return Button {
            model.setMode(mode)
        } label: {
            Text(mode.title)
                .temperMicro()
                .tracking(0.6)
                .foregroundStyle(theme.color(isShowing ? .onAccent : .textMuted))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background { Capsule().fill(theme.color(isShowing ? .accent : .surfaceRaised)) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("keyselector.mode.\(mode.rawValue)")
        .accessibilityLabel(Text("\(mode.title) view"))
        .accessibilityAddTraits(isShowing ? [.isButton, .isSelected] : .isButton)
        .help(isShowing ? "The \(mode.title.lowercased()) view is showing" : "Show the \(mode.title.lowercased()) view")
    }

    // MARK: - Search

    private var searchField: some View {
        TextField("Search keycodes", text: queryBinding)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .tint(theme.color(.accent))
            .focused($isSearchFocused)
            .accessibilityFocused($isSearchFieldAccessibilityFocused)
            .accessibilityIdentifier("keyselector.search")
            .accessibilityLabel(Text("Search keycodes by name, keycap spelling or alias"))
            .onSubmit { pickCursorOrFirstMatch() }
    }

    private var queryBinding: Binding<String> {
        Binding(get: { model.query }, set: { model.setQuery($0) })
    }

    // MARK: - The list

    private func heading(_ section: KeySelectorSection) -> some View {
        Text(section.title)
            .temperMicro()
            .tracking(0.6)
            .foregroundStyle(theme.color(.textMuted))
            .padding(.top, 6)
            .padding(.bottom, 1)
            .accessibilityIdentifier("keyselector.group.\(section.title)")
    }

    private func optionRow(_ option: KeySelectorOption) -> some View {
        let isCurrent = option.value == current
        let isCursor = option.value == cursor

        return Button {
            pick(option.value)
        } label: {
            HStack(spacing: 8) {
                Text(option.short)
                    .temperTechnical(size: TemperTypeScale.caption, weight: isCurrent ? .semibold : .regular)
                    .foregroundStyle(theme.color(.text))
                    .frame(minWidth: 72, alignment: .leading)

                if option.plain != option.short {
                    Text(option.plain)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isCurrent {
                    Image(systemName: "checkmark")
                        .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                        .foregroundStyle(theme.color(.accent))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                    .fill(theme.color(.surfaceRaised))
            }
            .overlay {
                RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                    .strokeBorder(
                        theme.color(isCursor ? .accent : .border),
                        lineWidth: isCursor ? 2 : TemperBorder.width
                    )
            }
        }
        .buttonStyle(.plain)
        .id(option.value)
        .accessibilityIdentifier("keyselector.option.\(Self.hex(option.value))")
        .accessibilityLabel(Text(option.voiceOverName))
        .accessibilityHint(Text("Writes \(option.plain) to \(name)"))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .help(option.voiceOverName)
    }

    private var noMatch: some View {
        Text("No keycode matches “\(model.query.trimmingCharacters(in: .whitespacesAndNewlines))”.")
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .padding(.vertical, 8)
            .accessibilityIdentifier("keyselector.no-match")
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(model.matches.count) of \(model.options.count) keycodes")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("keyselector.count")

            Spacer(minLength: 8)

            Text(
                model.mode == .keyboard
                    ? "Type to search · ↑ ↓ to move · Return to pick · click a key"
                    : "Type to search · ↑ ↓ to move · Return to pick"
            )
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .accessibilityIdentifier("keyselector.hint")
        }
    }

    // MARK: - Keyboard

    /// ↓/↑ through the matches the search left. The first arrow lands on the first (or
    /// last) match, and the ends hold rather than wrapping — a cursor that jumped from
    /// the bottom to the top would pick the wrong key for anyone holding the key down.
    private func moveCursor(by delta: Int) {
        let matches = model.matches
        guard !matches.isEmpty else { return }

        let index: Int
        if let cursor, let position = matches.firstIndex(where: { $0.value == cursor }) {
            index = min(max(position + delta, 0), matches.count - 1)
        } else {
            index = delta > 0 ? 0 : matches.count - 1
        }
        cursor = matches[index].value
    }

    /// Return: the row the cursor is on, or the first match when nothing has moved it.
    private func pickCursorOrFirstMatch() {
        pick(cursor ?? model.firstMatch?.value)
    }

    private func pick(_ value: UInt32?) {
        guard !hasPicked, let value else { return }
        hasPicked = true
        onPick(value)
        dismiss()
    }

    /// A value's identifier spelling: `0x04`, `0xE3`, `0x700E8`. The keycode's own number,
    /// so a test that names a row names the value it writes. Padded to two digits so the
    /// keyboard page's first keys read like ZMK writes them (`0x04`, not `0x4`).
    private static func hex(_ value: UInt32) -> String {
        String(format: "0x%02X", value)
    }
}

// MARK: - Previews

#Preview("Key Selector") {
    KeySelectorSheet(
        name: "Key",
        model: KeySelectorModel(
            editor: .hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C),
            usageEncoding: .bare,
            modifierDisplay: .macOS
        ),
        current: 0x04,
        onPick: { _ in }
    )
    .temperTheme()
}
